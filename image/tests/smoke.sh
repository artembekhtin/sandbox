#!/bin/bash
# shellcheck disable=SC2016,SC2015,SC2329,SC2317  # одинарные кавычки — намеренно (раскрытие внутри bash -c); ok/bad не падают
# Smoke-проверка запущенного рабочего места. Запуск с хоста:
#   docker exec -i cs-test-seat1 bash -s < image/tests/smoke.sh
# Идёт от root внутри контейнера: docker exec наследует env контейнера, так что ключ и пароль известны
# и их можно искать в файлах и процессах. Сами секреты не печатаются и не попадают в argv.
# Режим (пользователь, шлюз, VNC-аутентификация, sudo) определяется по env и сгенерированным файлам.
set -u
fail=0
ok()  { printf '  OK    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }
skip() { printf '  SKIP  %s\n' "$1"; }
check() { local name=$1; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi; }

U=$(getent passwd 1000 | cut -d: -f1)
H=$(getent passwd 1000 | cut -d: -f6)
export U H
# У root в контейнере нет DAC_OVERRIDE и SYS_PTRACE: файлы 0600 и /proc/*/environ пользователя читаем от него
as_dev() { setpriv --reuid=1000 --regid=1000 --init-groups env HOME="$H" "$@"; }
# Login-шелл пользователя без env контейнера — как в SSH-сессии
dev_sh() { setpriv --reuid=1000 --regid=1000 --init-groups env -i HOME="$H" USER="$U" TERM=dumb bash -lc "$1"; }
export -f as_dev dev_sh

GATEWAY=0; [ -n "${LLM_GATEWAY_URL:-}" ] && GATEWAY=1
GW=${LLM_GATEWAY_URL:-}; GW=${GW%/}; GW=${GW%/v1}
# Секреты отдаём grep только через stdin/fd (-f), иначе smoke сам «утечёт» в cmdline
export K="${LLM_API_KEY:-}" P="${SEAT_PASSWORD:-}" GW
secrets() { [ -z "$K" ] || printf '%s\n' "$K"; [ -z "$P" ] || printf '%s\n' "$P"; }
export -f secrets
PLAIN=0; grep -qx X509Plain,TLSPlain /run/coding-sandbox/xvnc.args 2>/dev/null && PLAIN=1

echo "== Пользователь места: $U ($H), шлюз: $([ $GATEWAY = 1 ] && echo "$GW" || echo нет), VNC: $([ $PLAIN = 1 ] && echo plain || echo vncauth)"
check "uid/gid 1000 = $U, home = /home/$U" bash -c '[ "$H" = "/home/$U" ] && [ "$(getent group 1000 | cut -d: -f1)" = "$U" ] && [ "$(stat -c %u "$H")" = 1000 ]'
[ "${SEAT_USER:-dev}" = "$U" ] && ok "имя совпадает с SEAT_USER (${SEAT_USER:-dev по умолчанию})" || bad "SEAT_USER=${SEAT_USER:-} != $U"

echo "== Версии (от $U, login-шелл)"
for c in "claude --version" "codex --version" "opencode --version" "pi --version" \
         "code --version" "node --version" "npm --version" "git --version" "uv --version" "rg --version" "fd --version"; do
  out=$(dev_sh "$c" 2>&1 | head -1)
  if [ -n "$out" ] && dev_sh "$c" >/dev/null 2>&1; then ok "$c -> $out"; else bad "$c -> $out"; fi
done
check "Continue установлен как общее расширение VS Code" jq -e \
  '.publisher == "Continue" and .name == "continue"' \
  /usr/share/code/resources/app/extensions/continue-coding-sandbox/package.json
v=$(dev_sh 'node -p "process.versions.node"'); dpkg --compare-versions "$v" ge 22.19 && ok "node $v >= 22.19" || bad "node $v < 22.19"
check "браузера в образе нет" bash -c '! command -v firefox firefox-esr chromium google-chrome x-www-browser'
if [ "${SEAT_SUDO:-0}" = 1 ]; then
  check "$U в группе sudo (SEAT_SUDO=1)" bash -c 'id -nG "$U" | grep -qw sudo'
else
  check "sudo пользователю недоступен" bash -c '! id -nG "$U" | grep -qw sudo && ! setpriv --reuid=1000 --regid=1000 --init-groups sudo -n true'
fi

echo "== Процессы и порты"
for p in supervisord sshd Xvnc xfce4-session xfwm4 xfdesktop xfce4-panel; do
  check "процесс $p" pgrep -x "$p"
done
check "Xvnc и xfce4-session от $U" bash -c '[ "$(ps -o user= -C Xvnc)" = "$U" ] && [ "$(ps -o user= -C xfce4-session)" = "$U" ]'
check "слушается 5901" bash -c "ss -ltnH | grep -q ':5901 '"
check "слушается 2222" bash -c "ss -ltnH | grep -q ':2222 '"
check "RFB-баннер на 5901" bash -c 'exec 3<>/dev/tcp/127.0.0.1/5901; head -c 12 <&3 | grep -q "^RFB 003"'
check "supervisorctl: все RUNNING" bash -c '! supervisorctl status | grep -v RUNNING'
check "sshd: пароли выключены глобально" bash -c "sshd -T | grep -qx 'passwordauthentication no'"
check "sshd: root не пускается" bash -c "sshd -T -C user=root,host=x,addr=192.0.2.1 | grep -qx 'permitrootlogin no'"
check "sshd: AllowUsers = $U" bash -c 'sshd -T | grep -qx "allowusers $U"'
if [ -n "$P" ]; then
  check "sshd: пароль разрешён для $U" bash -c 'sshd -T -C user="$U",host=x,addr=192.0.2.1 | grep -qx "passwordauthentication yes"'
else
  check "sshd: пароль выключен и для $U" bash -c 'sshd -T -C user="$U",host=x,addr=192.0.2.1 | grep -qx "passwordauthentication no"'
fi

if [ $GATEWAY = 1 ]; then
  echo "== Конфиги агентов указывают на $GW"
  check "claude managed-settings: без шлюза (env шлюза — в profile.d)" jq -e '(.env.ANTHROPIC_BASE_URL==null) and (.allowedProviders==null) and .env.DISABLE_TELEMETRY=="1"' /etc/claude-code/managed-settings.json
  check "codex /etc/codex/config.toml: без провайдера litellm" bash -c '! grep -q litellm /etc/codex/config.toml && grep -q "check_for_update_on_startup = false" /etc/codex/config.toml'
  check "codex ~/.codex/config.toml: base_url" as_dev grep -qF "base_url = \"$GW/v1\"" "$H/.codex/config.toml"
  check "codex: модель места и Responses API с ключом LiteLLM" as_dev bash -c '
    grep -qxF "model = \"$2\"" "$1" &&
    grep -qxF "env_key = \"LITELLM_API_KEY\"" "$1" &&
    grep -qxF "wire_api = \"responses\"" "$1"
  ' _ "$H/.codex/config.toml" "$LLM_MODEL_DEFAULT"
  check "codex requirements.toml" test -s /etc/codex/requirements.toml
  if as_dev grep -qxF '# cs-entrypoint: Continue LiteLLM' "$H/.continue/config.yaml" 2>/dev/null; then
    check "Continue: TLS-адрес места, каталог LiteLLM и ссылка на ключ" as_dev bash -c '
      grep -qxF "    apiBase: \"$GW/v1/\"" "$1" &&
      grep -qxF "    model: AUTODETECT" "$1" &&
      grep -qxF '\''    apiKey: ${{ secrets.LITELLM_API_KEY }}'\'' "$1"
    ' _ "$H/.continue/config.yaml"
  else
    check "Continue: сохранён пользовательский конфиг" as_dev test -s "$H/.continue/config.yaml"
  fi
  check "opencode /etc: baseURL" jq -e --arg g "$GW/v1" '.providers.litellm.settings.baseURL==$g' /etc/opencode/opencode.json
  check "opencode ~/.config: baseURL" as_dev jq -e --arg g "$GW/v1" '.providers.litellm.settings.baseURL==$g' "$H/.config/opencode/opencode.json"
  check "pi models.json: baseUrl" as_dev jq -e --arg g "$GW/v1" '.providers.litellm.baseUrl==$g' "$H/.pi/agent/models.json"
  check "pi settings.json: litellm" as_dev jq -e '.defaultProvider=="litellm"' "$H/.pi/agent/settings.json"
else
  echo "== Шлюза нет: агенты не настроены"
  check "managed-settings Claude нет" test ! -e /etc/claude-code/managed-settings.json
  check "конфигов codex/opencode в /etc нет" bash -c '[ ! -e /etc/codex/config.toml ] && [ ! -e /etc/opencode/opencode.json ]'
  check "README на рабочем столе: пометка про шлюз" as_dev grep -q "ШЛЮЗ LLM НЕ НАСТРОЕН" "$H/Desktop/README.txt"
fi
check "profile.d: 0640 root:$U" bash -c '[ "$(stat -c %a:%U:%G /etc/profile.d/llm-gateway.sh)" = "640:root:$U" ]'

if [ $GATEWAY = 1 ]; then
  echo "== Окружение в шеллах $U"
  check "login-шелл (SSH): ANTHROPIC_BASE_URL" bash -c '[ "$(setpriv --reuid=1000 --regid=1000 --init-groups env -i HOME="$H" bash -lc "echo \$ANTHROPIC_BASE_URL")" = "$GW" ]'
  check "non-login интерактивный (терминал XFCE/VS Code): OPENAI_BASE_URL" bash -c '[ "$(setpriv --reuid=1000 --regid=1000 --init-groups env -i HOME="$H" bash -ic "echo \$OPENAI_BASE_URL" 2>/dev/null)" = "$GW/v1" ]'
  check "сессия XFCE (и VS Code из неё) получила ключ" as_dev bash -c 'tr "\0" "\n" < /proc/$(pgrep -x xfce4-session)/environ | grep -qxF -f <(printf "LITELLM_API_KEY=%s\n" "$K")'
  check "opencode: только модели litellm" as_dev bash -lc 'cd /tmp && out=$(timeout 90 opencode models 2>&1) && echo "$out" | grep -q "^litellm/" && ! echo "$out" | grep -qv "^litellm/"'
  check "pi видит модель litellm" as_dev bash -lc 'timeout 60 pi --list-models 2>&1 | grep -q litellm'
fi


echo "== Личные подписки (claude-personal, codex-personal)"
check "обёртки claude-personal и codex-personal есть" bash -c '[ -x /usr/local/bin/claude-personal ] && [ -x /usr/local/bin/codex-personal ]'
# Подменяем claude/codex заглушкой, печатающей env: так видно, что получит настоящий бинарник
fake=$(mktemp -d); chmod 755 "$fake"; printf '#!/bin/sh\nenv\n' > "$fake/claude"; cp "$fake/claude" "$fake/codex"; chmod 755 "$fake"/*
export fake
check "claude-personal: без ANTHROPIC_*, CLAUDE_CONFIG_DIR=~/.claude-personal" bash -c 'e=$(dev_sh "PATH=$fake:\$PATH claude-personal") && ! grep -q "^ANTHROPIC_" <<<"$e" && grep -qx "CLAUDE_CONFIG_DIR=$H/.claude-personal" <<<"$e"'
check "codex-personal: без OPENAI_*/LITELLM_*, CODEX_HOME=~/.codex-personal, forced chatgpt" bash -c 'e=$(dev_sh "PATH=$fake:\$PATH codex-personal") && ! grep -qE "^(OPENAI_|LITELLM_)" <<<"$e" && grep -qx "CODEX_HOME=$H/.codex-personal" <<<"$e" && as_dev grep -qx "forced_login_method = \"chatgpt\"" "$H/.codex-personal/config.toml"'
rm -rf "$fake"
if [ -n "${HTTPS_PROXY:-}${HTTP_PROXY:-}" ]; then
  check "apt: прокси в /etc/apt/apt.conf.d/90cs-proxy" grep -q 'Acquire::https\?::Proxy' /etc/apt/apt.conf.d/90cs-proxy
else
  check "apt: без прокси-файла" test ! -e /etc/apt/apt.conf.d/90cs-proxy
fi

echo "== VNC-аутентификация"
if [ $PLAIN = 1 ]; then
  check "хэш для pam_pwdfile 0440 root:$U" bash -c '[ "$(stat -c %a:%U:%G /run/coding-sandbox/vnc-plain.pwd)" = "440:root:$U" ]'
  check "ключ TLS 0440 root:$U, оригинал на томе 0600" bash -c '[ "$(stat -c %a:%U:%G /run/coding-sandbox/vnc-tls.key)" = "440:root:$U" ] && [ "$(stat -c %a /etc/ssh/hostkeys/vnc-tls.key)" = 600 ]'
  check "VNC-пароля VncAuth нет" test ! -e /run/coding-sandbox/vncpasswd
else
  check "VNC-пароль вне home, 0440 root:$U" bash -c '[ "$(stat -c %a:%U:%G /run/coding-sandbox/vncpasswd)" = "440:root:$U" ]'
fi

echo "== Утечки секретов (ключ LLM, пароль пользователя)"
if [ -z "$K$P" ]; then
  skip "секретов в env нет"
else
  leaks=$(find / -xdev \( -path /proc -o -path /sys -o -path /dev \) -prune -o -type f -perm -0004 -size -20M -print0 2>/dev/null \
          | xargs -0 grep -lF -f <(secrets) 2>/dev/null)
  [ -z "$leaks" ] && ok "нет в world-readable файлах" || bad "в world-readable файлах: $leaks"
  cmdl=$(for f in /proc/[0-9]*/cmdline; do tr '\0' ' ' < "$f" 2>/dev/null; echo; done | grep -cF -f <(secrets))
  [ "$cmdl" = 0 ] && ok "нет в командных строках процессов (ps)" || bad "в cmdline у $cmdl процессов"
  check "нет в env supervisord/sshd (ps e)" bash -c '! ps e -o args= -p "$(pgrep -d, -x "supervisord|sshd")" | grep -qF -f <(secrets)'
  check "нет в логах supervisor" bash -c '! grep -rqF -f <(secrets) /var/log/supervisor'
fi
check "$U не читает /proc/1/environ" bash -c '! setpriv --reuid=1000 --regid=1000 --init-groups cat /proc/1/environ'

echo
[ $fail = 0 ] && echo "SMOKE: OK" || echo "SMOKE: FAIL"
exit $fail
