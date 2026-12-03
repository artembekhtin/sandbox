# Контракт между образом и Ansible

Этот файл описывает контракт образа для Ansible. Рабочие места, создаваемые скриптом `vnc-seat.sh`,
используют настройки из [vnc-seat/README.md](../vnc-seat/README.md).

## Хост
- Debian 13 (trixie), Docker CE из download.docker.com, плагин compose.
- Каталог проекта на хосте: `/opt/coding-sandbox`. Файлы рабочих мест: `/opt/coding-sandbox/seats/<seat>/seat.env` (0600 root). compose.yaml нет: контейнер создаёт Ansible модулем `community.docker.docker_container` (env_file читается на управляемом узле, поэтому тот же код работает в local-test).
- Docker daemon: `userns-remap: default`, `no-new-privileges: true`, `icc: false`, `live-restore: true`, `log-driver: local`.
- Сеть рабочих мест: bridge `sandbox_net`, подсеть `{{ sandbox_net_cidr }}` (по умолчанию 172.30.0.0/24), `com.docker.network.bridge.enable_icc=false`, имя интерфейса `br-sandbox`.

## Образ `coding-sandbox/workstation:<версия>`
- База `debian:trixie-slim`, amd64.
- Пользователь `dev`, uid/gid 1000, home `/home/dev` (том `seat-<seat>-home`). sudo нет (пакет в образе есть, но без `SEAT_SUDO=1` и под no-new-privileges недоступен).
- Процессы (supervisord от root внутри, всё остальное от dev): sshd на 2222, Xvnc (TigerVNC) на 5901 с XFCE, дисплей :1.
- Порты контейнера: 2222/tcp (SSH, только ключи), 5901/tcp (VNC, VncAuth-пароль).
- Переменные окружения (из seat.env):
  - `SEAT_NAME` — имя рабочего места.
  - `LLM_GATEWAY_URL` — базовый URL LiteLLM без `/v1`, например `http://gateway-ai:4000`.
  - `LLM_API_KEY` — виртуальный ключ LiteLLM этого места.
  - `LLM_MODEL_DEFAULT`, `LLM_MODEL_FAST` — имена моделей в LiteLLM для агентов (OpenAI-совместимые).
  - `CLAUDE_MODEL_OPUS`, `CLAUDE_MODEL_SONNET`, `CLAUDE_MODEL_HAIKU` — имена моделей в LiteLLM для Claude Code.
  - `VNC_PASSWORD` — пароль VNC (≤8 значащих символов — ограничение VncAuth).
  - `SSH_AUTHORIZED_KEYS` — публичные ключи (через `\n`), кладутся в `/home/dev/.ssh/authorized_keys` при каждом старте.
  - `HTTP_PROXY`/`HTTPS_PROXY`/`NO_PROXY` — если включён egress-прокси. При заданном прокси entrypoint пишет и `/etc/apt/apt.conf.d/90cs-proxy` (apt не берёт `*_PROXY` из env без `sudo -E`).
- Entrypoint при каждом старте перегенерирует конфиги агентов из env (ключ мог смениться): `/etc/profile.d/llm-gateway.sh`, `/etc/claude-code/managed-settings.json`, `~/.codex/config.toml`, `~/.config/opencode/opencode.json`, `~/.pi/agent/models.json` (+settings). Пользовательские правки других файлов в home не трогает.
- Адрес шлюза Claude Code (`ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_DEFAULT_*_MODEL`) — только в `/etc/profile.d/llm-gateway.sh`. В `managed-settings.json` — лишь отключение телеметрии и обновлений и `skipWebFetchPreflight`: managed settings действуют при любом `CLAUDE_CONFIG_DIR` и перекрыли бы `claude-personal`. Провайдер litellm Codex — только в `~/.codex/config.toml`; `/etc/codex/config.toml` и `requirements.toml` общие для `codex` и `codex-personal` (без провайдера и метода входа).
- Команды `claude-personal` / `codex-personal` (`/usr/local/bin`): вход личной подпиской мимо LiteLLM, конфиги в `~/.claude-personal` / `~/.codex-personal`. Ansible-режим их не использует; в сети Ansible без прокси до Anthropic/OpenAI они не дойдут.

