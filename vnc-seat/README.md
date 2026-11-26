# vnc-seat

Рабочие места coding-sandbox (XFCE по VNC + SSH, агенты и VS Code) на одной Debian 12/13 с Docker.
Одно место = контейнер `vnc-<login>` + тома `vnc-<login>-home` (`/home/<login>`) и
`vnc-<login>-state` (ключи хоста SSH и TLS-сертификат VNC — не меняются при пересоздании).

## 1. Перенести и собрать

```bash
sudo apt install git docker.io iproute2 iptables socat   # или Docker CE; socat create поставит и сам
git clone https://github.com/artembekhtin/sandbox && cd sandbox/vnc-seat
sudo ./vnc-seat.sh build                                # ~15 мин, нужен интернет
docker image ls coding-sandbox/workstation              # проверка: тег latest есть
```

Без интернета на хосте — собрать у себя и перекинуть образ:
`docker save coding-sandbox/workstation:latest | gzip | ssh debian-host 'gunzip | docker load'`.

## 2. Настроить и создать место

Все команды, кроме `list`, — от root (`sudo`): файл настроек 0600 root, фаервол — iptables.

```bash
sudo ./vnc-seat.sh init                 # шаблон /etc/vnc-seat.conf с комментариями (существующий не трогает)
sudo nano /etc/vnc-seat.conf            # GATEWAY, LITELLM_ADMIN_KEY, модели LiteLLM, при нужде ALLOW_OUT
sudo ./vnc-seat.sh create alice         # пароль спросит дважды; ключ LiteLLM vnc-alice выпустится сам
sudo ./vnc-seat.sh create bob --vnc-auth vncauth --no-sudo --vnc-port 5912 --bind 10.0.0.5
sudo LLM_API_KEY=sk-... ./vnc-seat.sh create carol --model gpt-x   # ключ, выданный вручную
sudo ./vnc-seat.sh create dave --no-gateway-key                    # без шлюза: только *-personal
```

Ключи `/etc/vnc-seat.conf`: `GATEWAY` (GATEWAY-AI: имя, которое резолвится на хосте, например
`ai-gateway-prod`, или IPv4; старый ключ `GATEWAY_IP` читается как синоним), `LLM_PORT=4000` (LiteLLM),
`PROXY_PORT=3128` (Squid на том же хосте), `LITELLM_ADMIN_KEY`, `LITELLM_ADMIN_URL`, `LITELLM_CA_FILE`,
`KEY_MAX_BUDGET=20`, `KEY_BUDGET_DURATION=30d` (см. «Ключи gateway»),
`LLM_MODEL_DEFAULT`, `LLM_MODEL_FAST`, `CLAUDE_MODEL_OPUS/SONNET/HAIKU`, `NET_CIDR=172.31.0.0/24`,
`ALLOW_OUT` (через пробел `cidr:порты/proto`, например `"10.0.5.17/32:22,443/tcp"`),
`EGRESS=filtered|open`. Другой путь — env `VNC_SEAT_CONF`. Файл source-ится, только если владелец
root и он не доступен на запись группе/всем; значения проверяются (имя/IP, порты, CIDR, формат ключа).
Флаги `create` перекрывают файл: `--gateway ИМЯ|IP --llm-port N --proxy-port N --api-key KEY --model M
--fast-model M --claude-model M` (ключ можно и в env `LLM_API_KEY`). Gateway общий для всех мест
(один ретранслятор на хост): `--gateway`, отличный от `GATEWAY` в conf, — ошибка; без conf значение
`--gateway` запоминается в `/etc/vnc-seat-relay.env`.

Скрипт ждёт healthy и печатает `VNC: <ip>:<порт> логин <login>`, команду SSH, SHA-256 сертификата
VNC и отпечатки ключей хоста — сверьте их при первом подключении. Проверка: `./vnc-seat.sh list`.
Пароль можно передать аргументом или через `SEAT_PASSWORD=...`, но интерактивный ввод безопаснее.
В контейнер он идёт через временный env-файл 0600, не через `-e` (видно в `ps`). Он виден в
`docker inspect` — то есть всем, у кого есть доступ к Docker (они и так root на хосте).

С `--no-gateway-key` `claude`/`codex`/`opencode`/`pi` не настроены на шлюз (пометка в README на рабочем
столе); прокси и `*-personal` работают.

## Ключи gateway

