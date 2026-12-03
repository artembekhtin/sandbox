# Журнал изменений

## 2026-12-03. HTTPS для Sandbox, Codex и Continue

В этом разделе приведены полные изменения по каждому файлу. Строки с `+` добавлены, строки с `-` удалены. Для новых файлов приведено полное содержимое.

Создан `CHANGES_LOG.MD` с этим разделом и отдельным блоком изменений для каждого файла.

### `docs/interfaces.md`

~~~~diff
--- a/docs/interfaces.md
+++ b/docs/interfaces.md
@@ -1,6 +1,7 @@
 # Контракт между образом и Ansible
 
-Этот файл — единственный источник имён, портов и путей. Меняешь здесь — меняешь в образе и в ролях.
+Этот файл описывает контракт образа для Ansible. Рабочие места, создаваемые скриптом `vnc-seat.sh`,
+используют настройки из [vnc-seat/README.md](../vnc-seat/README.md).
 
 ## Хост
 - Debian 13 (trixie), Docker CE из download.docker.com, плагин compose.
~~~~

### `image/Dockerfile`

~~~~diff
--- a/image/Dockerfile
+++ b/image/Dockerfile
@@ -73,6 +73,7 @@
 ARG CLAUDE_CODE_SOURCE=apt
 ARG CLAUDE_CODE_VERSION=2.1.325-1
 ARG VSCODE_VERSION=1.147.0-1794903003
+ARG CONTINUE_VERSION=2.0.0
 ENV DEBIAN_FRONTEND=noninteractive \
     LANG=en_US.UTF-8 LC_ALL= \
     NPM_CONFIG_UPDATE_NOTIFIER=false
@@ -144,6 +145,18 @@
     mkdir -p /var/log/supervisor /etc/claude-code /etc/codex /etc/opencode; \
     claude --version; /usr/local/bin/code --version --user-data-dir /tmp/vsc; rm -rf /tmp/vsc
 
+# Общее расширение VS Code для всех мест, включая места с существующим домашним томом.
+RUN set -eux; \
+    code --user-data-dir /tmp/cs-vscode-data --extensions-dir /tmp/cs-vscode-extensions \
+      --install-extension "Continue.continue@${CONTINUE_VERSION}" --force; \
+    extension="$(find /tmp/cs-vscode-extensions -mindepth 1 -maxdepth 1 -type d \
+      -iname "continue.continue-${CONTINUE_VERSION}*" -print -quit)"; \
+    test -n "$extension"; \
+    jq -e --arg version "$CONTINUE_VERSION" \
+      '.publisher == "Continue" and .name == "continue" and .version == $version' "$extension/package.json"; \
+    mv "$extension" /usr/share/code/resources/app/extensions/continue-coding-sandbox; \
+    rm -rf /tmp/cs-vscode-data /tmp/cs-vscode-extensions
+
 EXPOSE 2222 5901
 HEALTHCHECK --interval=30s --timeout=5s --start-period=20s \
   CMD bash -c '</dev/tcp/127.0.0.1/2222 && </dev/tcp/127.0.0.1/5901' || exit 1
~~~~

### `image/README.md`

~~~~diff
--- a/image/README.md
+++ b/image/README.md
@@ -1,8 +1,9 @@
 # coding-sandbox/workstation
 
 Образ рабочего места: XFCE в TigerVNC (`:1`, порт 5901) и sshd (2222, только ключи). Внутри стоят
-Claude Code, Codex CLI, OpenCode v2, Pi и VS Code. Все агенты при старте настраиваются на
-корпоративный LiteLLM. Имена переменных, портов и путей заданы в `../docs/interfaces.md`.
+Claude Code, Codex CLI, OpenCode v2, Pi и VS Code с Continue. При наличии ключа агенты
+при старте настраиваются на корпоративный LiteLLM. Создание места описано в
+[vnc-seat/README.md](../vnc-seat/README.md).
 
 ## Сборка и локальный запуск
 
@@ -52,6 +53,7 @@
 | `/etc/codex/config.toml` (общее: без обновлений и аналитики), `~/.codex/config.toml` (провайдер litellm), `/etc/codex/requirements.toml` | 0644 / 0600 | нет (`env_key`) |
 | `/etc/apt/apt.conf.d/90cs-proxy` (если задан `HTTP(S)_PROXY`) | 0644 | — |
 | `/etc/opencode/opencode.json` (с `policies`), `~/.config/opencode/opencode.json` | 0644 / 0600 | нет (`env`) |
+| `~/.continue/config.yaml` | 0600 | нет (ссылка на `LITELLM_API_KEY`) |
 | `~/.pi/agent/models.json`, `settings.json` | 0600 | нет (`$LITELLM_API_KEY`) |
 | `~/.ssh/authorized_keys` | 0600 dev | — |
 | `/run/coding-sandbox/vncpasswd` (vncauth) или `vnc-plain.pwd` + `vnc-tls.*` (plain), `xvnc.args` | 0440 root:dev | — |
@@ -64,6 +66,10 @@
 что GUI-приложения получают ключ из окружения. supervisord запускается без `LLM_API_KEY`,
 `VNC_PASSWORD` и `SSH_AUTHORIZED_KEYS` в env. Ключа нет ни в `ps`, ни в логах, ни в файлах,
 доступных всем на чтение (это проверяет `tests/smoke.sh`).
+
+Continue устанавливается общей версией при сборке образа. Параметр `AUTODETECT` загружает модели
+из LiteLLM при открытии конфигурации расширения. Ключ доступен процессу VS Code через окружение
+сессии XFCE. Существующий пользовательский конфиг Continue сохраняется.
 
 В домашний каталог (том) недостающие файлы из `/etc/skel` докладываются через `cp --update=none`.
 Существующие файлы пользователя не трогаются, кроме перечисленных конфигов агентов.
~~~~

### `image/rootfs/etc/coding-sandbox/templates/codex-config.toml.tmpl`

~~~~diff
--- a/image/rootfs/etc/coding-sandbox/templates/codex-config.toml.tmpl
+++ b/image/rootfs/etc/coding-sandbox/templates/codex-config.toml.tmpl
@@ -12,6 +12,8 @@
 base_url = "${LLM_GATEWAY_URL}/v1"
 env_key = "LITELLM_API_KEY"
 wire_api = "responses"
+requires_openai_auth = false
+supports_websockets = false
 stream_idle_timeout_ms = 7200000
 stream_max_retries = 5
 request_max_retries = 4
~~~~

### `image/rootfs/etc/coding-sandbox/templates/continue-config.yaml.tmpl`

~~~~diff
--- /dev/null
+++ b/image/rootfs/etc/coding-sandbox/templates/continue-config.yaml.tmpl
@@ -0,0 +1,12 @@
+# cs-entrypoint: Continue LiteLLM
+name: Корпоративный LiteLLM
+version: 1.0.0
+schema: v1
+models:
+  - name: Модели LiteLLM
+    provider: openai
+    model: AUTODETECT
+    apiBase: "${LLM_GATEWAY_URL}/v1/"
+    apiKey: ${{ secrets.LITELLM_API_KEY }}
+    roles: [chat, edit, apply]
+    capabilities: [tool_use]
~~~~

### `image/rootfs/etc/coding-sandbox/templates/desktop-readme-gateway.txt`

~~~~diff
--- a/image/rootfs/etc/coding-sandbox/templates/desktop-readme-gateway.txt
+++ b/image/rootfs/etc/coding-sandbox/templates/desktop-readme-gateway.txt
@@ -5,20 +5,25 @@
 Откройте «Терминал» (или терминал VS Code), перейдите в проект и запустите:
 
   claude      Claude Code            -> корпоративный LiteLLM (ключ места)
-  codex       OpenAI Codex CLI       -> корпоративный LiteLLM
+  codex       Codex CLI              -> корпоративный LiteLLM (модель по умолчанию из настроек места)
   opencode    OpenCode               -> корпоративный LiteLLM
   pi          Pi coding agent        -> корпоративный LiteLLM
 
-Как выбрать модель (доступны модели, разрешённые вашему ключу на LiteLLM;
-список для OpenCode и Pi запрашивается у LiteLLM при старте места):
+В VS Code откройте Continue в боковой панели. Оно получает список моделей
+с вашим ключом LiteLLM при загрузке конфигурации.
+
+Модели, которые LiteLLM вернул для ключа при старте места:
+${GATEWAY_MODEL_LIST}
+
+Как выбрать модель в терминале:
   claude      /model <id> в сессии или claude --model <id>
-  codex       /model в сессии или codex -m <id>
+  codex       codex -m <id> (возьмите ID из списка выше)
   opencode    /models в сессии или opencode run -m litellm/<id>; весь список — opencode models
   pi          /model в сессии или pi --model litellm/<id>; список — pi --list-models litellm
 
 Проверить, что окружение на месте:  echo $ANTHROPIC_BASE_URL $OPENAI_BASE_URL
 
-Личная подписка (если администратор разрешил её домены на прокси):
+Личная подписка через прокси Xray:
   claude-personal   Claude Code по подписке Pro/Max, настройки в ~/.claude-personal.
                     Первый запуск покажет ссылку: откройте её в браузере на своём компьютере,
                     войдите и вставьте код в терминал (строка «Paste code here»).
~~~~

### `image/rootfs/usr/local/sbin/cs-entrypoint`

~~~~diff
--- a/image/rootfs/usr/local/sbin/cs-entrypoint
+++ b/image/rootfs/usr/local/sbin/cs-entrypoint
@@ -228,7 +228,7 @@
   # Шлюз и loopback всегда мимо прокси: шлюз разрешён напрямую, OpenCode ходит в свой сервис на loopback
   np="localhost,127.0.0.1,::1"
   [ "$GATEWAY" = 0 ] || np="$np,$(printf '%s' "$LLM_GATEWAY_URL" | sed -E 's#^https?://([^/:]+).*#\1#')"