- Обязательные env: `SEAT_NAME`, `LLM_GATEWAY_URL`, `LLM_API_KEY`, `LLM_MODEL_DEFAULT`, `VNC_PASSWORD` (6–8 символов), `SSH_AUTHORIZED_KEYS`. Без них entrypoint падает.
- Необязательные env для `vnc-seat/` (Ansible их не передаёт, поведение мест Ansible не меняется): `SEAT_USER`, `SEAT_PASSWORD`, `VNC_AUTH`, `VNC_GEOMETRY`, `SEAT_SUDO` — см. image/README.md. Если они заданы, ослабляются требования выше: LLM-переменные можно не задавать (обе или ни одной), а при наличии `SEAT_PASSWORD` необязательны `SSH_AUTHORIZED_KEYS` и `VNC_PASSWORD`.
- Кроме перечисленных выше файлов, entrypoint пишет `/etc/codex/config.toml`, `/etc/codex/requirements.toml`, `/etc/opencode/opencode.json`.
- `CLAUDE_MODEL_*` — давать имена моделей в LiteLLM, похожие на настоящие ID Claude (`claude-sonnet-...`): по имени Claude Code определяет окно контекста.

## Параметры контейнера (повторить в Ansible один в один)
- Имя контейнера `seat-<seat>`, hostname `<seat>`, сеть `sandbox_net`.
- `/etc/hosts` дополняется из `seat_extra_hosts` (по умолчанию `gateway-ai` → `llm_gateway_ip`): DNS у мест может не быть.
- Тома: `seat-<seat>-home` → `/home/dev`; `seat-<seat>-sshkeys` → `/etc/ssh/hostkeys` (ключи хоста SSH переживают пересоздание контейнера).
- `cap_drop: ALL`, `cap_add: [CHOWN, SETUID, SETGID, SYS_CHROOT, KILL, AUDIT_WRITE]` — минимальный набор, подобран выкидыванием по одной (см. image/README.md). DAC_OVERRIDE не нужен.
- `security_opt: no-new-privileges:true`, `init: true`, `shm_size: 512m` (Electron), `pids_limit: 1024`, `mem_limit` по месту (≥3g), `restart: unless-stopped`.
- Без privileged, без docker.sock, без host-сетей.

## Публикация портов на хосте
- Место с индексом i (1..`seat_index_max`, по умолчанию 99): SSH → `{{ sandbox_listen_ip }}:{{ 22000 + i }}`, VNC → `{{ sandbox_listen_ip }}:{{ 5900 + i }}`.
- Доступ к этим портам — только с адресов `bastion_ips` (DOCKER-USER).

## Egress (DOCKER-USER, iptables-nft)
- Из `sandbox_net`: ESTABLISHED,RELATED — accept; к `{{ llm_gateway_ip }}:{{ llm_gateway_port }}` — accept; к каждому элементу `egress_allow` (`{cidr, ports, proto}`) — accept; DNS к `sandbox_dns_servers` — accept; всё остальное — DROP (с log-префиксом `SANDBOX-EGRESS-DROP`).
- Прокси не в DOCKER-USER: пакет к адресу шлюза sandbox_net идёт в INPUT хоста, разрешение — в nftables (`table inet sandbox_host`). Прочий трафик из `br-sandbox` к самому хосту там же — drop.
- IPv6 в Docker выключен, IPv6-egress правилами не покрыт. Включать только вместе с ip6tables-аналогом SANDBOX-EGRESS.
- Адрес GitLab — отдельная переменная `gitlab_ip` (сейчас 192.168.20.17, переедет), автоматически входит в allowlist (22, 443).
- Опционально `egress_proxy_enabled`: Squid на хосте слушает `{{ sandbox_net_gateway }}:3128`, только CONNECT/GET к доменам `egress_proxy_domains`.

## LiteLLM
- `litellm_url` (admin API), мастер-ключ `litellm_master_key` — только в ansible-vault, в файлы на хосте песочницы не пишется. Запросы к API по умолчанию идут с хоста песочницы (`litellm_api_delegate_to`), ключ там только в памяти процесса (pipelining).
- На место — один виртуальный ключ: `key_alias = sandbox-<seat>`, `user_id = <seat.user>`, `models`, `max_budget`, `budget_duration`, `metadata.source = coding-sandbox`.
- Ключ хранится только в `/opt/coding-sandbox/seats/<seat>/seat.env` на хосте песочницы (0600) и в env контейнера.