У каждого места свой виртуальный ключ LiteLLM с алиасом `vnc-<login>` и своим бюджетом. Общий
`LLM_API_KEY` в conf (прежняя версия) игнорируется с предупреждением.

**Один раз, администратор gateway** заводит в LiteLLM пользователя `vnc-seat-host` с ролью
`internal_user` и `max_budget` = общий лимит песочницы, и выдаёт ключ этого пользователя. Мастер-ключ
на машину песочницы не кладётся: всё ниже — на стороне gateway.

- UI LiteLLM (`/ui`): Internal Users → добавить пользователя `vnc-seat-host`, роль Internal User,
  Max Budget = лимит; затем Virtual Keys → Create New Key, владелец — этот пользователь, алиас
  `vnc-seat-host-admin`. (Пункты меню UI на стенде не проверялись, проверен API ниже.)
- curl с мастер-ключом:

```bash
curl -sS http://ai-gateway-prod:4000/user/new -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
  -d '{"user_id":"vnc-seat-host","user_role":"internal_user","max_budget":500}'
curl -sS http://ai-gateway-prod:4000/key/generate -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
  -d '{"user_id":"vnc-seat-host","key_alias":"vnc-seat-host-admin"}'     # поле "key" ответа — в conf
```

`/user/new` и сам возвращает ключ без алиаса — его можно удалить. Чтобы общий лимит сбрасывался
помесячно, пользователю задают и `budget_duration` (на стенде не проверялось).

В `/etc/vnc-seat.conf` (0600 root): `LITELLM_ADMIN_KEY=<ключ vnc-seat-host>`; `LITELLM_ADMIN_URL` —
admin API, куда скрипт ходит с хоста напрямую (не через ретранслятор), по умолчанию
`http://GATEWAY:LLM_PORT`; `KEY_MAX_BUDGET`/`KEY_BUDGET_DURATION` — бюджет каждого ключа места.
HTTPS: `LITELLM_ADMIN_URL=https://...` (при `LLM_PORT=443` это значение по умолчанию), сертификат
проверяется; внутренний CA — `LITELLM_CA_FILE=/путь/ca.pem`.

- `create` без ключа выпускает `vnc-<login>` (`max_budget`, `budget_duration`, `metadata`:
  `source=vnc-seat`, `login`, `host`) и кладёт его в env места. Ключ не печатается и не попадает в
  argv: ключ `vnc-seat-host` — в конфиге curl (`-K`) во временном каталоге 0700, тело — stdin
  (на стенде проверено опросом `ps` во время запросов). Если ключ с таким алиасом уже есть (место
  удалили без отзыва), `create` останавливается с подсказкой: удалите старый в UI (Virtual Keys,
  фильтр по Key Alias) или `rm <login>`, если ключ выпущен скриптом. Молча не перевыпускает.
- `rm <login>` (и `--purge`) отзывает `vnc-<login>`; ошибка отзыва — предупреждение, место всё равно
  удаляется. `passwd` ключ сохраняет (переносит из env старого контейнера).
- Автовыпуск выключен (`LITELLM_ADMIN_KEY` пуст): `create` требует `--api-key` или
  `sudo LLM_API_KEY=sk-... ./vnc-seat.sh create <login>`; без шлюза — `--no-gateway-key`.

**Что может ключ `vnc-seat-host`** (проверено на LiteLLM v1.108.16 OSS): выпускать ключи себе с
`max_budget`/`budget_duration`; удалять и видеть свои ключи. Ключ с `max_budget` больше бюджета
пользователя выпускается, но потолок общий: при расходе пользователя ≥ `max_budget` любой его ключ
получает `422 ExceededBudget: User=vnc-seat-host over budget`. **Не может** (403/401): удалить,
изменить или прочитать чужой ключ; выпустить ключ на другой `user_id`; `/user/update` (ни роль, ни
свой бюджет), `/user/new`, `/team/new`, `/model/new`; `/credentials`; чужие `/spend/logs`.
`/model/info` ему доступен: ключей провайдеров там нет, но видны имена моделей и `api_base`.
Риск: кто получил root на хосте песочницы, тратит в пределах общего лимита и может отозвать
ключи всех мест — поэтому `max_budget` пользователя и есть потолок ущерба.

