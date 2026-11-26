#!/usr/bin/env bash
# shellcheck disable=SC2015  # «проверка && проверка || die» — намеренно: die срабатывает при любой неудаче
# vnc-seat — рабочие места coding-sandbox (XFCE по VNC) на одной Debian-машине с Docker.
# Один контейнер на пользователя: vnc-<login>, тома vnc-<login>-home и vnc-<login>-state.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
IMAGE=${VNC_SEAT_IMAGE:-coding-sandbox/workstation:latest}
LABEL=vnc-seat
# Набор capabilities как у мест Ansible (docs/interfaces.md): без любой ломается вход или supervisord
CAPS=(CHOWN SETUID SETGID SYS_CHROOT KILL AUDIT_WRITE)
RE_LOGIN='^[a-z_][a-z0-9_-]{0,31}$'

die() { echo "vnc-seat: $*" >&2; exit 1; }
log() { echo "vnc-seat: $*" >&2; }

usage() {
  cat <<'EOF2'
Использование (нужен root: sudo):
  vnc-seat.sh init                 создать шаблон /etc/vnc-seat.conf (существующий не трогает)
  vnc-seat.sh build [--src DIR] [--image TAG]
  vnc-seat.sh create <login> [<password>] [опции]
      --vnc-port N        (по умолчанию первый свободный от 5901)
      --ssh-port N        (по умолчанию 22000 + (vnc-port - 5900))
      --no-ssh            SSH не публиковать
      --bind ADDR         (по умолчанию 0.0.0.0)
      --vnc-auth plain|vncauth   (по умолчанию plain: логин+пароль поверх TLS)
      --no-sudo           без sudo: cap_drop ALL + 6 caps + no-new-privileges (как места Ansible).
                          По умолчанию sudo по паролю: без no-new-privileges, caps Docker по умолчанию
      --mem 4g --cpus 2 --resolution 1920x1080 --image TAG
      Перекрывают /etc/vnc-seat.conf:
      --gateway ИМЯ|IP --llm-port N --proxy-port N --api-key KEY (или env LLM_API_KEY)
      --model M --fast-model M --claude-model M
  vnc-seat.sh firewall apply|install|status   egress-фильтр мест (iptables) и ретранслятор gateway-ai (systemd)
  vnc-seat.sh list
  vnc-seat.sh start|stop <login>
  vnc-seat.sh passwd <login> [<password>]
  vnc-seat.sh rm <login> [--purge [--yes]]
Пароль без аргумента берётся из env SEAT_PASSWORD или спрашивается дважды (не попадает в history).
Файл настроек — env VNC_SEAT_CONF (по умолчанию /etc/vnc-seat.conf).
EOF2
}


# ---- Файл настроек /etc/vnc-seat.conf ----
CONF=${VNC_SEAT_CONF:-/etc/vnc-seat.conf}
NET_NAME=vnc_net
# Имя моста фиксировано: правила фаервола ловят трафик мест по интерфейсу, а не по адресу
BRIDGE="br-vnc-seat"
CHAIN=VNC-SEAT-EGRESS
UNIT=vnc-seat-firewall.service
UNIT_PATH=/etc/systemd/system/$UNIT
# Ретранслятор: экземпляр шаблона = порт (LLM_PORT, PROXY_PORT); куда слать — в env-файле
RELAY=vnc-seat-relay
RELAY_PATH=/etc/systemd/system/$RELAY@.service
RELAY_ENV=/etc/vnc-seat-relay.env
RE_HOST='^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(\.([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?))*$'
RE_MODEL='^[][A-Za-z0-9._:/@+-]{1,200}$'
RE_KEY='^[A-Za-z0-9._~+/=-]{8,512}$'

conf_template() {
  cat <<'EOF'
# Настройки vnc-seat.sh (bash: КЛЮЧ=значение, без пробелов вокруг =). Права 0600, владелец root:
# здесь ключ LiteLLM. Флаги create (--gateway, --api-key, --model ...) перекрывают значения отсюда.

# GATEWAY-AI: хост, где работают LiteLLM и Squid, — имя (резолвится на этом хосте) или IPv4.
# Места ходят на него через ретранслятор на хосте и видят его как gateway-ai; имя резолвится
# на каждое соединение, поэтому смена IP gateway ничего не требует. Старый ключ GATEWAY_IP — синоним.
GATEWAY=CHANGE_ME
# LiteLLM на GATEWAY-AI
LLM_PORT=4000
# Squid на том же хосте: через него весь веб из мест (apt, npm, pip, git по https, подписки)
PROXY_PORT=3128

# Виртуальный ключ LiteLLM по умолчанию (лучше свой на каждое место: create --api-key).
# Пусто — claude/codex/opencode/pi не настраиваются на шлюз, остаются *-personal и прокси.
LLM_API_KEY=
# Имена моделей в LiteLLM: для codex/opencode/pi и для Claude Code
LLM_MODEL_DEFAULT=
LLM_MODEL_FAST=
CLAUDE_MODEL_OPUS=
CLAUDE_MODEL_SONNET=
CLAUDE_MODEL_HAIKU=

# Подсеть docker-сети vnc_net (места друг друга не видят: enable_icc=false)
NET_CIDR=172.31.0.0/24
# Дополнительные разрешённые направления через пробел: cidr:порты/proto,
# например внутренний GitLab: ALLOW_OUT="10.0.5.17/32:22,443/tcp"
ALLOW_OUT=""
# filtered — из мест только gateway (LiteLLM, Squid) и ALLOW_OUT; open — без ограничений
EGRESS=filtered
EOF
}