-  # Без повторов: vnc-seat передаёт в NO_PROXY те же localhost и gateway-ai
+  # Без повторов: vnc-seat уже исключает loopback и имя шлюза.
   np=$(printf '%s' "$np${NO_PROXY:+,$NO_PROXY}" | tr ',' '\n' | awk 'NF && !seen[$0]++' | paste -sd, -)
 fi
 {
@@ -279,7 +279,8 @@
 gateway_models() {
   local cfg=$RUN_DIR/models.curl out=$RUN_DIR/models.json code=000 rc=0 i ids id
   local -a bad=() wild=()
-  local -A seen=()
+  local -A seen=() listed=()
+  GATEWAY_MODELS=()
   MODELS=("$LLM_MODEL_DEFAULT"); seen[$LLM_MODEL_DEFAULT]=1
   [ -n "${seen[$LLM_MODEL_FAST]:-}" ] || { MODELS+=("$LLM_MODEL_FAST"); seen[$LLM_MODEL_FAST]=1; }
   rm -f "$cfg" "$out"
@@ -322,6 +323,9 @@
     # Wildcard-доступ LiteLLM (openrouter/*) — не модель, а шаблон
     if [[ $id == *'*'* ]]; then wild+=("$id"); continue; fi
     if ! [[ $id =~ $re_model ]]; then bad+=("$id"); continue; fi
+    if [ -z "${listed[$id]:-}" ] && [ ${#GATEWAY_MODELS[@]} -lt "$MODELS_MAX" ]; then
+      GATEWAY_MODELS+=("$id"); listed[$id]=1
+    fi
     [ -z "${seen[$id]:-}" ] || continue
     if [ ${#MODELS[@]} -ge "$MODELS_MAX" ]; then n_over=$((n_over + 1)); continue; fi
     MODELS+=("$id"); seen[$id]=1
@@ -341,9 +345,21 @@
 
 # ---- 7. Конфиги агентов (ключа в них нет) ----
 render() { envsubst "$(printf '${%s} ' "$@")"; }
+CONTINUE_CONFIG="$DEV_HOME/.continue/config.yaml"
+CONTINUE_MARKER='# cs-entrypoint: Continue LiteLLM'
 if [ "$GATEWAY" = 1 ]; then
   gateway_models
   MODELS_JSON=$(printf '%s\n' "${MODELS[@]}" | jq -R . | jq -sc .)
+  GATEWAY_MODEL_LIST="  Список недоступен. Проверьте подключение к LiteLLM и перезапустите место."
+  if [ ${#GATEWAY_MODELS[@]} -gt 0 ]; then
+    GATEWAY_MODEL_LIST=$(printf '  %s\n' "${GATEWAY_MODELS[@]}")
+  fi
+  export GATEWAY_MODEL_LIST
+
+  # Continue сам обращается к /v1/models при загрузке локального конфига.
+  if as_dev test ! -e "$CONTINUE_CONFIG" || as_dev grep -qxF "$CONTINUE_MARKER" "$CONTINUE_CONFIG"; then
+    render LLM_GATEWAY_URL < "$TPL/continue-config.yaml.tmpl" | dev_write "$CONTINUE_CONFIG" 0600
+  fi
 
   # Managed settings действуют при любом CLAUDE_CONFIG_DIR и перекрывают env шелла, поэтому адреса
   # шлюза и моделей здесь нет (они в profile.d): иначе claude-personal не войдёт подпиской
@@ -377,6 +393,9 @@
 else
   # Без шлюза агенты «как из коробки»: убираем наши конфиги, оставшиеся от прошлого режима на томе
   rm -f /etc/claude-code/managed-settings.json /etc/codex/config.toml /etc/codex/requirements.toml /etc/opencode/opencode.json
+  if as_dev grep -qxF "$CONTINUE_MARKER" "$CONTINUE_CONFIG" 2>/dev/null; then
+    as_dev rm -f -- "$CONTINUE_CONFIG"
+  fi
   for f in .codex/config.toml .config/opencode/opencode.json .pi/agent/models.json .pi/agent/settings.json; do
     as_dev sh -c '[ ! -f "$1" ] || ! grep -q litellm "$1" || rm -f "$1"' _ "$DEV_HOME/$f"
   done
@@ -393,7 +412,7 @@
     SUDO_LINE="sudo нет."
   fi
   export SUDO_LINE
-  render SEAT_HOME SUDO_LINE < "$rtpl" | dev_write "$readme" 0644
+  render SEAT_HOME SUDO_LINE GATEWAY_MODEL_LIST < "$rtpl" | dev_write "$readme" 0644
 fi
 
 # ---- 8. Секреты не наследуются supervisord и его детьми: ключ пользователь получает только через profile.d ----
~~~~

### `image/tests/smoke.sh`

~~~~diff
--- a/image/tests/smoke.sh
+++ b/image/tests/smoke.sh
@@ -39,6 +39,9 @@
   out=$(dev_sh "$c" 2>&1 | head -1)
   if [ -n "$out" ] && dev_sh "$c" >/dev/null 2>&1; then ok "$c -> $out"; else bad "$c -> $out"; fi
 done
+check "Continue установлен как общее расширение VS Code" jq -e \
+  '.publisher == "Continue" and .name == "continue"' \
+  /usr/share/code/resources/app/extensions/continue-coding-sandbox/package.json
 v=$(dev_sh 'node -p "process.versions.node"'); dpkg --compare-versions "$v" ge 22.19 && ok "node $v >= 22.19" || bad "node $v < 22.19"
 check "браузера в образе нет" bash -c '! command -v firefox firefox-esr chromium google-chrome x-www-browser'
 if [ "${SEAT_SUDO:-0}" = 1 ]; then
@@ -70,7 +73,21 @@
   check "claude managed-settings: без шлюза (env шлюза — в profile.d)" jq -e '(.env.ANTHROPIC_BASE_URL==null) and (.allowedProviders==null) and .env.DISABLE_TELEMETRY=="1"' /etc/claude-code/managed-settings.json
   check "codex /etc/codex/config.toml: без провайдера litellm" bash -c '! grep -q litellm /etc/codex/config.toml && grep -q "check_for_update_on_startup = false" /etc/codex/config.toml'
   check "codex ~/.codex/config.toml: base_url" as_dev grep -qF "base_url = \"$GW/v1\"" "$H/.codex/config.toml"
+  check "codex: модель места и Responses API с ключом LiteLLM" as_dev bash -c '
+    grep -qxF "model = \"$2\"" "$1" &&
+    grep -qxF "env_key = \"LITELLM_API_KEY\"" "$1" &&
+    grep -qxF "wire_api = \"responses\"" "$1"
+  ' _ "$H/.codex/config.toml" "$LLM_MODEL_DEFAULT"
   check "codex requirements.toml" test -s /etc/codex/requirements.toml
+  if as_dev grep -qxF '# cs-entrypoint: Continue LiteLLM' "$H/.continue/config.yaml" 2>/dev/null; then
+    check "Continue: TLS-адрес места, каталог LiteLLM и ссылка на ключ" as_dev bash -c '
+      grep -qxF "    apiBase: \"$GW/v1/\"" "$1" &&
+      grep -qxF "    model: AUTODETECT" "$1" &&
+      grep -qxF '\''    apiKey: ${{ secrets.LITELLM_API_KEY }}'\'' "$1"
+    ' _ "$H/.continue/config.yaml"
+  else
+    check "Continue: сохранён пользовательский конфиг" as_dev test -s "$H/.continue/config.yaml"
+  fi
   check "opencode /etc: baseURL" jq -e --arg g "$GW/v1" '.providers.litellm.settings.baseURL==$g' /etc/opencode/opencode.json
   check "opencode ~/.config: baseURL" as_dev jq -e --arg g "$GW/v1" '.providers.litellm.settings.baseURL==$g' "$H/.config/opencode/opencode.json"
   check "pi models.json: baseUrl" as_dev jq -e --arg g "$GW/v1" '.providers.litellm.baseUrl==$g' "$H/.pi/agent/models.json"
~~~~

### `LiteLLM-main/litellm/config.yaml`

~~~~diff
--- a/LiteLLM-main/litellm/config.yaml
+++ b/LiteLLM-main/litellm/config.yaml
@@ -1,33 +1,14 @@
 # Только согласованный перечень: модель, которой здесь нет, недоступна.
-# model_name — короткое имя, которое передают агенты (сейчас — Antigravity CLI).
+# model_name — имя модели, которое передают клиенты LiteLLM.
 #
-# Цены (за токен, USD) — источник указан у каждой группы, сверено 2026-11-16.
-# - Прямые провайдеры (Google, Anthropic, Qwen): цены явно в model_info — от версии
-#   встроенной таблицы цен образа расчёт не зависит. Пересматривать при изменении прайса.
+# Цены (за токен, USD).
+# - Anthropic: цены явно в model_info — от версии встроенной таблицы цен образа
+#   расчёт не зависит. Пересматривать при изменении прайса.
 # - OpenRouter: цены не задаются. Запрос обслуживает один из нескольких провайдеров
 #   по своей цене; фактическая сумма приходит в ответе (usage.cost) и идёт в расход.
 
 model_list:
-  # --- Google, Gemini API (ai.google.dev/gemini-api/docs/pricing, платный уровень Standard) ---
-  - model_name: gemini-4-hydrogen
-    litellm_params:
-      model: gemini/gemini-4-hydrogen
-      api_key: os.environ/GEMINI_API_KEY
-    model_info:
-      input_cost_per_token: 0.0000015           # $1.50 / 1M
-      output_cost_per_token: 0.0000075          # $7.50 / 1M, включая thinking
-      cache_read_input_token_cost: 0.000000075  # $0.075 / 1M (неявный кэш)
-
-  - model_name: gemini-3.5-flash-lite
-    litellm_params:
-      model: gemini/gemini-3.5-flash-lite
-      api_key: os.environ/GEMINI_API_KEY
-    model_info:
-      input_cost_per_token: 0.0000003           # $0.30 / 1M
-      output_cost_per_token: 0.0000025          # $2.50 / 1M, включая thinking
-      cache_read_input_token_cost: 0.00000003   # $0.03 / 1M
-
-  # --- Anthropic (platform.claude.com, страница Haiku 5.5) ---
+  # --- Anthropic (platform.claude.com/docs/en/about-claude/pricing) ---
   - model_name: claude-haiku-5-5
     litellm_params:
       model: anthropic/claude-haiku-5-5
@@ -42,37 +23,21 @@
       cache_creation_input_token_cost_above_100k_tokens: 0.000000625
       cache_read_input_token_cost_above_100k_tokens: 0.00000005
 
-  # --- Qwen, Alibaba Cloud Model Studio, международный регион (Сингапур) ---
-  # alibabacloud.com/help/en/model-studio/model-pricing
-  - model_name: qwen4-max
+  - model_name: claude-sonnet-5-5
     litellm_params:
-      model: dashscope/qwen4-max
-      api_key: os.environ/DASHSCOPE_API_KEY
-      api_base: https://dashscope-intl.aliyuncs.com/compatible-mode/v1
+      model: anthropic/claude-sonnet-5-5
+      api_key: os.environ/ANTHROPIC_API_KEY
     model_info:
-      input_cost_per_token: 0.0000015           # $1.50 / 1M, одна ступень до 1M, thinking и без
-      output_cost_per_token: 0.0000045          # $4.50 / 1M
-      cache_creation_input_token_cost: 0.000001875  # явный кэш, запись на 5 минут
-      cache_read_input_token_cost: 0.000000075
+      input_cost_per_token: 0.000002
+      output_cost_per_token: 0.00001
+      cache_creation_input_token_cost: 0.0000025
+      cache_creation_input_token_cost_above_1hr: 0.000004
+      cache_read_input_token_cost: 0.0000001
 
-  - model_name: qwen3.8-flash
-    litellm_params:
-      model: dashscope/qwen3.8-flash
-      api_key: os.environ/DASHSCOPE_API_KEY
-      api_base: https://dashscope-intl.aliyuncs.com/compatible-mode/v1
-    model_info:
-      input_cost_per_token: 0.00000015          # $0.15 / 1M, одна ступень до 1M
-      output_cost_per_token: 0.00000047         # $0.47 / 1M
-      cache_creation_input_token_cost: 0.0000002
-      cache_read_input_token_cost: 0.000000016
-
-  # --- OpenRouter: DeepSeek (цена — из ответа, см. шапку) ---
-  # Справочно, $ за 1M вход/выход у провайдеров OpenRouter на 2026-11-16:
-  #   v4.1-flash: DeepInfra fp8 0.14/0.42, Alibaba 0.21/0.84, Fireworks/Together 0.30/1.20 (всего 36 площадок, 0.05–3.00 / 0.34–12.00)
-  #   v4-pro:     DeepSeek 0.66/1.98, Novita 0.99/2.97, DeepInfra 1.30/2.60, Together 1.32/3.96 (26 площадок)
+  # --- OpenRouter: DeepSeek (стоимость из ответа провайдера) ---
   - model_name: deepseek-v4.1-flash
     litellm_params:
-      model: openrouter/deepseek/deepseek-v4.1-flash
+      model: openrouter/deepseek/deepseek-v4.1-flash-1017
       api_key: os.environ/OPENROUTER_API_KEY
 
   - model_name: deepseek-v4-pro
~~~~

### `LiteLLM-main/xray/config.json`

~~~~diff
--- a/LiteLLM-main/xray/config.json
+++ b/LiteLLM-main/xray/config.json
@@ -46,7 +46,7 @@
   "routing": {
     "domainStrategy": "AsIs",
     "rules": [
-      { "inboundTag": ["aigw-in"], "domain": ["domain:anthropic.com", "domain:openai.com", "domain:openrouter.ai", "full:generativelanguage.googleapis.com", "full:dashscope-intl.aliyuncs.com"], "outboundTag": "proxy" },
+      { "inboundTag": ["aigw-in"], "domain": ["domain:anthropic.com", "domain:openai.com", "domain:chatgpt.com", "domain:claude.com", "domain:claude.ai", "domain:openrouter.ai", "full:generativelanguage.googleapis.com", "full:dashscope-intl.aliyuncs.com"], "outboundTag": "proxy" },
       { "inboundTag": ["aigw-in"], "outboundTag": "direct" },
 
       { "inboundTag": ["socks-in"], "domain": ["domain:anthropic.com", "domain:openai.com", "full:ifconfig.co"], "outboundTag": "proxy" },
~~~~

### `NETWORK_SCHEME_NOTES.md`

~~~~diff
--- /dev/null
+++ b/NETWORK_SCHEME_NOTES.md
@@ -0,0 +1,39 @@
+# Изменения для сетевой схемы
+
+## Рабочие места и корпоративный LiteLLM
+
+- Заменить `192.168.28.23` на `192.168.28.20` в узле шлюза и подписях маршрутов.
+- Добавить хост Sandbox `192.168.28.21` с отдельными Docker-контейнерами сотрудников.
+  Сотрудники подключаются к своим контейнерам по VNC или SSH. Внутри установлены VS Code
+  с Continue, Claude Code, Codex CLI, OpenCode и Pi.
+- Показать поток от контейнера к `https://ai-gateway-prod.dom.com:443` на `.20` через Nginx,
+  затем через `127.0.0.1:4000` к LiteLLM. Имя в контейнере указывает на IP Nginx через
+  `/etc/hosts` и исключено из HTTP-прокси.
+- Указать индивидуальный виртуальный ключ LiteLLM на место. Автовыпуск использует служебного
+  пользователя `vnc-seat-host`. Сотрудник идентифицируется по алиасу и метаданным ключа.
+  Ключ наследует доступ к моделям владельца в пределах каталога шлюза.
+- Указать Claude Haiku и Sonnet через Anthropic, обе модели DeepSeek через OpenRouter.
+  Для Codex по умолчанию используется `deepseek-v4.1-flash` через `/v1/responses`.
+  Прямой сетевой маршрут к DeepSeek, если он остаётся в правилах периметра, не используется
+  для этих моделей.
+
+## Веб-трафик и личные подписки
+
+- Добавить отдельную стрелку от контейнеров к HTTP-входу Xray на
+  `192.168.28.20:3128`. Через него идут веб, пакеты, Marketplace VS Code и команды
+  `claude-personal` и `codex-personal`. Личные подписки оплачивает сотрудник.
+- Для HTTP-входа Xray перечисленные домены провайдеров и личных подписок идут в туннель.
+  Обычные веб-назначения выходят из Xray напрямую с учётом правил периметра.
+  Уточнить это в подписи, которая сейчас обещает блокировку прочих доменов.
+- Отметить подтверждённое размещение порта на схеме после сверки с продуктивным конфигом.
+  Локальный Compose Xray не содержит публикации `3128`, а на продуктивном стенде,
+  по информации владельца, порт доступен с хоста Sandbox.
+
+## Административный доступ
+
+- Отметить доступ администратора к хосту Sandbox для управления Docker-контейнерами.
+- Отдельно нарисовать предполагаемый поток с хоста `.21` к `/key/generate`
+  и `/key/delete` на HTTPS-входе Nginx. Оба маршрута пока закрыты. До их открытия ключ
+  тестового места выпускается заранее и передаётся при создании контейнера.
+- При сверке схемы подтвердить, откуда доступны `/ui`, управленческие API, VNC/SSH
+  контейнеров и HTTP-вход Xray, и подписать эти источники на схеме.
~~~~

### `README.md`

~~~~diff
--- a/README.md
+++ b/README.md
@@ -1,15 +1,18 @@
 # sandbox
 
 Изолированные рабочие места разработчиков на Debian-машине с Docker: Debian-контейнер с XFCE
-по VNC (логин и пароль), SSH, sudo, VS Code, Claude Code, Codex CLI, OpenCode, Pi. Модели — через
-AI gateway (LiteLLM), веб — через Squid на gateway, прямой выход из контейнеров закрыт.
+по VNC (логин и пароль), SSH, sudo, VS Code с Continue, Claude Code, Codex CLI, OpenCode и Pi.
+Корпоративные модели идут через `https://ai-gateway-prod.dom.com` (Nginx и LiteLLM), веб и личные
+подписки — через HTTP-прокси Xray на `192.168.28.20:3128`.
 
 - `vnc-seat/` — скрипт `vnc-seat.sh` и инструкция: [vnc-seat/README.md](vnc-seat/README.md)
 - `image/` — образ рабочего места (собирается `vnc-seat.sh build`)
-- `docs/interfaces.md` — переменные окружения, порты и пути образа
+- `docs/interfaces.md` — контракт образа для Ansible
+- [NETWORK_SCHEME_NOTES.md](NETWORK_SCHEME_NOTES.md) — изменения для сетевой схемы
 
 ```bash
 git clone https://github.com/artembekhtin/sandbox && cd sandbox/vnc-seat
 sudo ./vnc-seat.sh build && sudo ./vnc-seat.sh init
+# Перед созданием места настройте ключ по инструкции в vnc-seat/README.md.
 sudo ./vnc-seat.sh create alice --vnc-port 5911
 ```
~~~~

### `vnc-seat/README.md`

~~~~diff
--- a/vnc-seat/README.md
+++ b/vnc-seat/README.md
@@ -20,27 +20,47 @@
 
 Все команды, кроме `list`, — от root (`sudo`): файл настроек 0600 root, фаервол — iptables.
 
-```bash
-sudo ./vnc-seat.sh init                 # шаблон /etc/vnc-seat.conf с комментариями (существующий не трогает)
-sudo nano /etc/vnc-seat.conf            # GATEWAY, LITELLM_ADMIN_KEY, модели LiteLLM, при нужде ALLOW_OUT
-sudo ./vnc-seat.sh create alice         # пароль спросит дважды; ключ LiteLLM vnc-alice выпустится сам
+Сгенерируйте настройки, затем проверьте параметры Nginx и Xray. Если файл уже был создан старой
+версией скрипта, `init` сохранит его. Для новых мест обновите в нём эти значения:
+
+```bash
+GATEWAY=ai-gateway-prod.dom.com
+LLM_PORT=443
+GATEWAY_TLS_IP=192.168.28.20
+XRAY_PROXY_IP=192.168.28.20
+PROXY_PORT=3128
+LLM_MODEL_DEFAULT=deepseek-v4.1-flash
+LLM_MODEL_FAST=deepseek-v4.1-flash
+CLAUDE_MODEL_SONNET=claude-sonnet-5-5
+CLAUDE_MODEL_HAIKU=claude-haiku-5-5
+```
+
+`GATEWAY` — имя из сертификата Nginx. На хосте оно должно резолвиться для admin API. В контейнерах
+скрипт добавляет это имя в `/etc/hosts` с адресом `GATEWAY_TLS_IP`. `XRAY_PROXY_IP` и `PROXY_PORT`
+задают HTTP-прокси для веба и личных подписок.
+
+```bash
+sudo ./vnc-seat.sh init
+sudo nano /etc/vnc-seat.conf
+sudo ./vnc-seat.sh create alice         # автовыпуск, если доступны admin API и служебный ключ
 sudo ./vnc-seat.sh create bob --vnc-auth vncauth --no-sudo --vnc-port 5912 --bind 10.0.0.5
-sudo LLM_API_KEY=sk-... ./vnc-seat.sh create carol --model gpt-x   # ключ, выданный вручную
-sudo ./vnc-seat.sh create dave --no-gateway-key                    # без шлюза: только *-personal
-```
-
-Ключи `/etc/vnc-seat.conf`: `GATEWAY` (GATEWAY-AI: имя, которое резолвится на хосте, например
-`ai-gateway-prod`, или IPv4; старый ключ `GATEWAY_IP` читается как синоним), `LLM_PORT=4000` (LiteLLM),
-`PROXY_PORT=3128` (Squid на том же хосте), `LITELLM_ADMIN_KEY`, `LITELLM_ADMIN_URL`, `LITELLM_CA_FILE`,
-`KEY_MAX_BUDGET=20`, `KEY_BUDGET_DURATION=30d` (см. «Ключи gateway»),
-`LLM_MODEL_DEFAULT`, `LLM_MODEL_FAST`, `CLAUDE_MODEL_OPUS/SONNET/HAIKU`, `NET_CIDR=172.31.0.0/24`,
-`ALLOW_OUT` (через пробел `cidr:порты/proto`, например `"10.0.5.17/32:22,443/tcp"`),
-`EGRESS=filtered|open`. Другой путь — env `VNC_SEAT_CONF`. Файл source-ится, только если владелец
-root и он не доступен на запись группе/всем; значения проверяются (имя/IP, порты, CIDR, формат ключа).
-Флаги `create` перекрывают файл: `--gateway ИМЯ|IP --llm-port N --proxy-port N --api-key KEY --model M
---fast-model M --claude-model M` (ключ можно и в env `LLM_API_KEY`). Gateway общий для всех мест
-(один ретранслятор на хост): `--gateway`, отличный от `GATEWAY` в conf, — ошибка; без conf значение
-`--gateway` запоминается в `/etc/vnc-seat-relay.env`.
+sudo ./vnc-seat.sh create dave --no-gateway-key
+```
+
+Пока admin API закрыт, используйте заранее выпущенный ключ. Из root-оболочки:
+
+```bash
+read -rs -p 'Ключ LiteLLM: ' LLM_API_KEY
+printf '\n'
+LLM_API_KEY="$LLM_API_KEY" ./vnc-seat.sh create alice
+unset LLM_API_KEY
+```
+
+Дополнительные настройки — `NET_CIDR=172.31.0.0/24`, `EGRESS=filtered|open` и `ALLOW_OUT`
+(список `cidr:порты/proto` через пробел, например `10.0.5.17/32:22,443/tcp`). Другой путь к файлу
+задаётся через `VNC_SEAT_CONF`. Файл читается как Bash, владелец должен быть root, запись группе
+и всем запрещена. `create` принимает переопределения `--gateway`, `--llm-port`, `--proxy-port`,
+`--api-key`, `--model`, `--fast-model` и `--claude-model`.
 
 Скрипт ждёт healthy и печатает `VNC: <ip>:<порт> логин <login>`, команду SSH, SHA-256 сертификата
 VNC и отпечатки ключей хоста — сверьте их при первом подключении. Проверка: `./vnc-seat.sh list`.
@@ -48,7 +68,7 @@
 В контейнер он идёт через временный env-файл 0600, не через `-e` (видно в `ps`). Он виден в
 `docker inspect` — то есть всем, у кого есть доступ к Docker (они и так root на хосте).
 
-С `--no-gateway-key` `claude`/`codex`/`opencode`/`pi` не настроены на шлюз (пометка в README на рабочем
+С `--no-gateway-key` `claude`/`codex`/`opencode`/`pi` и Continue не настроены на шлюз (пометка в README на рабочем
 столе); прокси и `*-personal` работают.
 
 ## Ключи gateway
@@ -66,23 +86,23 @@
 - curl с мастер-ключом:
 
 ```bash
-curl -sS http://ai-gateway-prod:4000/user/new -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
+curl -sS http://127.0.0.1:4000/user/new -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
   -d '{"user_id":"vnc-seat-host","user_role":"internal_user","max_budget":500}'
-curl -sS http://ai-gateway-prod:4000/key/generate -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
+curl -sS http://127.0.0.1:4000/key/generate -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
   -d '{"user_id":"vnc-seat-host","key_alias":"vnc-seat-host-admin"}'     # поле "key" ответа — в conf
 ```
 
 `/user/new` и сам возвращает ключ без алиаса — его можно удалить. Чтобы общий лимит сбрасывался
 помесячно, пользователю задают и `budget_duration` (на стенде не проверялось).
 
-В `/etc/vnc-seat.conf` (0600 root): `LITELLM_ADMIN_KEY=<ключ vnc-seat-host>`; `LITELLM_ADMIN_URL` —
-admin API, куда скрипт ходит с хоста напрямую (не через ретранслятор), по умолчанию
-`http://GATEWAY:LLM_PORT`; `KEY_MAX_BUDGET`/`KEY_BUDGET_DURATION` — бюджет каждого ключа места.
-HTTPS: `LITELLM_ADMIN_URL=https://...` (при `LLM_PORT=443` это значение по умолчанию), сертификат
-проверяется; внутренний CA — `LITELLM_CA_FILE=/путь/ca.pem`.
+В `/etc/vnc-seat.conf` (0600 root) укажите `LITELLM_ADMIN_KEY` служебного пользователя, когда
+с хоста песочницы станут доступны `/key/generate` и `/key/delete`. `LITELLM_ADMIN_URL` по умолчанию
+равен `https://GATEWAY` при `LLM_PORT=443`. Скрипт проверяет сертификат, внутренний CA можно передать
+через `LITELLM_CA_FILE`. `KEY_MAX_BUDGET` и `KEY_BUDGET_DURATION` задают бюджет каждого ключа места.
 
 - `create` без ключа выпускает `vnc-<login>` (`max_budget`, `budget_duration`, `metadata`:
-  `source=vnc-seat`, `login`, `host`) и кладёт его в env места. Ключ не печатается и не попадает в
+  `source=vnc-seat`, `login`, `host`) и кладёт его в env места. Запрос не задаёт отдельный список
+  моделей, поэтому действуют каталог LiteLLM и разрешения владельца ключа. Ключ не печатается и не попадает в
   argv: ключ `vnc-seat-host` — в конфиге curl (`-K`) во временном каталоге 0700, тело — stdin
   (на стенде проверено опросом `ps` во время запросов). Если ключ с таким алиасом уже есть (место
   удалили без отзыва), `create` останавливается с подсказкой: удалите старый в UI (Virtual Keys,
@@ -108,65 +128,36 @@
 
 ## 3. Сеть, прокси, фаервол
 
-- Места — в docker-сети `vnc_net` (`NET_CIDR`, мост `br-vnc-seat`, `enable_icc=false`: места не
-  видят друг друга). В `/etc/hosts` места — `gateway-ai` → адрес моста (первый адрес `NET_CIDR`,
-  по умолчанию `172.31.0.1`), он не зависит от IP gateway.
-- **Ретранслятор** `vnc-seat-relay@<порт>.service` (socat, экземпляры на `LLM_PORT` и `PROXY_PORT`):
-  слушает адрес моста и пересылает на `GATEWAY:<тот же порт>`. Имя резолвится заново на каждое
-  соединение (socat с `fork` резолвит в дочернем процессе — проверено на стенде), поэтому смена IP
-  gateway подхватывается без действий на хосте: в пределах TTL кэша резолвера хоста (если стоит
-  systemd-resolved/nscd), на стенде без кэша — сразу. Открытые соединения остаются на старом IP.
-  `freebind`: юнит стартует и до появления моста, от порядка старта docker не зависит. Таймаута
-  простоя нет (стримы LLM и CONNECT-туннели не рвутся), `keepalive` убирает мёртвые соединения.
-  Куда слать — `/etc/vnc-seat-relay.env` (`GATEWAY`, `LISTEN`); файлы юнитов пишет скрипт.
-  Юниты ставят `create` и `firewall install`; `firewall apply` после смены `GATEWAY`/портов/`NET_CIDR`
-  перегенерирует их и перезапускает (только при изменении — рестарт рвёт текущие соединения).
-- В контейнере `HTTP(S)_PROXY`/`http(s)_proxy=http://gateway-ai:PROXY_PORT`,
-  `NO_PROXY=gateway-ai,localhost,127.0.0.1,::1`, `LLM_GATEWAY_URL=http://gateway-ai:LLM_PORT`.
-  Весь веб (apt, npm, pip, git по https, подписки) идёт через Squid; для apt прокси дублируется в
-  `/etc/apt/apt.conf.d/90cs-proxy` (apt не берёт env без `sudo -E`).
-- `EGRESS=filtered` (по умолчанию): цепочка `VNC-SEAT-EGRESS`, на неё прыжки из `DOCKER-USER`
-  (наружу) и `INPUT` (к самому хосту) для `-i br-vnc-seat`. Разрешено: ответы (ESTABLISHED,RELATED),
-  ретранслятор — адрес моста `:LLM_PORT` и `:PROXY_PORT` по tcp (ACCEPT, чтобы не зависеть от
-  политики INPUT хоста), `ALLOW_OUT`. Прямого пути к gateway из мест нет: к нему ходит хост.
-  Остальные порты хоста и всё прочее наружу — DROP с записью в
-  журнал ядра (`VNC-SEAT-DROP`, не больше 10 в минуту). Цепочка пересобирается одной транзакцией
-  `iptables-restore --noflush`, повторный `apply` дублей не даёт.
-- **DNS из мест закрыт** — он не нужен: `gateway-ai` — из `/etc/hosts`, имя gateway резолвит
-  ретранслятор на хосте, веб-имена — Squid.
-  Утилиты, которые ходят в сеть мимо прокси по имени, работать не будут — так и задумано.
-  Закрыт он двумя способами: порт 53 не разрешён в цепочке, а места создаются с `--dns 192.0.2.1`
-  (немой адрес): при loopback-резолвере хоста (systemd-resolved, dnsmasq) встроенный DNS Docker
-  иначе резолвит из пространства хоста, мимо фаервола. В режиме `open` DNS тоже закрыт.
-- Входящие на опубликованные порты мест не фильтруются (доступ извне нужен) — ограничивайте их
-  `--bind` или своим фаерволом.
-- Переживает перезапуск docker и перезагрузку: `create` ставит `vnc-seat-firewall.service`
-  (After/PartOf `docker.service`, вызывает `vnc-seat.sh firewall apply`). Юнит ссылается на скрипт по
-  абсолютному пути — после переноса каталога `sudo ./vnc-seat.sh firewall install` ещё раз.
-
-```bash
-sudo ./vnc-seat.sh firewall status     # цепочка, прыжки, юниты; GATEWAY и во что он резолвится сейчас
-sudo ./vnc-seat.sh firewall apply      # после правки conf (ALLOW_OUT, GATEWAY, порты, EGRESS)
-sudo ./vnc-seat.sh firewall install    # socat при нужде + apply + systemd-юниты
-journalctl -k | grep VNC-SEAT-DROP     # что было отброшено
-```
-
-- `EGRESS=open`: цепочка удаляется, места выходят куда угодно, включая внутреннюю сеть; скрипт
-  предупреждает. Прокси в env и ретранслятор остаются (`gateway-ai` — по-прежнему адрес моста).
-- **Места прежней версии** (созданы, когда `gateway-ai` в `/etc/hosts` места был IP gateway): после
-  обновления скрипта прямой путь к gateway закрыт, такое место надо пересоздать —
-  `sudo ./vnc-seat.sh passwd <login>` (home и ключи сохраняются, `gateway-ai` станет адресом моста;
-  проверено на стенде). Старый `GATEWAY_IP=` в conf переписывать не обязательно.
+- Места подключены к `vnc_net` (мост `br-vnc-seat`, `enable_icc=false`). Для нового места
+  `LLM_GATEWAY_URL=https://ai-gateway-prod.dom.com`. Контейнер подключается к IP Nginx с указанным
+  именем в TLS. `NO_PROXY` включает это имя и loopback.
+- `HTTP_PROXY` и `HTTPS_PROXY` указывают на `http://192.168.28.20:3128`. Xray обслуживает веб,
+  пакеты и личные подписки. Настройка прокси для apt также записывается в
+  `/etc/apt/apt.conf.d/90cs-proxy`.
+- При `EGRESS=filtered` цепочка `VNC-SEAT-EGRESS` разрешает TCP к настроенным адресам и портам
+  Nginx и Xray, а также направления из `ALLOW_OUT`. DNS из контейнера закрыт, имя Nginx задано
+  в `/etc/hosts`, остальные имена для HTTP-трафика разрешает прокси.
+- Ранее созданные места с HTTP сохраняют `gateway-ai` и ретранслятор на хосте. Порты и прямые
+  адреса рабочих мест хранятся в метках Docker. Сервис фаервола использует их при восстановлении
+  правил после перезапуска Docker.
+- Входящие опубликованные порты мест ограничиваются через `--bind` или правила хостового фаервола.
+  `EGRESS=open` снимает ограничения скрипта на исходящие соединения.
+
+```bash
+sudo ./vnc-seat.sh firewall status
+sudo ./vnc-seat.sh firewall apply
+sudo ./vnc-seat.sh firewall install
+```
 
 ## 4. Агенты: шлюз и личные подписки
 
 | Команда | Куда ходит | Вход |
 |---|---|---|
-| `claude` | LiteLLM (`ANTHROPIC_BASE_URL=http://gateway-ai:4000`, ключ места) | не нужен |
-| `codex` | LiteLLM (`~/.codex/config.toml`, провайдер `litellm`) | не нужен |
-| `opencode`, `pi` | только LiteLLM | не нужен |
-| `claude-personal` | Anthropic напрямую через Squid, `CLAUDE_CONFIG_DIR=~/.claude-personal` | подписка Pro/Max |
-| `codex-personal` | OpenAI (ChatGPT) через Squid, `CODEX_HOME=~/.codex-personal` | подписка ChatGPT |
+| `claude` | LiteLLM через Nginx, ключ места | не нужен |
+| `codex` | LiteLLM `/v1/responses`, по умолчанию `deepseek-v4.1-flash` через OpenRouter | не нужен |
+| Continue, `opencode`, `pi` | LiteLLM, каталог моделей с ключом места | не нужен |
+| `claude-personal` | Через Xray, `CLAUDE_CONFIG_DIR=~/.claude-personal` | подписка Pro/Max |
+| `codex-personal` | Через Xray, `CODEX_HOME=~/.codex-personal` | подписка ChatGPT |
 
 - `claude-personal`: первый запуск показывает выбор способа входа и ссылку на claude.ai. Ссылку
   открыть в браузере на своём ПК, войти, код вставить в терминал (`Paste code here if prompted`).
@@ -180,25 +171,11 @@
   адрес шлюза там больше не задаётся (он в `/etc/profile.d/llm-gateway.sh` и `~/.codex/config.toml`),
   а в системных файлах осталось только общее: отключение телеметрии и автообновлений.
 
-## 5. Squid на GATEWAY-AI (не в этом скрипте)
-
-Прокси с фильтром доменов живёт на GATEWAY-AI и настраивается его администратором; скрипт только
-пересылает к `GATEWAY:PROXY_PORT` (на Squid запросы приходят с адреса хоста, а не мест). Тестовый конфиг — `tests/squid.conf`.
-
-Что разрешить на Squid для мест (проверено на тестовом стенде по `access.log`, `tests/squid.conf`):
-
-| Назначение | Домены | Источник |
-|---|---|---|
-| Пакеты и код | `deb.debian.org`, `registry.npmjs.org`, `pypi.org`, `files.pythonhosted.org`, `github.com` (+ ваш GitLab — лучше через `ALLOW_OUT` напрямую) | лог Squid на стенде |
-| Подписка Claude (`claude-personal`) | `api.anthropic.com` (запросы модели), `platform.claude.com` (обмен и обновление OAuth-токена), `claude.ai`, `claude.com` (аутентификация аккаунта); `sso.claude.com` — только если у организации SSO | [network-config](https://code.claude.com/docs/en/network-config#network-access-requirements); на стенде `claude-personal` обратился к `api.anthropic.com` и `platform.claude.com` |
-| Подписка ChatGPT (`codex-personal`) | `auth.openai.com` (вход по коду устройства, проверено на стенде), `chatgpt.com` (запросы модели при входе ChatGPT, `chatgpt.com/backend-api/codex` — по исходникам codex-rs, официального списка нет) | [learn.chatgpt.com/docs/auth](https://learn.chatgpt.com/docs/auth) |
-| Закрыть | `api.openai.com` (API по ключу мимо LiteLLM), `openrouter.ai`; при желании `ab.chatgpt.com` (метрики Codex, у нас выключены) | — |
-
-`console.anthropic.com` в текущем списке Anthropic нет (консоль переехала на `platform.claude.com`),
-`downloads.claude.ai` нужен только apt-репозиторию Claude Code. Ссылку входа (`claude.com/cai/oauth/...`,
-`auth.openai.com/codex/device`) пользователь открывает в браузере своего ПК, место туда не ходит.
-
-Проверочный стенд (systemd + вложенный Docker + отдельный «gateway» со Squid): `tests/stand.sh`.
+## 5. Проверочный стенд
+
+`tests/stand.sh` воспроизводит старый HTTP-вариант с тестовым Squid. Для него задайте
+`GATEWAY=ai-gateway-prod` и `LLM_PORT=4000` в отдельном файле настроек. Схема продуктивного
+HTTPS-входа и Xray описана в [NETWORK_SCHEME_NOTES.md](../NETWORK_SCHEME_NOTES.md).
 
 ## 6. Обслуживание
 
@@ -216,11 +193,17 @@
 cd vnc-seat && sudo ./vnc-seat.sh build          # новый образ
 sudo ./vnc-seat.sh firewall install              # юниты фаервола и ретранслятора под новую версию
 sudo ./vnc-seat.sh passwd alice                  # пересоздать место на новом образе (home сохраняется)
-sudo ./vnc-seat.sh firewall status               # GATEWAY, во что резолвится, юниты active
+sudo ./vnc-seat.sh firewall status               # адреса Nginx и Xray, правила и юниты
 ```
 
 Проверка: в месте `curl -s -o /dev/null -w '%{http_code}\n' $LLM_GATEWAY_URL/v1/models` — `401` (шлюз
 ответил, ключ не передавали), а не таймаут.
+
+Для проверки нового тестового места пересоберите образ, удалите старый тестовый контейнер без
+`--purge` и создайте его с текущими настройками. Внутри запустите `codex` без `-m` и отправьте
+короткий запрос. В журналах LiteLLM ожидается вызов `/v1/responses` с ключом места и моделью
+`deepseek-v4.1-flash`. В VS Code откройте Continue и проверьте, что его список совпадает с моделями
+из памятки на рабочем столе.
 
 ## Безопасность
 
~~~~

### `vnc-seat/vnc-seat.sh`

~~~~diff
--- a/vnc-seat/vnc-seat.sh
+++ b/vnc-seat/vnc-seat.sh
@@ -52,10 +52,12 @@
 CHAIN=VNC-SEAT-EGRESS
 UNIT=vnc-seat-firewall.service
 UNIT_PATH=/etc/systemd/system/$UNIT
-# Ретранслятор: экземпляр шаблона = порт (LLM_PORT, PROXY_PORT); куда слать — в env-файле
+# Ретранслятор для прежней конфигурации HTTP: экземпляр шаблона соответствует порту.
 RELAY=vnc-seat-relay
 RELAY_PATH=/etc/systemd/system/$RELAY@.service
 RELAY_ENV=/etc/vnc-seat-relay.env
+DEFAULT_GATEWAY=ai-gateway-prod.dom.com
+DEFAULT_GATEWAY_IP=192.168.28.20
 RE_HOST='^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(\.([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?))*$'
 RE_MODEL='^[][A-Za-z0-9._:/@+-]{1,200}$'
 RE_KEY='^[A-Za-z0-9._~+/=-]{8,512}$'
@@ -65,13 +67,12 @@
 # Настройки vnc-seat.sh (bash: КЛЮЧ=значение, без пробелов вокруг =). Права 0600, владелец root:
 # здесь ключ LiteLLM. Флаги create (--gateway, --model ...) перекрывают значения отсюда.
 
-# GATEWAY-AI: хост, где работают LiteLLM и Squid, — имя (резолвится на этом хосте) или IPv4.
-# Места ходят на него через ретранслятор на хосте и видят его как gateway-ai; имя резолвится
-# на каждое соединение, поэтому смена IP gateway ничего не требует. Старый ключ GATEWAY_IP — синоним.
-GATEWAY=CHANGE_ME
-# LiteLLM на GATEWAY-AI
-LLM_PORT=4000
-# Squid на том же хосте: через него весь веб из мест (apt, npm, pip, git по https, подписки)
+# TLS-имя Nginx и IP, на который это имя указывает внутри новых контейнеров.
+GATEWAY=ai-gateway-prod.dom.com
+LLM_PORT=443
+GATEWAY_TLS_IP=192.168.28.20
+# HTTP-прокси Xray для веба и личных подписок.
+XRAY_PROXY_IP=192.168.28.20
 PROXY_PORT=3128
 
 # Автовыпуск ключей мест: ключ пользователя LiteLLM vnc-seat-host с ролью internal_user
@@ -88,18 +89,18 @@
 KEY_MAX_BUDGET=20
 KEY_BUDGET_DURATION=30d
 # Имена моделей в LiteLLM: для codex/opencode/pi и для Claude Code
-LLM_MODEL_DEFAULT=
-LLM_MODEL_FAST=
+LLM_MODEL_DEFAULT=deepseek-v4.1-flash
+LLM_MODEL_FAST=deepseek-v4.1-flash
 CLAUDE_MODEL_OPUS=
-CLAUDE_MODEL_SONNET=
-CLAUDE_MODEL_HAIKU=
+CLAUDE_MODEL_SONNET=claude-sonnet-5-5
+CLAUDE_MODEL_HAIKU=claude-haiku-5-5
 
 # Подсеть docker-сети vnc_net (места друг друга не видят: enable_icc=false)
 NET_CIDR=172.31.0.0/24
 # Дополнительные разрешённые направления через пробел: cidr:порты/proto,
 # например внутренний GitLab: ALLOW_OUT="10.0.5.17/32:22,443/tcp"
 ALLOW_OUT=""
-# filtered — из мест только gateway (LiteLLM, Squid) и ALLOW_OUT; open — без ограничений
+# filtered — из мест только LiteLLM, прокси и ALLOW_OUT; open — без ограничений
 EGRESS=filtered
 EOF
 }
@@ -131,7 +132,8 @@
 relay_env_get() { [ -r "$RELAY_ENV" ] && sed -n "s/^$1=//p" "$RELAY_ENV" | tail -n 1 || true; }
 
 load_conf() {
-  GATEWAY="" GATEWAY_IP="" LLM_PORT=4000 PROXY_PORT=3128 LLM_API_KEY="" LLM_MODEL_DEFAULT="" LLM_MODEL_FAST=""
+  GATEWAY="" GATEWAY_IP="" GATEWAY_TLS_IP="" XRAY_PROXY_IP="" LLM_PORT=443 PROXY_PORT=3128
+  LLM_API_KEY="" LLM_MODEL_DEFAULT="" LLM_MODEL_FAST=""
   CLAUDE_MODEL_OPUS="" CLAUDE_MODEL_SONNET="" CLAUDE_MODEL_HAIKU="" NET_CIDR=172.31.0.0/24 ALLOW_OUT="" EGRESS=filtered
   LITELLM_ADMIN_KEY="" LITELLM_ADMIN_URL="" LITELLM_CA_FILE="" KEY_MAX_BUDGET=20 KEY_BUDGET_DURATION=30d
   if [ ! -e "$CONF" ]; then CONF_FOUND=0; return 0; fi
@@ -154,6 +156,18 @@
   fi
 }
 
+# В режиме HTTPS старые места на HTTP сохраняют прежний ретранслятор.
+select_gateway() {
+  if [ "$LLM_PORT" = 443 ]; then
+    GATEWAY=${GATEWAY:-$DEFAULT_GATEWAY}
+    GATEWAY_TLS_IP=${GATEWAY_TLS_IP:-$DEFAULT_GATEWAY_IP}
+    XRAY_PROXY_IP=${XRAY_PROXY_IP:-$DEFAULT_GATEWAY_IP}
+  else
+    GATEWAY=${GATEWAY:-$(relay_env_get GATEWAY)}
+    GATEWAY_TLS_IP="" XRAY_PROXY_IP=""
+  fi
+}
+
 # Автовыпуск ключей: проверка и адрес admin API по умолчанию. 0 — автовыпуск включён
 check_keys_conf() {
   [[ $KEY_MAX_BUDGET =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "KEY_MAX_BUDGET='$KEY_MAX_BUDGET': число, USD"
@@ -167,7 +181,7 @@
   fi
   LITELLM_ADMIN_URL=${LITELLM_ADMIN_URL%/}
   [[ $LITELLM_ADMIN_URL =~ ^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$ ]] \
-    || die "LITELLM_ADMIN_URL='$LITELLM_ADMIN_URL': нужен адрес вида http://ai-gateway-prod:4000 или https://ai-gateway-prod"
+    || die "LITELLM_ADMIN_URL='$LITELLM_ADMIN_URL': нужен адрес вида http://ai-gateway-prod:4000 или https://ai-gateway-prod.dom.com"
   if [ -n "$LITELLM_CA_FILE" ]; then
     [[ $LITELLM_CA_FILE == /* && $LITELLM_CA_FILE != *[\"\\]* ]] || die "LITELLM_CA_FILE: нужен абсолютный путь"
     [ -r "$LITELLM_CA_FILE" ] || die "LITELLM_CA_FILE=$LITELLM_CA_FILE не читается"
@@ -245,6 +259,11 @@
   [ -z "$GATEWAY" ] || valid_host "$GATEWAY" || die "GATEWAY='$GATEWAY': нужно имя хоста (RFC 1123) или IPv4-адрес"
   valid_port "$LLM_PORT" || die "LLM_PORT='$LLM_PORT': недопустимый порт"
   valid_port "$PROXY_PORT" || die "PROXY_PORT='$PROXY_PORT': недопустимый порт"
+  if [ -n "$GATEWAY_TLS_IP" ]; then
+    ! valid_ip "$GATEWAY" || die "GATEWAY: для HTTPS задайте имя из сертификата Nginx"
+    valid_ip "$GATEWAY_TLS_IP" || die "GATEWAY_TLS_IP: нужен IPv4 Nginx"
+    valid_ip "$XRAY_PROXY_IP" || die "XRAY_PROXY_IP: нужен IPv4 Xray"
+  fi
   valid_cidr "$NET_CIDR" && [[ $NET_CIDR == */* ]] && [ "${NET_CIDR#*/}" -le 30 ] \
     || die "NET_CIDR='$NET_CIDR': нужна подсеть вида 172.31.0.0/24 (не уже /30)"
   case "$EGRESS" in filtered|open) ;; *) die "EGRESS='$EGRESS': filtered или open" ;; esac
@@ -273,7 +292,7 @@
   chmod 0600 "$CONF.tmp"
   [ "$(id -u)" != 0 ] || chown root:root "$CONF.tmp"
   mv "$CONF.tmp" "$CONF"
-  echo "создан $CONF — впишите GATEWAY, LITELLM_ADMIN_KEY и модели LiteLLM"
+  echo "создан $CONF — проверьте адреса и модели. LITELLM_ADMIN_KEY нужен для автовыпуска ключей"
 }
 
 # ---- Сеть мест ----
@@ -306,15 +325,36 @@
 # ---- Фаервол: цепочка VNC-SEAT-EGRESS из DOCKER-USER (наружу) и INPUT (к самому хосту) ----
 need_root() { [ "$(id -u)" = 0 ] || die "$1: нужен root (sudo)"; }
 
-# Порты ретранслятора: из conf и из меток мест (место могли создать с --llm-port/--proxy-port)
+# Читаем настройки существующих мест вместе с выбранными для создаваемого места.
+# Метки позволяют восстановить правила после перезапуска Docker.
+seat_endpoints() {
+  printf '%s %s %s %s\n' "$LLM_PORT" "$PROXY_PORT" "${GATEWAY_TLS_IP:--}" "${XRAY_PROXY_IP:--}"
+  if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
+    docker ps -aq --filter "label=$LABEL.login" | xargs -r docker inspect -f \
+      "{{or (index .Config.Labels \"$LABEL.llm-port\") \"-\"}} {{or (index .Config.Labels \"$LABEL.proxy-port\") \"-\"}} {{or (index .Config.Labels \"$LABEL.gateway-tls-ip\") \"-\"}} {{or (index .Config.Labels \"$LABEL.xray-proxy-ip\") \"-\"}}"
+  fi
+}
+
 relay_ports() {
-  {
-    echo "$LLM_PORT $PROXY_PORT"
-    if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
-      docker ps -aq --filter "label=$LABEL.login" \
-        | xargs -r docker inspect -f "{{index .Config.Labels \"$LABEL.llm-port\"}} {{index .Config.Labels \"$LABEL.proxy-port\"}}"
+  local llm proxy tls_ip proxy_ip
+  while read -r llm proxy tls_ip proxy_ip; do
+    if [ "$tls_ip" = - ]; then
+      if valid_port "$llm"; then echo "$llm"; fi
+      if valid_port "$proxy"; then echo "$proxy"; fi
     fi
-  } | tr ' ' '\n' | while read -r p; do valid_port "$p" && echo "$p" || true; done | sort -un
+  done | sort -un
+}
+
+direct_endpoints() {
+  local llm proxy tls_ip proxy_ip
+  while read -r llm proxy tls_ip proxy_ip; do
+    if valid_ip "$tls_ip" && valid_port "$llm"; then
+      printf '%s %s\n' "$tls_ip" "$llm"
+    fi
+    if valid_ip "$proxy_ip" && valid_port "$proxy"; then
+      printf '%s %s\n' "$proxy_ip" "$proxy"
+    fi
+  done | sort -u
 }
 
 fw_remove() {
@@ -332,21 +372,27 @@
 fw_apply() {
   need_root "firewall apply"
   command -v iptables >/dev/null || die "нет iptables (apt install iptables)"
+  local endpoints legacy_ports
+  endpoints=$(seat_endpoints)
+  legacy_ports=$(relay_ports <<<"$endpoints")
   if [ "$EGRESS" = open ]; then
     fw_remove
     log "ВНИМАНИЕ: EGRESS=open — из мест открыт любой выход наружу и во внутреннюю сеть; цепочка $CHAIN удалена"
-    relay_sync
+    relay_sync "$legacy_ports"
     return 0
   fi
   local rules=() src="-i $BRIDGE -s $NET_CIDR" item cidr proto ports list chunk
   rules+=("-A $CHAIN -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN")
-  # К gateway места ходят только через ретранслятор на хосте (INPUT). ACCEPT, а не RETURN:
-  # иначе пакет дойдёт до политики INPUT хоста, а она может быть DROP (ufw и т.п.)
-  IFS=, read -r -a list <<<"$(relay_ports | paste -sd,)"
+  # Старые места ходят к ретранслятору через INPUT хоста.
+  IFS=, read -r -a list <<<"$(paste -sd, <<<"$legacy_ports")"
   while [ ${#list[@]} -gt 0 ]; do
     chunk=$(IFS=,; echo "${list[*]:0:15}"); list=("${list[@]:15}")
     rules+=("-A $CHAIN $src -d $(bridge_ip)/32 -p tcp -m multiport --dports $chunk -m comment --comment gateway-ai-relay -j ACCEPT")
   done
+  while read -r cidr ports; do
+    [ -n "$cidr" ] || continue
+    rules+=("-A $CHAIN $src -d $cidr/32 -p tcp --dport $ports -j RETURN")
+  done <<<"$(direct_endpoints <<<"$endpoints")"
   for item in $ALLOW_OUT; do
     read -r cidr proto ports < <(parse_allow "$item")
     # multiport — до 15 портов (диапазон считается за два); делим список по 7
@@ -369,7 +415,7 @@
     iptables -w -C "$parent" -i "$BRIDGE" -j "$CHAIN" 2>/dev/null || iptables -w -I "$parent" 1 -i "$BRIDGE" -j "$CHAIN"
   done
   log "$CHAIN: ${#rules[@]} правил (DOCKER-USER и INPUT для $BRIDGE)"
-  relay_sync
+  relay_sync "$legacy_ports"
 }
 
 have_systemd() { command -v systemctl >/dev/null && [ -d /run/systemd/system ]; }
@@ -402,11 +448,23 @@
 # Ретранслятор gateway-ai: адрес моста:порт -> GATEWAY:порт. Нужен и в режиме open (имя gateway-ai).
 # Перезапуск — только при изменении настроек: рестарт рвёт текущие стримы LLM и туннели.
 relay_sync() {
+  local want=$1
+  if [ -z "$want" ]; then
+    if have_systemd; then
+      local p
+      for p in $(relay_instances); do
+        systemctl disable --now "$RELAY@$p.service" >/dev/null 2>&1 || true
+      done
+    fi
+    return 0
+  fi
   if ! have_systemd; then
     log "ВНИМАНИЕ: нет systemd — ретранслятор gateway-ai не установлен, места не достучатся до gateway"
     return 0
   fi
-  local gw=${GATEWAY:-$(relay_env_get GATEWAY)} socat_bin p unit_changed=0 env_changed=0 want
+  local gw=$GATEWAY socat_bin p unit_changed=0 env_changed=0
+  # Прямые подключения новых мест независимы от цели старого ретранслятора.
+  [ -z "$GATEWAY_TLS_IP" ] || gw=$(relay_env_get GATEWAY)
   if [ -z "$gw" ]; then
     log "ВНИМАНИЕ: GATEWAY не задан ($CONF) — ретранслятор gateway-ai не настроен"
     return 0
@@ -442,7 +500,6 @@
 EOF
   printf 'GATEWAY=%s\nLISTEN=%s\n' "$gw" "$(bridge_ip)" | put_if_changed "$RELAY_ENV" && env_changed=1
   [ "$unit_changed" = 0 ] || systemctl daemon-reload
-  want=$(relay_ports)
   for p in $(relay_instances); do
     grep -qx "$p" <<<"$want" || { systemctl disable --now "$RELAY@$p.service" >/dev/null 2>&1 || true; log "ретранслятор :$p убран"; }
   done
@@ -499,13 +556,14 @@
   if command -v systemctl >/dev/null; then
     echo "$UNIT: $(systemctl is-enabled "$UNIT" 2>/dev/null || true), $(systemctl is-active "$UNIT" 2>/dev/null || true)"
   fi
-  local gw=${GATEWAY:-$(relay_env_get GATEWAY)} rgw p
-  rgw=$(relay_env_get GATEWAY)
-  local addrs=""
-  [ -z "$gw" ] || addrs=$(getent ahostsv4 "$gw" | awk '{print $1}' | sort -u | paste -sd' ' || true)
-  echo "GATEWAY=${gw:-<не задан>} -> ${addrs:-<не резолвится>}"
-  [ -z "$rgw" ] || [ "$rgw" = "$gw" ] || echo "  ВНИМАНИЕ: ретранслятор настроен на $rgw — выполните 'vnc-seat.sh firewall apply'"
-  echo "gateway-ai в местах -> $(bridge_ip) (ретранслятор $RELAY@<порт>)"
+  local p
+  if [ -n "$GATEWAY_TLS_IP" ]; then
+    echo "LiteLLM: https://$GATEWAY (IP контейнеров: $GATEWAY_TLS_IP)"
+    echo "HTTP(S)_PROXY: http://$XRAY_PROXY_IP:$PROXY_PORT"
+  fi
+  local relay_gateway
+  relay_gateway=$(relay_env_get GATEWAY)
+  [ -z "$relay_gateway" ] || echo "gateway-ai старых мест -> $(bridge_ip) (ретранслятор на $relay_gateway)"
   if command -v systemctl >/dev/null; then
     for p in $(relay_instances); do
       echo "$RELAY@$p: $(systemctl is-enabled "$RELAY@$p.service" 2>/dev/null || true), $(systemctl is-active "$RELAY@$p.service" 2>/dev/null || true)$(ss -ltnH "sport = :$p" 2>/dev/null | grep -q . && echo ", слушает :$p" || true)"
@@ -516,10 +574,10 @@
 
 cmd_firewall() {
   local sub=${1:-status}
-  load_conf; check_net_conf 0
+  load_conf; select_gateway; check_net_conf 0
   case "$sub" in
     apply) fw_apply ;;
-    install) need_root "firewall install"; ensure_socat; fw_apply; [ "$EGRESS" = open ] || fw_install ;;
+    install) need_root "firewall install"; [ -n "$GATEWAY_TLS_IP" ] || ensure_socat; fw_apply; [ "$EGRESS" = open ] || fw_install ;;
     status) fw_status ;;
     *) die "firewall: apply | install | status" ;;
   esac
@@ -622,9 +680,12 @@
   # Места без шлюза (созданы прежней версией скрипта) остаются в сети Docker по умолчанию
   # DNS закрыт: встроенный DNS Docker при loopback-резолвере хоста (systemd-resolved, dnsmasq,
   # Docker Desktop) ходит наружу из пространства хоста, мимо фаервола. Поэтому upstream —
-  # заведомо немой адрес TEST-NET-1 (RFC 5737); имена мест и gateway-ai — из /etc/hosts.
-  # gateway-ai — адрес моста (ретранслятор на хосте): от IP настоящего gateway не зависит.
-  [ -z "${RELAY_IP:-}" ] || net=(--network "$NET_NAME" --add-host "gateway-ai:$RELAY_IP" --dns 192.0.2.1)
+  # заведомо немой адрес TEST-NET-1. Точное имя Nginx берём из /etc/hosts, чтобы сохранить TLS/SNI.
+  if [ -n "${GATEWAY_TLS_IP:-}" ]; then
+    net=(--network "$NET_NAME" --add-host "$GATEWAY:$GATEWAY_TLS_IP" --dns 192.0.2.1)
+  elif [ -n "${RELAY_IP:-}" ]; then
+    net=(--network "$NET_NAME" --add-host "gateway-ai:$RELAY_IP" --dns 192.0.2.1)
+  fi
   local ports=(-p "$BIND:$VNC_PORT:5901")
   [ -z "$SSH_PORT" ] || ports+=(-p "$BIND:$SSH_PORT:2222")
   if [ "$SUDO" = 1 ]; then
@@ -643,6 +704,8 @@
     --label "$LABEL.ssh-port=$SSH_PORT" --label "$LABEL.vnc-auth=$VNC_AUTH" --label "$LABEL.sudo=$SUDO" \
     --label "$LABEL.mem=$MEM" --label "$LABEL.cpus=$CPUS" --label "$LABEL.resolution=$RES" \
     --label "$LABEL.net=${RELAY_IP:+$NET_NAME}" --label "$LABEL.llm-port=${LLM_PORT:-}" --label "$LABEL.proxy-port=${PROXY_PORT:-}" \
+    --label "$LABEL.gateway-host=${GATEWAY_TLS_IP:+$GATEWAY}" --label "$LABEL.gateway-tls-ip=${GATEWAY_TLS_IP:-}" \
+    --label "$LABEL.xray-proxy-ip=${XRAY_PROXY_IP:-}" \
     "${net[@]}" "${ports[@]}" \
     -v "$c-home:/home/$LOGIN" -v "$c-state:/etc/ssh/hostkeys" \
     --restart unless-stopped --init --shm-size 512m --pids-limit 1024 \
@@ -715,24 +778,26 @@
   [[ $o_gw != http* ]] || die "--gateway — имя или IPv4 GATEWAY-AI (порт — --llm-port), а не URL"
 
   load_conf
-  # Ретранслятор один на хост, значит и gateway у всех мест один: --gateway не может спорить с conf
-  if [ -n "$o_gw" ] && [ -n "$GATEWAY" ] && [ "$o_gw" != "$GATEWAY" ]; then
-    die "--gateway $o_gw, а в $CONF GATEWAY=$GATEWAY: gateway общий для всех мест — поменяйте его в conf и 'vnc-seat.sh firewall apply'"
-  fi
-  local relay_gw
-  relay_gw=$(relay_env_get GATEWAY)
-  [ -z "$o_gw" ] || [ -z "$relay_gw" ] || [ "$o_gw" = "$relay_gw" ]     || log "ВНИМАНИЕ: ретранслятор переключается с $relay_gw на $o_gw — для всех мест"
-  GATEWAY=${o_gw:-${GATEWAY:-$relay_gw}} LLM_PORT=${o_llm:-$LLM_PORT} PROXY_PORT=${o_proxy:-$PROXY_PORT}
+  LLM_PORT=${o_llm:-$LLM_PORT} PROXY_PORT=${o_proxy:-$PROXY_PORT}
+  if [ "$LLM_PORT" != 443 ] && [ -n "$o_gw" ] && [ -n "$GATEWAY" ] && [ "$o_gw" != "$GATEWAY" ]; then
+    die "--gateway $o_gw, а в $CONF GATEWAY=$GATEWAY: HTTP-ретранслятор общий для старых мест"
+  fi
+  GATEWAY=${o_gw:-$GATEWAY}
+  select_gateway
+  check_net_conf 1
+  if [ -n "$GATEWAY_TLS_IP" ]; then
+    LLM_MODEL_DEFAULT=${LLM_MODEL_DEFAULT:-deepseek-v4.1-flash}
+    CLAUDE_MODEL_SONNET=${CLAUDE_MODEL_SONNET:-claude-sonnet-5-5}
+    CLAUDE_MODEL_HAIKU=${CLAUDE_MODEL_HAIKU:-claude-haiku-5-5}
+  fi
   LLM_API_KEY=${o_key:-$env_key}
   LLM_MODEL_DEFAULT=${o_model:-$LLM_MODEL_DEFAULT} LLM_MODEL_FAST=${o_fast:-${LLM_MODEL_FAST:-$LLM_MODEL_DEFAULT}}
   # shellcheck disable=SC2034  # читаются косвенно через ${!v}
   if [ -n "$o_cmodel" ]; then CLAUDE_MODEL_OPUS=$o_cmodel CLAUDE_MODEL_SONNET=$o_cmodel CLAUDE_MODEL_HAIKU=$o_cmodel; fi
-  [ "$CONF_FOUND" = 1 ] || [ -n "$GATEWAY" ] || die "нет $CONF: сначала 'vnc-seat.sh init' и впишите GATEWAY (или --gateway ИМЯ)"
-  check_net_conf 1
   local v
   if [ "$no_key" = 1 ]; then
     [ -z "$LLM_API_KEY" ] || die "--no-gateway-key вместе с ключом (--api-key или env LLM_API_KEY) — выберите одно"
-    log "--no-gateway-key: claude/codex/opencode/pi не настроены на шлюз; работают *-personal через прокси"
+    log "--no-gateway-key: claude/codex/opencode/pi/Continue без настройки шлюза; работают *-personal через прокси"
   elif [ -z "$LLM_API_KEY" ]; then
     check_keys_conf && auto_key=1 \
       || die "нужен ключ LiteLLM: --api-key KEY или env LLM_API_KEY (автовыпуск выключен: LITELLM_ADMIN_KEY в $CONF пуст); место без шлюза — --no-gateway-key"
@@ -770,18 +835,24 @@
 
   # Сеть и фаервол — до старта контейнера: у места не должно быть ни секунды без фильтра
   ensure_network
-  ensure_socat
+  [ -n "$GATEWAY_TLS_IP" ] || ensure_socat
   RELAY_IP=$(bridge_ip)
-  fw_apply
   if [ "$EGRESS" = filtered ] && [ ! -e "$UNIT_PATH" ]; then
     if have_systemd; then fw_install
     else log "ВНИМАНИЕ: нет systemd — после перезапуска docker вызывайте 'vnc-seat.sh firewall apply' сами"; fi
   fi
+  fw_apply
 
   new_envfile
   # Выпуск — последним перед запуском: на ошибках проверок выше ключ не должен остаться висеть
   [ "$auto_key" = 0 ] || key_issue
   local px="http://gateway-ai:$PROXY_PORT" np="gateway-ai,localhost,127.0.0.1,::1"
+  local llm_url="http://gateway-ai:$LLM_PORT"
+  if [ -n "$GATEWAY_TLS_IP" ]; then
+    px="http://$XRAY_PROXY_IP:$PROXY_PORT"
+    np="$GATEWAY,localhost,127.0.0.1,::1"
+    llm_url="https://$GATEWAY"
+  fi
   {
     echo "SEAT_NAME=$LOGIN"
     echo "SEAT_USER=$LOGIN"
@@ -789,10 +860,10 @@
     echo "SEAT_SUDO=$SUDO"
     echo "VNC_AUTH=$VNC_AUTH"
     echo "VNC_GEOMETRY=$RES"
-    # Весь веб — через Squid на gateway: DNS из мест закрыт, имена резолвит Squid
+    # Веб идёт через HTTP-прокси. Имя Nginx исключено из прокси для запросов к LiteLLM.
     printf '%s\n' "HTTP_PROXY=$px" "HTTPS_PROXY=$px" "http_proxy=$px" "https_proxy=$px" "NO_PROXY=$np" "no_proxy=$np"
     if [ -n "$LLM_API_KEY" ]; then
-      echo "LLM_GATEWAY_URL=http://gateway-ai:$LLM_PORT"
+      echo "LLM_GATEWAY_URL=$llm_url"
       echo "LLM_API_KEY=$LLM_API_KEY"
       echo "LLM_MODEL_DEFAULT=$LLM_MODEL_DEFAULT"
       echo "LLM_MODEL_FAST=$LLM_MODEL_FAST"
@@ -821,6 +892,8 @@
   BIND=$(lbl "$LOGIN" bind) VNC_PORT=$(lbl "$LOGIN" vnc-port) SSH_PORT=$(lbl "$LOGIN" ssh-port)
   VNC_AUTH=$(lbl "$LOGIN" vnc-auth) SUDO=$(lbl "$LOGIN" sudo) MEM=$(lbl "$LOGIN" mem) CPUS=$(lbl "$LOGIN" cpus) RES=$(lbl "$LOGIN" resolution)
   LLM_PORT=$(lbl "$LOGIN" llm-port) PROXY_PORT=$(lbl "$LOGIN" proxy-port) RELAY_IP=""
+  GATEWAY=$(lbl "$LOGIN" gateway-host) GATEWAY_TLS_IP=$(lbl "$LOGIN" gateway-tls-ip)
+  XRAY_PROXY_IP=$(lbl "$LOGIN" xray-proxy-ip)
   # Места прежней версии (метка gateway-ip=<IP gateway>) переходят на ретранслятор: gateway-ai = мост
   if [ -n "$(lbl "$LOGIN" net)$(lbl "$LOGIN" gateway-ip)" ]; then
     RELAY_IP=$(net_gateway) || die "нет сети $NET_NAME (адрес моста для gateway-ai)"
@@ -875,7 +948,7 @@
   check_login "$l"; need_docker
   ! exists "$l" || need_seat "$l"
   load_conf
-  GATEWAY=${GATEWAY:-$(relay_env_get GATEWAY)}
+  select_gateway
   local revoke=0
   if [ -n "$LITELLM_ADMIN_KEY" ]; then
     # Сначала в подоболочке: ошибка настроек ключей не должна мешать удалить место
~~~~

## 2026-12-03. Каталог LiteLLM в меню Codex

Добавлен URL каталога моделей для провайдера LiteLLM в автоматически создаваемом конфиге Codex.

### `image/rootfs/etc/coding-sandbox/templates/codex-config.toml.tmpl`

~~~~diff
--- a/image/rootfs/etc/coding-sandbox/templates/codex-config.toml.tmpl
+++ b/image/rootfs/etc/coding-sandbox/templates/codex-config.toml.tmpl
@@ -10,6 +10,7 @@
 [model_providers.litellm]
 name = "LiteLLM"
 base_url = "${LLM_GATEWAY_URL}/v1"
+model_catalog_url = "${LLM_GATEWAY_URL}/v1/models"
 env_key = "LITELLM_API_KEY"
 wire_api = "responses"
 requires_openai_auth = false
~~~~