**Учёт.** В LiteLLM все ключи мест принадлежат `vnc-seat-host`; разработчик виден по алиасу
`vnc-<login>` и `metadata.login`. Расход: UI → Virtual Keys (Spend по каждому ключу, фильтр по
алиасу `vnc-`) и Usage; API — `/user/info?user_id=vnc-seat-host` (общий), `/key/info`, `/spend/logs`.

## 3. Сеть, прокси, фаервол

- Места — в docker-сети `vnc_net` (`NET_CIDR`, мост `br-vnc-seat`, `enable_icc=false`: места не
  видят друг друга). В `/etc/hosts` места — `gateway-ai` → адрес моста (первый адрес `NET_CIDR`,
  по умолчанию `172.31.0.1`), он не зависит от IP gateway.
- **Ретранслятор** `vnc-seat-relay@<порт>.service` (socat, экземпляры на `LLM_PORT` и `PROXY_PORT`):
  слушает адрес моста и пересылает на `GATEWAY:<тот же порт>`. Имя резолвится заново на каждое
  соединение (socat с `fork` резолвит в дочернем процессе — проверено на стенде), поэтому смена IP
  gateway подхватывается без действий на хосте: в пределах TTL кэша резолвера хоста (если стоит
  systemd-resolved/nscd), на стенде без кэша — сразу. Открытые соединения остаются на старом IP.
  `freebind`: юнит стартует и до появления моста, от порядка старта docker не зависит. Таймаута
  простоя нет (стримы LLM и CONNECT-туннели не рвутся), `keepalive` убирает мёртвые соединения.
  Куда слать — `/etc/vnc-seat-relay.env` (`GATEWAY`, `LISTEN`); файлы юнитов пишет скрипт.
  Юниты ставят `create` и `firewall install`; `firewall apply` после смены `GATEWAY`/портов/`NET_CIDR`
  перегенерирует их и перезапускает (только при изменении — рестарт рвёт текущие соединения).
- В контейнере `HTTP(S)_PROXY`/`http(s)_proxy=http://gateway-ai:PROXY_PORT`,
  `NO_PROXY=gateway-ai,localhost,127.0.0.1,::1`, `LLM_GATEWAY_URL=http://gateway-ai:LLM_PORT`.
  Весь веб (apt, npm, pip, git по https, подписки) идёт через Squid; для apt прокси дублируется в
  `/etc/apt/apt.conf.d/90cs-proxy` (apt не берёт env без `sudo -E`).
- `EGRESS=filtered` (по умолчанию): цепочка `VNC-SEAT-EGRESS`, на неё прыжки из `DOCKER-USER`
  (наружу) и `INPUT` (к самому хосту) для `-i br-vnc-seat`. Разрешено: ответы (ESTABLISHED,RELATED),
  ретранслятор — адрес моста `:LLM_PORT` и `:PROXY_PORT` по tcp (ACCEPT, чтобы не зависеть от
  политики INPUT хоста), `ALLOW_OUT`. Прямого пути к gateway из мест нет: к нему ходит хост.
  Остальные порты хоста и всё прочее наружу — DROP с записью в
  журнал ядра (`VNC-SEAT-DROP`, не больше 10 в минуту). Цепочка пересобирается одной транзакцией
  `iptables-restore --noflush`, повторный `apply` дублей не даёт.
- **DNS из мест закрыт** — он не нужен: `gateway-ai` — из `/etc/hosts`, имя gateway резолвит
  ретранслятор на хосте, веб-имена — Squid.
  Утилиты, которые ходят в сеть мимо прокси по имени, работать не будут — так и задумано.
  Закрыт он двумя способами: порт 53 не разрешён в цепочке, а места создаются с `--dns 192.0.2.1`
  (немой адрес): при loopback-резолвере хоста (systemd-resolved, dnsmasq) встроенный DNS Docker
  иначе резолвит из пространства хоста, мимо фаервола. В режиме `open` DNS тоже закрыт.
- Входящие на опубликованные порты мест не фильтруются (доступ извне нужен) — ограничивайте их
  `--bind` или своим фаерволом.
- Переживает перезапуск docker и перезагрузку: `create` ставит `vnc-seat-firewall.service`
  (After/PartOf `docker.service`, вызывает `vnc-seat.sh firewall apply`). Юнит ссылается на скрипт по
  абсолютному пути — после переноса каталога `sudo ./vnc-seat.sh firewall install` ещё раз.