valid_ip() {
  local IFS=. o
  [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  for o in $1; do [ "$o" -le 255 ] || return 1; done
}
valid_cidr() {
  [[ $1 =~ ^([0-9.]+)(/([0-9]{1,2}))?$ ]] || return 1
  valid_ip "${BASH_REMATCH[1]}" && [ "${BASH_REMATCH[3]:-32}" -le 32 ]
}
valid_port() { [[ $1 =~ ^[0-9]{1,5}$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }
# Имя по RFC 1123 или IPv4; «1.2.3.999» похоже на IP — именем его не считаем
valid_host() {
  if [[ $1 =~ ^[0-9.]+$ ]]; then valid_ip "$1"; else [ ${#1} -le 253 ] && [[ $1 =~ $RE_HOST ]]; fi
}

# Адрес моста br-vnc-seat — первый адрес NET_CIDR: на нём слушает ретранслятор, это gateway-ai мест
bridge_ip() {
  local a b c d len=${NET_CIDR#*/} n
  IFS=. read -r a b c d <<<"${NET_CIDR%/*}"
  n=$(( ((a << 24 | b << 16 | c << 8 | d) & (0xFFFFFFFF << (32 - len)) & 0xFFFFFFFF) + 1 ))
  echo "$((n >> 24 & 255)).$((n >> 16 & 255)).$((n >> 8 & 255)).$((n & 255))"
}

# Значение из env-файла ретранслятора (не source: файл читается и при битом conf)
relay_env_get() { [ -r "$RELAY_ENV" ] && sed -n "s/^$1=//p" "$RELAY_ENV" | tail -n 1 || true; }

load_conf() {
  GATEWAY="" GATEWAY_IP="" LLM_PORT=4000 PROXY_PORT=3128 LLM_API_KEY="" LLM_MODEL_DEFAULT="" LLM_MODEL_FAST=""
  CLAUDE_MODEL_OPUS="" CLAUDE_MODEL_SONNET="" CLAUDE_MODEL_HAIKU="" NET_CIDR=172.31.0.0/24 ALLOW_OUT="" EGRESS=filtered
  if [ ! -e "$CONF" ]; then CONF_FOUND=0; return 0; fi
  CONF_FOUND=1
  [ -r "$CONF" ] || die "$CONF не читается — запустите через sudo"
  local st
  st=$(stat -L -c '%u %a' "$CONF")
  # Файл source-ится от root: чужой или общедоступный на запись файл = выполнение чужого кода
  [ "${st%% *}" = 0 ] || die "$CONF: владелец не root — не читаю"
  (( (8#${st##* } & 8#022) == 0 )) || die "$CONF: доступен на запись группе или всем (права ${st##* }) — не читаю"
  (( (8#${st##* } & 8#004) == 0 )) || log "ВНИМАНИЕ: $CONF читается всеми, а в нём ключ LiteLLM: chmod 600 $CONF"
  # shellcheck source=/dev/null
  . "$CONF"
  # Конфиги прежней версии: GATEWAY_IP=<IPv4>
  GATEWAY=${GATEWAY:-$GATEWAY_IP}
}

# Проверка сети и шлюза; $1=1 — GATEWAY обязателен
check_net_conf() {
  [ "${1:-0}" = 0 ] || [ -n "$GATEWAY" ] || die "GATEWAY не задан: имя или IPv4 GATEWAY-AI ($CONF или --gateway)"
  [ -z "$GATEWAY" ] || valid_host "$GATEWAY" || die "GATEWAY='$GATEWAY': нужно имя хоста (RFC 1123) или IPv4-адрес"
  valid_port "$LLM_PORT" || die "LLM_PORT='$LLM_PORT': недопустимый порт"
  valid_port "$PROXY_PORT" || die "PROXY_PORT='$PROXY_PORT': недопустимый порт"
  valid_cidr "$NET_CIDR" && [[ $NET_CIDR == */* ]] && [ "${NET_CIDR#*/}" -le 30 ] \
    || die "NET_CIDR='$NET_CIDR': нужна подсеть вида 172.31.0.0/24 (не уже /30)"
  case "$EGRESS" in filtered|open) ;; *) die "EGRESS='$EGRESS': filtered или open" ;; esac
  local item
  for item in $ALLOW_OUT; do parse_allow "$item" >/dev/null; done
}

# cidr:порты/proto -> "cidr proto порты" (диапазоны a-b в синтаксисе iptables a:b)
parse_allow() {
  local re='^([0-9./]+):([0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*)/(tcp|udp)$' p a b
  [[ $1 =~ $re ]] || die "ALLOW_OUT: '$1' — нужен формат cidr:порты/proto, например 10.0.5.17/32:22,443/tcp"
  local cidr=${BASH_REMATCH[1]} ports=${BASH_REMATCH[2]} proto=${BASH_REMATCH[6]}
  valid_cidr "$cidr" || die "ALLOW_OUT: '$cidr' — не IPv4/CIDR"
  local IFS=,
  for p in $ports; do
    a=${p%-*} b=${p#*-}
    valid_port "$a" && valid_port "$b" && [ "$a" -le "$b" ] || die "ALLOW_OUT: порт '$p' недопустим"
  done
  echo "$cidr $proto ${ports//-/:}"
}

cmd_init() {
  if [ -e "$CONF" ]; then log "$CONF уже есть — не трогаю"; return 0; fi
  [ -w "$(dirname "$CONF")" ] || die "нет прав на запись в $(dirname "$CONF") — запустите через sudo"
  (umask 077; conf_template > "$CONF.tmp")
  chmod 0600 "$CONF.tmp"
  [ "$(id -u)" != 0 ] || chown root:root "$CONF.tmp"
  mv "$CONF.tmp" "$CONF"
  echo "создан $CONF — впишите GATEWAY и ключ/модели LiteLLM"
}

# ---- Сеть мест ----
# Адрес моста сети. Прежняя версия создавала сеть без --gateway: тогда поле пустое, а Docker
# берёт первый адрес подсети
net_gateway() {
  local gw subnet
  gw=$(docker network inspect -f '{{range .IPAM.Config}}{{.Gateway}}{{end}}' "$NET_NAME") || return 1
  subnet=$(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' "$NET_NAME")
  [ -n "$gw" ] && echo "$gw" || NET_CIDR=$subnet bridge_ip
}

ensure_network() {
  if docker network inspect "$NET_NAME" >/dev/null 2>&1; then
    local subnet br
    subnet=$(docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' "$NET_NAME")
    br=$(docker network inspect -f '{{index .Options "com.docker.network.bridge.name"}}' "$NET_NAME")
    [ "$subnet" = "$NET_CIDR" ] || die "сеть $NET_NAME уже есть с подсетью $subnet, а NET_CIDR=$NET_CIDR"
    [ "$br" = "$BRIDGE" ] || die "сеть $NET_NAME создана не vnc-seat (мост '$br', нужен $BRIDGE) — правила фаервола её не покроют"
    [ "$(net_gateway)" = "$(bridge_ip)" ] || die "у сети $NET_NAME адрес моста $(net_gateway), а ретранслятор слушает $(bridge_ip)"
  else
    docker network create --driver bridge --subnet "$NET_CIDR" --gateway "$(bridge_ip)" \
      -o com.docker.network.bridge.name="$BRIDGE" \
      -o com.docker.network.bridge.enable_icc=false \
      --label "$LABEL.net=1" "$NET_NAME" >/dev/null
    log "создана сеть $NET_NAME ($NET_CIDR, мост $BRIDGE, контейнеры друг друга не видят)"
  fi
}

# ---- Фаервол: цепочка VNC-SEAT-EGRESS из DOCKER-USER (наружу) и INPUT (к самому хосту) ----
need_root() { [ "$(id -u)" = 0 ] || die "$1: нужен root (sudo)"; }

# Порты ретранслятора: из conf и из меток мест (место могли создать с --llm-port/--proxy-port)
relay_ports() {
  {
    echo "$LLM_PORT $PROXY_PORT"
    if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
      docker ps -aq --filter "label=$LABEL.login" \
        | xargs -r docker inspect -f "{{index .Config.Labels \"$LABEL.llm-port\"}} {{index .Config.Labels \"$LABEL.proxy-port\"}}"
    fi
  } | tr ' ' '\n' | while read -r p; do valid_port "$p" && echo "$p" || true; done | sort -un
}

fw_remove() {
  local parent
  for parent in DOCKER-USER INPUT; do
    while iptables -w -C "$parent" -i "$BRIDGE" -j "$CHAIN" 2>/dev/null; do
      iptables -w -D "$parent" -i "$BRIDGE" -j "$CHAIN"
    done
  done
  if iptables -w -n -L "$CHAIN" >/dev/null 2>&1; then
    iptables -w -F "$CHAIN"; iptables -w -X "$CHAIN"
  fi
}

fw_apply() {
  need_root "firewall apply"
  command -v iptables >/dev/null || die "нет iptables (apt install iptables)"
  if [ "$EGRESS" = open ]; then
    fw_remove
    log "ВНИМАНИЕ: EGRESS=open — из мест открыт любой выход наружу и во внутреннюю сеть; цепочка $CHAIN удалена"
    relay_sync
    return 0
  fi
  local rules=() src="-i $BRIDGE -s $NET_CIDR" item cidr proto ports list chunk
  rules+=("-A $CHAIN -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN")
  # К gateway места ходят только через ретранслятор на хосте (INPUT). ACCEPT, а не RETURN:
  # иначе пакет дойдёт до политики INPUT хоста, а она может быть DROP (ufw и т.п.)
  IFS=, read -r -a list <<<"$(relay_ports | paste -sd,)"
  while [ ${#list[@]} -gt 0 ]; do
    chunk=$(IFS=,; echo "${list[*]:0:15}"); list=("${list[@]:15}")
    rules+=("-A $CHAIN $src -d $(bridge_ip)/32 -p tcp -m multiport --dports $chunk -m comment --comment gateway-ai-relay -j ACCEPT")
  done
  for item in $ALLOW_OUT; do
    read -r cidr proto ports < <(parse_allow "$item")
    # multiport — до 15 портов (диапазон считается за два); делим список по 7
    IFS=, read -r -a list <<<"$ports"
    while [ ${#list[@]} -gt 0 ]; do
      chunk=$(IFS=,; echo "${list[*]:0:7}"); list=("${list[@]:7}")
      rules+=("-A $CHAIN $src -d $cidr -p $proto -m multiport --dports $chunk -m comment --comment allow-out -j RETURN")
    done
  done
  rules+=("-A $CHAIN -i $BRIDGE -m limit --limit 10/min --limit-burst 20 -j LOG --log-prefix \"VNC-SEAT-DROP \" --log-level 4")
  # По интерфейсу, а не по подсети: адрес внутри контейнера можно подменить
  rules+=("-A $CHAIN -i $BRIDGE -j DROP")

  # DOCKER-USER создаёт dockerd; если мы раньше него — создаём сами, Docker её подхватит
  iptables -w -n -L DOCKER-USER >/dev/null 2>&1 || iptables -w -N DOCKER-USER
  # Объявление цепочки в --noflush сбрасывает только её: flush и заполнение одной транзакцией
  { echo "*filter"; echo ":$CHAIN - [0:0]"; printf '%s\n' "${rules[@]}"; echo COMMIT; } | iptables-restore -w --noflush
  local parent
  for parent in DOCKER-USER INPUT; do
    iptables -w -C "$parent" -i "$BRIDGE" -j "$CHAIN" 2>/dev/null || iptables -w -I "$parent" 1 -i "$BRIDGE" -j "$CHAIN"
  done
  log "$CHAIN: ${#rules[@]} правил (DOCKER-USER и INPUT для $BRIDGE)"
  relay_sync
}

have_systemd() { command -v systemctl >/dev/null && [ -d /run/systemd/system ]; }

ensure_socat() {
  command -v socat >/dev/null && return 0
  command -v apt-get >/dev/null || die "нужен socat (ретранслятор gateway-ai): установите пакет socat"
  log "ставлю socat (ретранслятор gateway-ai)…"
  export DEBIAN_FRONTEND=noninteractive
  apt-get install -y -qq socat >/dev/null || { apt-get update -qq >/dev/null && apt-get install -y -qq socat >/dev/null; } \
    || die "не удалось поставить socat — поставьте вручную: apt-get install socat"
}

# Записать файл, только если содержимое изменилось; 0 — изменился
put_if_changed() {
  local f=$1 tmp="$1.tmp"
  cat > "$tmp"
  if cmp -s "$tmp" "$f"; then rm -f "$tmp"; return 1; fi
  chmod 0644 "$tmp"; mv "$tmp" "$f"
}

# Экземпляры ретранслятора, известные systemd (включённые или загруженные)
relay_instances() {
  {
    systemctl list-units --all --plain --no-legend "$RELAY@*.service" 2>/dev/null | awk '{print $1}'
    find /etc/systemd/system -path "*.wants/$RELAY@*.service" -printf '%f\n' 2>/dev/null
  } | sed -n "s/^$RELAY@\([0-9]*\)\.service$/\1/p" | sort -un
}

# Ретранслятор gateway-ai: адрес моста:порт -> GATEWAY:порт. Нужен и в режиме open (имя gateway-ai).
# Перезапуск — только при изменении настроек: рестарт рвёт текущие стримы LLM и туннели.
relay_sync() {
  if ! have_systemd; then
    log "ВНИМАНИЕ: нет systemd — ретранслятор gateway-ai не установлен, места не достучатся до gateway"
    return 0
  fi
  local gw=${GATEWAY:-$(relay_env_get GATEWAY)} socat_bin p unit_changed=0 env_changed=0 want
  if [ -z "$gw" ]; then
    log "ВНИМАНИЕ: GATEWAY не задан ($CONF) — ретранслятор gateway-ai не настроен"
    return 0
  fi
  socat_bin=$(command -v socat) || die "нет socat — ретранслятор gateway-ai не запустить (apt-get install socat или 'vnc-seat.sh firewall install')"
  put_if_changed "$RELAY_PATH" <<EOF && unit_changed=1
# Создан vnc-seat.sh. Экземпляр = порт: адрес моста $BRIDGE:%i -> GATEWAY:%i (env: $RELAY_ENV)
[Unit]
Description=vnc-seat: ретранслятор gateway-ai:%i -> GATEWAY:%i
Wants=network-online.target
After=network-online.target nss-lookup.target
StartLimitIntervalSec=0

[Service]
EnvironmentFile=$RELAY_ENV
# fork: адрес GATEWAY резолвится в дочернем процессе на каждое соединение — новый IP gateway
# подхватывается без рестарта. freebind: адрес моста появляется только вместе с сетью Docker,
# а так юнит не зависит от порядка старта и рестартов docker. Без -T: стримы LLM и CONNECT-туннели
# не рвутся по простою; keepalive — чтобы оборванные соединения не висели вечно.
ExecStart=$socat_bin TCP4-LISTEN:%i,bind=\${LISTEN},reuseaddr,fork,freebind,keepalive TCP4:\${GATEWAY}:%i,keepalive
Restart=always
RestartSec=2
DynamicUser=yes
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
EOF
  printf 'GATEWAY=%s\nLISTEN=%s\n' "$gw" "$(bridge_ip)" | put_if_changed "$RELAY_ENV" && env_changed=1
  [ "$unit_changed" = 0 ] || systemctl daemon-reload
  want=$(relay_ports)
  for p in $(relay_instances); do
    grep -qx "$p" <<<"$want" || { systemctl disable --now "$RELAY@$p.service" >/dev/null 2>&1 || true; log "ретранслятор :$p убран"; }
  done
  for p in $want; do
    systemctl enable "$RELAY@$p.service" >/dev/null 2>&1
    if [ "$unit_changed$env_changed" != 00 ]; then systemctl restart "$RELAY@$p.service"
    else systemctl start "$RELAY@$p.service"; fi
  done
  log "ретранслятор gateway-ai ($(bridge_ip)) -> $gw, порты: $(paste -sd' ' <<<"$want")"
}

fw_install() {
  need_root "firewall install"
  command -v systemctl >/dev/null && [ -d /run/systemd/system ] \
    || die "нет systemd: после перезапуска docker/перезагрузки вызывайте 'vnc-seat.sh firewall apply' сами"
  local self
  self=$(readlink -f "${BASH_SOURCE[0]}")
  cat > "$UNIT_PATH.tmp" <<EOF
# Создан vnc-seat.sh firewall install. Скрипт: $self
[Unit]
Description=vnc-seat: egress-фильтр мест (цепочка $CHAIN)
After=docker.service
# Перезапуск docker перезапускает и этот юнит — правила ставятся заново
PartOf=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
Environment=VNC_SEAT_CONF=$CONF
ExecStart="$self" firewall apply

[Install]
WantedBy=multi-user.target docker.service
EOF
  mv "$UNIT_PATH.tmp" "$UNIT_PATH"
  systemctl daemon-reload
  systemctl enable "$UNIT" >/dev/null 2>&1
  systemctl restart "$UNIT"
  log "установлен и включён $UNIT"
}

fw_status() {
  need_root "firewall status"
  echo "EGRESS=$EGRESS ($CONF)"
  if iptables -w -n -L "$CHAIN" >/dev/null 2>&1; then
    iptables -w -n -v -L "$CHAIN" --line-numbers
  else
    echo "цепочки $CHAIN нет"
  fi
  local parent
  for parent in DOCKER-USER INPUT; do
    echo "$parent -> $CHAIN: $(iptables -w -S "$parent" 2>/dev/null | grep -c -- "-j $CHAIN" || true)"
  done
  if command -v systemctl >/dev/null; then
    echo "$UNIT: $(systemctl is-enabled "$UNIT" 2>/dev/null || true), $(systemctl is-active "$UNIT" 2>/dev/null || true)"
  fi
  local gw=${GATEWAY:-$(relay_env_get GATEWAY)} rgw p
  rgw=$(relay_env_get GATEWAY)
  local addrs=""
  [ -z "$gw" ] || addrs=$(getent ahostsv4 "$gw" | awk '{print $1}' | sort -u | paste -sd' ' || true)
  echo "GATEWAY=${gw:-<не задан>} -> ${addrs:-<не резолвится>}"
  [ -z "$rgw" ] || [ "$rgw" = "$gw" ] || echo "  ВНИМАНИЕ: ретранслятор настроен на $rgw — выполните 'vnc-seat.sh firewall apply'"
  echo "gateway-ai в местах -> $(bridge_ip) (ретранслятор $RELAY@<порт>)"
  if command -v systemctl >/dev/null; then
    for p in $(relay_instances); do
      echo "$RELAY@$p: $(systemctl is-enabled "$RELAY@$p.service" 2>/dev/null || true), $(systemctl is-active "$RELAY@$p.service" 2>/dev/null || true)$(ss -ltnH "sport = :$p" 2>/dev/null | grep -q . && echo ", слушает :$p" || true)"
    done
    [ -n "$(relay_instances)" ] || echo "$RELAY: не установлен"
  fi
}

cmd_firewall() {
  local sub=${1:-status}
  load_conf; check_net_conf 0
  case "$sub" in
    apply) fw_apply ;;
    install) need_root "firewall install"; ensure_socat; fw_apply; [ "$EGRESS" = open ] || fw_install ;;
    status) fw_status ;;
    *) die "firewall: apply | install | status" ;;
  esac
}

need_docker() {
  command -v docker >/dev/null || die "docker не найден (apt install docker.io или Docker CE)"
  docker info >/dev/null 2>&1 || die "docker daemon недоступен (запущен? есть права на /var/run/docker.sock?)"
}

check_login() {
  local l=$1
  [[ $l =~ $RE_LOGIN ]] || die "логин '$l': нужно ^[a-z_][a-z0-9_-]{0,31}\$"
  case "$l" in
    root|daemon|bin|sys|sync|adm|sudo|shadow|staff|users|nogroup|nobody|sshd|messagebus|admin|wheel|operator|systemd-*|_*)
      die "логин '$l': системное имя" ;;
  esac
}

cname() { echo "vnc-$1"; }
exists() { docker container inspect "$(cname "$1")" >/dev/null 2>&1; }
need_seat() {
  exists "$1" || die "места $1 нет (vnc-seat.sh list)"
  [ "$(docker inspect -f "{{index .Config.Labels \"$LABEL.login\"}}" "$(cname "$1")")" = "$1" ] \
    || die "контейнер $(cname "$1") создан не vnc-seat — не трогаю"
}
lbl() { docker inspect -f "{{index .Config.Labels \"$LABEL.$2\"}}" "$(cname "$1")"; }

# Порт занят, если его слушает кто-то на хосте или он уже опубликован любым контейнером (в т.ч. остановленным)
port_busy() {
  # Без grep -q в конвейере: при pipefail ранний выход grep даёт SIGPIPE слева и ложное «свободен»
  local p=$1 listen="" pub
  if command -v ss >/dev/null; then listen=$(ss -ltnH 2>/dev/null | awk '{print $4}'); fi
  pub=$(docker ps -aq | xargs -r docker inspect -f '{{range .HostConfig.PortBindings}}{{range .}}{{.HostPort}} {{end}}{{end}}' | tr ' ' '\n')
  grep -qE "[:.]$p\$" <<<"$listen" || grep -qx "$p" <<<"$pub"
}
check_port() {
  [[ $1 =~ ^[0-9]{1,5}$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ] || die "порт '$1' недопустим"
  ! port_busy "$1" || die "порт $1 занят"
}

read_password() {
  # $1 — пароль из аргумента (может быть пустым)
  local p=${1:-${SEAT_PASSWORD:-}} p2
  if [ -z "$p" ]; then
    [ -t 0 ] || die "пароль не задан: аргумент, env SEAT_PASSWORD или интерактивный ввод с терминала"
    read -rsp "Пароль для $LOGIN: " p; echo >&2
    read -rsp "Ещё раз: " p2; echo >&2
    [ "$p" = "$p2" ] || die "пароли не совпали"
  fi
  # Те же правила, что в entrypoint: env-файл Docker не умеет кавычки и пробелы по краям
  [[ $p =~ ^[[:graph:]]{8,128}$ ]] || die "пароль: 8–128 видимых символов без пробелов"
  PASSWORD=$p
}

host_ip() {
  local ip
  ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1;i<NF;i++) if ($i=="src") print $(i+1)}')
  [ -n "$ip" ] || ip=$(hostname -I 2>/dev/null | awk '{print $1}')
  echo "${ip:-<адрес-хоста>}"
}

wait_healthy() {
  local c=$1 s i
  for i in $(seq 1 90); do
    s=$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "$c")
    case "$s" in
      "running healthy") return 0 ;;
      exited*|dead*) break ;;
    esac
    [ "$i" -lt 90 ] && sleep 2
  done
  docker logs --tail 30 "$c" >&2 || true
  die "$c не стал healthy (состояние: $s)"
}

print_info() {
  local l=$1 c bind vport sport auth ip
  c=$(cname "$l")
  bind=$(lbl "$l" bind) vport=$(lbl "$l" vnc-port) sport=$(lbl "$l" ssh-port) auth=$(lbl "$l" vnc-auth)
  ip=$bind; [ "$bind" = 0.0.0.0 ] && ip=$(host_ip)
  echo
  if [ "$auth" = plain ]; then
    echo "VNC: $ip:$vport логин $l (VeNCrypt X509Plain/TLSPlain, пароль — пароль места)"
    echo "     сертификат SHA-256: $(docker exec "$c" openssl x509 -in /etc/ssh/hostkeys/vnc-tls.crt -noout -fingerprint -sha256 | cut -d= -f2)"
  else
    echo "VNC: $ip:$vport логин $l (VncAuth: первые 8 символов пароля, БЕЗ шифрования)"
  fi
  if [ -n "$sport" ]; then
    echo "SSH: ssh -p $sport $l@$ip"
    docker exec "$c" sh -c 'for k in /etc/ssh/hostkeys/ssh_host_*_key.pub; do ssh-keygen -lf "$k"; done' | sed 's/^/     ключ хоста: /'
  fi
}

# Запуск контейнера по глобальным LOGIN, IMAGE, VNC_PORT, SSH_PORT, BIND, VNC_AUTH, SUDO, MEM, CPUS, RES
# и env-файлу $1. Метки хранят параметры, чтобы passwd мог пересоздать место так же.
run_seat() {
  local envf=$1 c sec=() net=()
  c=$(cname "$LOGIN")
  # Места без шлюза (созданы прежней версией скрипта) остаются в сети Docker по умолчанию
  # DNS закрыт: встроенный DNS Docker при loopback-резолвере хоста (systemd-resolved, dnsmasq,
  # Docker Desktop) ходит наружу из пространства хоста, мимо фаервола. Поэтому upstream —
  # заведомо немой адрес TEST-NET-1 (RFC 5737); имена мест и gateway-ai — из /etc/hosts.
  # gateway-ai — адрес моста (ретранслятор на хосте): от IP настоящего gateway не зависит.
  [ -z "${RELAY_IP:-}" ] || net=(--network "$NET_NAME" --add-host "gateway-ai:$RELAY_IP" --dns 192.0.2.1)
  local ports=(-p "$BIND:$VNC_PORT:5901")
  [ -z "$SSH_PORT" ] || ports+=(-p "$BIND:$SSH_PORT:2222")
  if [ "$SUDO" = 1 ]; then
    # sudo — setuid-бинарь: под no-new-privileges он не повышает права. Явно =false,
    # потому что демон может включать no-new-privileges для всех контейнеров (как у мест Ansible).
    sec=(--security-opt no-new-privileges=false)
  else
    sec=(--cap-drop ALL --security-opt no-new-privileges=true)
    for cap in "${CAPS[@]}"; do sec+=(--cap-add "$cap"); done
  fi
  docker volume create --label "$LABEL.login=$LOGIN" "$c-home" >/dev/null
  docker volume create --label "$LABEL.login=$LOGIN" "$c-state" >/dev/null
  docker run -d --name "$c" --hostname "$LOGIN" \
    --env-file "$envf" \
    --label "$LABEL.login=$LOGIN" --label "$LABEL.bind=$BIND" --label "$LABEL.vnc-port=$VNC_PORT" \
    --label "$LABEL.ssh-port=$SSH_PORT" --label "$LABEL.vnc-auth=$VNC_AUTH" --label "$LABEL.sudo=$SUDO" \
    --label "$LABEL.mem=$MEM" --label "$LABEL.cpus=$CPUS" --label "$LABEL.resolution=$RES" \
    --label "$LABEL.net=${RELAY_IP:+$NET_NAME}" --label "$LABEL.llm-port=${LLM_PORT:-}" --label "$LABEL.proxy-port=${PROXY_PORT:-}" \
    "${net[@]}" "${ports[@]}" \
    -v "$c-home:/home/$LOGIN" -v "$c-state:/etc/ssh/hostkeys" \
    --restart unless-stopped --init --shm-size 512m --pids-limit 1024 \
    --memory "$MEM" --cpus "$CPUS" \
    "${sec[@]}" \
    "$IMAGE" >/dev/null
}

# Env-файл 0600 во временном каталоге: пароль и ключ не попадают в argv (ps) и history
new_envfile() {
  TMPD=$(mktemp -d)
  trap 'rm -rf "$TMPD"' EXIT
  ENVF=$TMPD/seat.env
  (umask 077; : > "$ENVF")
}

cmd_build() {
  local src=$SCRIPT_DIR/../image
  while [ $# -gt 0 ]; do
    case "$1" in
      --src) src=${2:?}; shift 2 ;;
      --image) IMAGE=${2:?}; shift 2 ;;
      *) die "build: неизвестная опция $1" ;;
    esac
  done
  [ -f "$src/Dockerfile" ] || die "нет $src/Dockerfile"
  need_docker
  docker build -t "$IMAGE" "$src"
  echo "образ: $IMAGE"
}

cmd_create() {
  [ $# -ge 1 ] || { usage; exit 2; }
  LOGIN=$1; shift
  local pass_arg=""
  if [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; then pass_arg=$1; shift; fi
  VNC_PORT="" SSH_PORT="" BIND=0.0.0.0 VNC_AUTH=plain SUDO=1 MEM=4g CPUS=2 RES=1920x1080
  # Ключ из env запоминаем до conf: env и флаг важнее значения по умолчанию из файла
  local no_ssh=0 env_key=${LLM_API_KEY:-} o_gw="" o_key="" o_model="" o_fast="" o_cmodel="" o_llm="" o_proxy=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --vnc-port) VNC_PORT=${2:?}; shift 2 ;;
      --ssh-port) SSH_PORT=${2:?}; shift 2 ;;
      --no-ssh) no_ssh=1; shift ;;
      --bind) BIND=${2:?}; shift 2 ;;
      --vnc-auth) VNC_AUTH=${2:?}; shift 2 ;;
      --sudo) SUDO=1; shift ;;
      --no-sudo) SUDO=0; shift ;;
      --mem) MEM=${2:?}; shift 2 ;;
      --cpus) CPUS=${2:?}; shift 2 ;;
      --resolution) RES=${2:?}; shift 2 ;;
      --image) IMAGE=${2:?}; shift 2 ;;
      --gateway) o_gw=${2:?}; shift 2 ;;
      --llm-port) o_llm=${2:?}; shift 2 ;;
      --proxy|--proxy-port) o_proxy=${2:?}; shift 2 ;;
      --api-key) o_key=${2:?}; shift 2 ;;
      --model) o_model=${2:?}; shift 2 ;;
      --fast-model) o_fast=${2:?}; shift 2 ;;
      --claude-model) o_cmodel=${2:?}; shift 2 ;;
      *) die "create: неизвестная опция $1" ;;
    esac
  done
  check_login "$LOGIN"
  case "$VNC_AUTH" in plain|vncauth) ;; *) die "--vnc-auth: plain или vncauth" ;; esac
  [[ $RES =~ ^[0-9]{3,5}x[0-9]{3,5}$ ]] || die "--resolution: ШИРИНАxВЫСОТА"
  [[ $BIND =~ ^[0-9a-fA-F.:]+$ ]] || die "--bind: IP-адрес"
  [[ $MEM =~ ^[0-9]+[kmgKMG]?$ ]] || die "--mem: например 4g"
  [[ $CPUS =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "--cpus: например 2"
  [[ $o_gw != http* ]] || die "--gateway — имя или IPv4 GATEWAY-AI (порт — --llm-port), а не URL"

  load_conf
  # Ретранслятор один на хост, значит и gateway у всех мест один: --gateway не может спорить с conf
  if [ -n "$o_gw" ] && [ -n "$GATEWAY" ] && [ "$o_gw" != "$GATEWAY" ]; then
    die "--gateway $o_gw, а в $CONF GATEWAY=$GATEWAY: gateway общий для всех мест — поменяйте его в conf и 'vnc-seat.sh firewall apply'"
  fi
  local relay_gw
  relay_gw=$(relay_env_get GATEWAY)
  [ -z "$o_gw" ] || [ -z "$relay_gw" ] || [ "$o_gw" = "$relay_gw" ]     || log "ВНИМАНИЕ: ретранслятор переключается с $relay_gw на $o_gw — для всех мест"
  GATEWAY=${o_gw:-${GATEWAY:-$relay_gw}} LLM_PORT=${o_llm:-$LLM_PORT} PROXY_PORT=${o_proxy:-$PROXY_PORT}
  LLM_API_KEY=${o_key:-${env_key:-$LLM_API_KEY}}
  LLM_MODEL_DEFAULT=${o_model:-$LLM_MODEL_DEFAULT} LLM_MODEL_FAST=${o_fast:-${LLM_MODEL_FAST:-$LLM_MODEL_DEFAULT}}
  # shellcheck disable=SC2034  # читаются косвенно через ${!v}
  if [ -n "$o_cmodel" ]; then CLAUDE_MODEL_OPUS=$o_cmodel CLAUDE_MODEL_SONNET=$o_cmodel CLAUDE_MODEL_HAIKU=$o_cmodel; fi
  [ "$CONF_FOUND" = 1 ] || [ -n "$GATEWAY" ] || die "нет $CONF: сначала 'vnc-seat.sh init' и впишите GATEWAY (или --gateway ИМЯ)"
  check_net_conf 1
  local v
  if [ -n "$LLM_API_KEY" ]; then
    [[ $LLM_API_KEY =~ $RE_KEY ]] || die "LLM_API_KEY: недопустимый формат (значение не показываю)"
    [ -n "$LLM_MODEL_DEFAULT" ] || die "задан ключ LiteLLM, но нет LLM_MODEL_DEFAULT (conf или --model)"
  else
    log "ключа LiteLLM нет: claude/codex/opencode/pi не настроены на шлюз; работают *-personal через прокси"
  fi
  for v in LLM_MODEL_DEFAULT LLM_MODEL_FAST CLAUDE_MODEL_OPUS CLAUDE_MODEL_SONNET CLAUDE_MODEL_HAIKU; do
    [ -z "${!v}" ] || [[ ${!v} =~ $RE_MODEL ]] || die "$v: недопустимый формат"
  done
  need_root create
  need_docker
  ! exists "$LOGIN" || die "контейнер $(cname "$LOGIN") уже есть (passwd — сменить пароль, rm — удалить)"
  docker image inspect "$IMAGE" >/dev/null 2>&1 || die "образа $IMAGE нет (vnc-seat.sh build или --image)"

  if [ -z "$VNC_PORT" ]; then
    VNC_PORT=5901
    while port_busy "$VNC_PORT" || { [ "$no_ssh" = 0 ] && [ -z "$SSH_PORT" ] && port_busy $((22000 + VNC_PORT - 5900)); }; do
      VNC_PORT=$((VNC_PORT + 1)); [ "$VNC_PORT" -lt 6000 ] || die "нет свободного VNC-порта в 5901–5999"
    done
  fi
  check_port "$VNC_PORT"
  if [ "$no_ssh" = 1 ]; then SSH_PORT=""
  else
    [ -n "$SSH_PORT" ] || SSH_PORT=$((22000 + VNC_PORT - 5900))
    check_port "$SSH_PORT"
  fi

  if [ "$SUDO" = 1 ] && [[ $(docker info --format '{{.SecurityOptions}}') != *userns* ]]; then
    # Демон сами не меняем: userns-remap затрагивает все контейнеры машины
    log "ВНИМАНИЕ: у Docker нет userns-remap — root в контейнере (sudo) ближе к root хоста; см. README"
  fi
  read_password "$pass_arg"

  # Сеть и фаервол — до старта контейнера: у места не должно быть ни секунды без фильтра
  ensure_network
  ensure_socat
  RELAY_IP=$(bridge_ip)
  fw_apply
  if [ "$EGRESS" = filtered ] && [ ! -e "$UNIT_PATH" ]; then
    if have_systemd; then fw_install
    else log "ВНИМАНИЕ: нет systemd — после перезапуска docker вызывайте 'vnc-seat.sh firewall apply' сами"; fi
  fi

  new_envfile
  local px="http://gateway-ai:$PROXY_PORT" np="gateway-ai,localhost,127.0.0.1,::1"
  {
    echo "SEAT_NAME=$LOGIN"
    echo "SEAT_USER=$LOGIN"
    echo "SEAT_PASSWORD=$PASSWORD"
    echo "SEAT_SUDO=$SUDO"
    echo "VNC_AUTH=$VNC_AUTH"
    echo "VNC_GEOMETRY=$RES"
    # Весь веб — через Squid на gateway: DNS из мест закрыт, имена резолвит Squid
    printf '%s\n' "HTTP_PROXY=$px" "HTTPS_PROXY=$px" "http_proxy=$px" "https_proxy=$px" "NO_PROXY=$np" "no_proxy=$np"
    if [ -n "$LLM_API_KEY" ]; then
      echo "LLM_GATEWAY_URL=http://gateway-ai:$LLM_PORT"
      echo "LLM_API_KEY=$LLM_API_KEY"
      echo "LLM_MODEL_DEFAULT=$LLM_MODEL_DEFAULT"
      echo "LLM_MODEL_FAST=$LLM_MODEL_FAST"
      for v in CLAUDE_MODEL_OPUS CLAUDE_MODEL_SONNET CLAUDE_MODEL_HAIKU; do
        [ -z "${!v}" ] || echo "$v=${!v}"
      done
    fi
  } >> "$ENVF"
  run_seat "$ENVF"
  rm -rf "$TMPD"
  log "контейнер $(cname "$LOGIN") создан, жду healthy…"
  wait_healthy "$(cname "$LOGIN")"
  print_info "$LOGIN"
}

cmd_passwd() {
  [ $# -ge 1 ] || { usage; exit 2; }
  LOGIN=$1; check_login "$LOGIN"; need_docker; need_seat "$LOGIN"
  read_password "${2:-}"
  local c old
  c=$(cname "$LOGIN") old="$(cname "$LOGIN")-old"
  BIND=$(lbl "$LOGIN" bind) VNC_PORT=$(lbl "$LOGIN" vnc-port) SSH_PORT=$(lbl "$LOGIN" ssh-port)
  VNC_AUTH=$(lbl "$LOGIN" vnc-auth) SUDO=$(lbl "$LOGIN" sudo) MEM=$(lbl "$LOGIN" mem) CPUS=$(lbl "$LOGIN" cpus) RES=$(lbl "$LOGIN" resolution)
  LLM_PORT=$(lbl "$LOGIN" llm-port) PROXY_PORT=$(lbl "$LOGIN" proxy-port) RELAY_IP=""
  # Места прежней версии (метка gateway-ip=<IP gateway>) переходят на ретранслятор: gateway-ai = мост
  if [ -n "$(lbl "$LOGIN" net)$(lbl "$LOGIN" gateway-ip)" ]; then
    RELAY_IP=$(net_gateway) || die "нет сети $NET_NAME (адрес моста для gateway-ai)"
  fi
  IMAGE=$(docker inspect -f '{{.Config.Image}}' "$c")
  new_envfile
  # Остальное (шлюз, ключ, модели) переносим из старого контейнера как есть; пароль — новый
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$c" \
    | grep -E '^(SEAT_NAME|SEAT_USER|SEAT_SUDO|VNC_AUTH|VNC_GEOMETRY|LLM_[A-Z_]+|CLAUDE_MODEL_[A-Z]+|HTTPS?_PROXY|NO_PROXY|https?_proxy|no_proxy)=' >> "$ENVF" || true
  echo "SEAT_PASSWORD=$PASSWORD" >> "$ENVF"
  docker stop "$c" >/dev/null
  docker rename "$c" "$old"
  if ! run_seat "$ENVF"; then
    docker rm -f "$c" >/dev/null 2>&1 || true
    docker rename "$old" "$c"; docker start "$c" >/dev/null
    die "не удалось пересоздать $c — вернул старый контейнер"
  fi
  rm -rf "$TMPD"
  docker rm "$old" >/dev/null
  log "пароль сменён, $c пересоздан (тома сохранены), жду healthy…"
  wait_healthy "$c"
  print_info "$LOGIN"
}

cmd_list() {
  need_docker
  docker ps -a --filter "label=$LABEL.login" \
    --format 'table {{.Label "vnc-seat.login"}}\t{{.Status}}\t{{.Label "vnc-seat.bind"}}\t{{.Label "vnc-seat.vnc-port"}}\t{{.Label "vnc-seat.ssh-port"}}\t{{.Label "vnc-seat.vnc-auth"}}\t{{.Label "vnc-seat.sudo"}}\t{{.Image}}'
}

cmd_start() {
  [ $# -eq 1 ] || { usage; exit 2; }
  check_login "$1"; need_docker; need_seat "$1"
  docker start "$(cname "$1")" >/dev/null
  wait_healthy "$(cname "$1")"
  print_info "$1"
}

cmd_stop() {
  [ $# -eq 1 ] || { usage; exit 2; }
  check_login "$1"; need_docker; need_seat "$1"
  docker stop "$(cname "$1")" >/dev/null
  echo "остановлен $(cname "$1")"
}

cmd_rm() {
  [ $# -ge 1 ] || { usage; exit 2; }
  local l=$1 purge=0 yes=0 a; shift
  for a in "$@"; do
    case "$a" in --purge) purge=1 ;; --yes) yes=1 ;; *) die "rm: неизвестная опция $a" ;; esac
  done
  check_login "$l"; need_docker
  ! exists "$l" || need_seat "$l"
  # Подтверждение до любых удалений: отказ не должен оставлять место наполовину удалённым
  if [ "$purge" = 1 ] && [ "$yes" = 0 ]; then
    [ -t 0 ] || die "--purge без терминала: добавьте --yes"
    read -rp "Удалить тома $(cname "$l")-home и $(cname "$l")-state безвозвратно? Введите логин для подтверждения: " a
    [ "$a" = "$l" ] || die "отменено"
  fi
  if exists "$l"; then docker rm -f "$(cname "$l")" >/dev/null; echo "удалён контейнер $(cname "$l")"; fi
  [ "$purge" = 1 ] || { echo "тома $(cname "$l")-home и $(cname "$l")-state сохранены (--purge удалит)"; return 0; }
  docker volume rm "$(cname "$l")-home" "$(cname "$l")-state" >/dev/null
  echo "удалены тома $(cname "$l")-home и $(cname "$l")-state"
}

main() {
  [ $# -ge 1 ] || { usage; exit 2; }
  local cmd=$1; shift
  case "$cmd" in
    init) cmd_init ;;
    firewall|fw) cmd_firewall "$@" ;;
    build) cmd_build "$@" ;;
    create) cmd_create "$@" ;;
    passwd) cmd_passwd "$@" ;;
    list|ls) cmd_list ;;
    start) cmd_start "$@" ;;
    stop) cmd_stop "$@" ;;
    rm) cmd_rm "$@" ;;
    -h|--help|help) usage ;;
    *) usage; exit 2 ;;
  esac
}

main "$@"