```bash
sudo ./vnc-seat.sh firewall status     # цепочка, прыжки, юниты; GATEWAY и во что он резолвится сейчас
sudo ./vnc-seat.sh firewall apply      # после правки conf (ALLOW_OUT, GATEWAY, порты, EGRESS)
sudo ./vnc-seat.sh firewall install    # socat при нужде + apply + systemd-юниты
journalctl -k | grep VNC-SEAT-DROP     # что было отброшено
```

- `EGRESS=open`: цепочка удаляется, места выходят куда угодно, включая внутреннюю сеть; скрипт
  предупреждает. Прокси в env и ретранслятор остаются (`gateway-ai` — по-прежнему адрес моста).
- **Места прежней версии** (созданы, когда `gateway-ai` в `/etc/hosts` места был IP gateway): после
  обновления скрипта прямой путь к gateway закрыт, такое место надо пересоздать —
  `sudo ./vnc-seat.sh passwd <login>` (home и ключи сохраняются, `gateway-ai` станет адресом моста;
  проверено на стенде). Старый `GATEWAY_IP=` в conf переписывать не обязательно.

## 4. Агенты: шлюз и личные подписки

| Команда | Куда ходит | Вход |
|---|---|---|
| `claude` | LiteLLM (`ANTHROPIC_BASE_URL=http://gateway-ai:4000`, ключ места) | не нужен |
| `codex` | LiteLLM (`~/.codex/config.toml`, провайдер `litellm`) | не нужен |
| `opencode`, `pi` | только LiteLLM | не нужен |
| `claude-personal` | Anthropic напрямую через Squid, `CLAUDE_CONFIG_DIR=~/.claude-personal` | подписка Pro/Max |
| `codex-personal` | OpenAI (ChatGPT) через Squid, `CODEX_HOME=~/.codex-personal` | подписка ChatGPT |

- `claude-personal`: первый запуск показывает выбор способа входа и ссылку на claude.ai. Ссылку
  открыть в браузере на своём ПК, войти, код вставить в терминал (`Paste code here if prompted`).
  Браузера в образе нет. Обёртка убирает `ANTHROPIC_BASE_URL/AUTH_TOKEN/API_KEY/DEFAULT_*`, токен
  лежит в `~/.claude-personal/.credentials.json`.
- `codex-personal login --device-auth`: печатает ссылку и одноразовый код. Перед этим в ChatGPT
  включить «device code login» (Settings → Security; для workspace — разрешает администратор).
  В `~/.codex-personal/config.toml` — `forced_login_method = "chatgpt"`.
- Почему так устроено: managed settings Claude Code (`/etc/claude-code/managed-settings.json`) и
  системный слой Codex (`/etc/codex/`) действуют при любом `CLAUDE_CONFIG_DIR`/`CODEX_HOME`. Поэтому
  адрес шлюза там больше не задаётся (он в `/etc/profile.d/llm-gateway.sh` и `~/.codex/config.toml`),
  а в системных файлах осталось только общее: отключение телеметрии и автообновлений.

## 5. Squid на GATEWAY-AI (не в этом скрипте)

Прокси с фильтром доменов живёт на GATEWAY-AI и настраивается его администратором; скрипт только
пересылает к `GATEWAY:PROXY_PORT` (на Squid запросы приходят с адреса хоста, а не мест). Тестовый конфиг — `tests/squid.conf`.

Что разрешить на Squid для мест (проверено на тестовом стенде по `access.log`, `tests/squid.conf`):

| Назначение | Домены | Источник |
|---|---|---|
| Пакеты и код | `deb.debian.org`, `registry.npmjs.org`, `pypi.org`, `files.pythonhosted.org`, `github.com` (+ ваш GitLab — лучше через `ALLOW_OUT` напрямую) | лог Squid на стенде |
| Подписка Claude (`claude-personal`) | `api.anthropic.com` (запросы модели), `platform.claude.com` (обмен и обновление OAuth-токена), `claude.ai`, `claude.com` (аутентификация аккаунта); `sso.claude.com` — только если у организации SSO | [network-config](https://code.claude.com/docs/en/network-config#network-access-requirements); на стенде `claude-personal` обратился к `api.anthropic.com` и `platform.claude.com` |
| Подписка ChatGPT (`codex-personal`) | `auth.openai.com` (вход по коду устройства, проверено на стенде), `chatgpt.com` (запросы модели при входе ChatGPT, `chatgpt.com/backend-api/codex` — по исходникам codex-rs, официального списка нет) | [learn.chatgpt.com/docs/auth](https://learn.chatgpt.com/docs/auth) |
| Закрыть | `api.openai.com` (API по ключу мимо LiteLLM), `openrouter.ai`; при желании `ab.chatgpt.com` (метрики Codex, у нас выключены) | — |

`console.anthropic.com` в текущем списке Anthropic нет (консоль переехала на `platform.claude.com`),
`downloads.claude.ai` нужен только apt-репозиторию Claude Code. Ссылку входа (`claude.com/cai/oauth/...`,
`auth.openai.com/codex/device`) пользователь открывает в браузере своего ПК, место туда не ходит.

Проверочный стенд (systemd + вложенный Docker + отдельный «gateway» со Squid): `tests/stand.sh`.

## 6. Обслуживание

```bash
sudo ./vnc-seat.sh stop alice; sudo ./vnc-seat.sh start alice
sudo ./vnc-seat.sh passwd alice       # пересоздаёт контейнер с новым паролем, home и ключи сохраняются
sudo ./vnc-seat.sh rm alice           # тома остаются; ключ vnc-alice отзывается
sudo ./vnc-seat.sh rm alice --purge   # и тома (спросит подтверждение)
```

### Обновление скрипта и образа

```bash
cd ~/sandbox && git pull
cd vnc-seat && sudo ./vnc-seat.sh build          # новый образ
sudo ./vnc-seat.sh firewall install              # юниты фаервола и ретранслятора под новую версию
sudo ./vnc-seat.sh passwd alice                  # пересоздать место на новом образе (home сохраняется)
sudo ./vnc-seat.sh firewall status               # GATEWAY, во что резолвится, юниты active
```

Проверка: в месте `curl -s -o /dev/null -w '%{http_code}\n' $LLM_GATEWAY_URL/v1/models` — `401` (шлюз
ответил, ключ не передавали), а не таймаут.

## Безопасность

- **По умолчанию `--bind 0.0.0.0`: место доступно всем, кто видит хост.** Ограничьте порты
  фаерволом (Docker обходит INPUT — правила в цепочке `DOCKER-USER`) или задайте `--bind` адресом
  доверенной сети.
- **`--vnc-auth plain` (по умолчанию):** VeNCrypt `X509Plain,TLSPlain`, трафик шифруется TLS, вход
  логином и паролем. Сертификат самоподписанный, сверьте отпечаток. `TLSPlain` — анонимный TLS
  без проверки сервера (от MITM не защищает), поэтому клиенту лучше выбирать `X509Plain`.
- **`--vnc-auth vncauth`: шифрования нет**, пароль — первые 8 символов пароля места. Только в
  доверенной сети или через SSH-туннель (`ssh -L 5901:127.0.0.1:5901 ...`, тогда VNC публиковать на
  `--bind 127.0.0.1`).
- **Клиенты с VeNCrypt Plain:** TigerVNC Viewer — да (проверено: TLSPlain и X509Plain с `-X509CA <cert>`; логин/пароль из `VNC_USERNAME`
  / `VNC_PASSWORD` или диалога). Remmina — да (VNC-плагин на libvncclient, поле «Username»; руками
  не проверялось). RealVNC Viewer VeNCrypt не поддерживает — с ним только `--vnc-auth vncauth`.
- **sudo по умолчанию.** `sudo` — setuid-программа, а под `no-new-privileges` setuid не повышает
  права. Поэтому место с sudo запускается без `no-new-privileges` и с набором capabilities Docker
  по умолчанию (не privileged, без `SYS_ADMIN`/`NET_ADMIN`): пользователь — root внутри своего
  контейнера (apt и т.п.), но не на хосте. `--no-sudo` — жёсткий режим как у мест Ansible:
  `cap_drop ALL` + 6 caps + `no-new-privileges`.
- **userns-remap.** Без него root в контейнере — тот же uid 0, что root хоста (отделён только
  capabilities/seccomp), скрипт предупреждает при create. Включить: в `/etc/docker/daemon.json`
  `{"userns-remap": "default"}` и `systemctl restart docker` — это затрагивает все контейнеры
  машины (старые тома и образы «пропадут» из вида), поэтому скрипт демон не меняет.
