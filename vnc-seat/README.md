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

Сгенерируйте настройки, затем проверьте параметры Nginx и Xray. Если файл уже был создан старой
версией скрипта, `init` сохранит его. Для новых мест обновите в нём эти значения:

```bash
GATEWAY=ai-gateway-prod.dom.com
LLM_PORT=443
GATEWAY_TLS_IP=192.168.28.20
XRAY_PROXY_IP=192.168.28.20
PROXY_PORT=3128
LLM_MODEL_DEFAULT=deepseek-v4.1-flash
LLM_MODEL_FAST=deepseek-v4.1-flash
CLAUDE_MODEL_SONNET=claude-sonnet-5-5
CLAUDE_MODEL_HAIKU=claude-haiku-5-5
```

`GATEWAY` — имя из сертификата Nginx. На хосте оно должно резолвиться для admin API. В контейнерах
скрипт добавляет это имя в `/etc/hosts` с адресом `GATEWAY_TLS_IP`. `XRAY_PROXY_IP` и `PROXY_PORT`
задают HTTP-прокси для веба и личных подписок.

```bash
sudo ./vnc-seat.sh init
sudo nano /etc/vnc-seat.conf
sudo ./vnc-seat.sh create alice         # автовыпуск, если доступны admin API и служебный ключ
sudo ./vnc-seat.sh create bob --vnc-auth vncauth --no-sudo --vnc-port 5912 --bind 10.0.0.5
sudo ./vnc-seat.sh create dave --no-gateway-key
```

Пока admin API закрыт, используйте заранее выпущенный ключ. Из root-оболочки:

```bash
read -rs -p 'Ключ LiteLLM: ' LLM_API_KEY
printf '\n'
LLM_API_KEY="$LLM_API_KEY" ./vnc-seat.sh create alice
unset LLM_API_KEY
```

Дополнительные настройки — `NET_CIDR=172.31.0.0/24`, `EGRESS=filtered|open` и `ALLOW_OUT`
(список `cidr:порты/proto` через пробел, например `10.0.5.17/32:22,443/tcp`). Другой путь к файлу
задаётся через `VNC_SEAT_CONF`. Файл читается как Bash, владелец должен быть root, запись группе
и всем запрещена. `create` принимает переопределения `--gateway`, `--llm-port`, `--proxy-port`,
`--api-key`, `--model`, `--fast-model` и `--claude-model`.

Скрипт ждёт healthy и печатает `VNC: <ip>:<порт> логин <login>`, команду SSH, SHA-256 сертификата
VNC и отпечатки ключей хоста — сверьте их при первом подключении. Проверка: `./vnc-seat.sh list`.
Пароль можно передать аргументом или через `SEAT_PASSWORD=...`, но интерактивный ввод безопаснее.
В контейнер он идёт через временный env-файл 0600, не через `-e` (видно в `ps`). Он виден в
`docker inspect` — то есть всем, у кого есть доступ к Docker (они и так root на хосте).

С `--no-gateway-key` `claude`/`codex`/`opencode`/`pi` и Continue не настроены на шлюз (пометка в README на рабочем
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
curl -sS http://127.0.0.1:4000/user/new -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
  -d '{"user_id":"vnc-seat-host","user_role":"internal_user","max_budget":500}'
curl -sS http://127.0.0.1:4000/key/generate -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
  -d '{"user_id":"vnc-seat-host","key_alias":"vnc-seat-host-admin"}'     # поле "key" ответа — в conf
```

`/user/new` и сам возвращает ключ без алиаса — его можно удалить. Чтобы общий лимит сбрасывался
помесячно, пользователю задают и `budget_duration` (на стенде не проверялось).

В `/etc/vnc-seat.conf` (0600 root) укажите `LITELLM_ADMIN_KEY` служебного пользователя, когда
с хоста песочницы станут доступны `/key/generate` и `/key/delete`. `LITELLM_ADMIN_URL` по умолчанию
равен `https://GATEWAY` при `LLM_PORT=443`. Скрипт проверяет сертификат, внутренний CA можно передать
через `LITELLM_CA_FILE`. `KEY_MAX_BUDGET` и `KEY_BUDGET_DURATION` задают бюджет каждого ключа места.

- `create` без ключа выпускает `vnc-<login>` (`max_budget`, `budget_duration`, `metadata`:
  `source=vnc-seat`, `login`, `host`) и кладёт его в env места. Запрос не задаёт отдельный список
  моделей, поэтому действуют каталог LiteLLM и разрешения владельца ключа. Ключ не печатается и не попадает в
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

- Места подключены к `vnc_net` (мост `br-vnc-seat`, `enable_icc=false`). Для нового места
  `LLM_GATEWAY_URL=https://ai-gateway-prod.dom.com`. Контейнер подключается к IP Nginx с указанным
  именем в TLS. `NO_PROXY` включает это имя и loopback.
- `HTTP_PROXY` и `HTTPS_PROXY` указывают на `http://192.168.28.20:3128`. Xray обслуживает веб,
  пакеты и личные подписки. Настройка прокси для apt также записывается в
  `/etc/apt/apt.conf.d/90cs-proxy`.
- При `EGRESS=filtered` цепочка `VNC-SEAT-EGRESS` разрешает TCP к настроенным адресам и портам
  Nginx и Xray, а также направления из `ALLOW_OUT`. DNS из контейнера закрыт, имя Nginx задано
  в `/etc/hosts`, остальные имена для HTTP-трафика разрешает прокси.
- Ранее созданные места с HTTP сохраняют `gateway-ai` и ретранслятор на хосте. Порты и прямые
  адреса рабочих мест хранятся в метках Docker. Сервис фаервола использует их при восстановлении
  правил после перезапуска Docker.
- Входящие опубликованные порты мест ограничиваются через `--bind` или правила хостового фаервола.
  `EGRESS=open` снимает ограничения скрипта на исходящие соединения.

```bash
sudo ./vnc-seat.sh firewall status
sudo ./vnc-seat.sh firewall apply
sudo ./vnc-seat.sh firewall install
```

## 4. Агенты: шлюз и личные подписки

| Команда | Куда ходит | Вход |
|---|---|---|
| `claude` | LiteLLM через Nginx, ключ места | не нужен |
| `codex` | LiteLLM `/v1/responses`, по умолчанию `deepseek-v4.1-flash` через OpenRouter | не нужен |
| Continue, `opencode`, `pi` | LiteLLM, каталог моделей с ключом места | не нужен |
| `claude-personal` | Через Xray, `CLAUDE_CONFIG_DIR=~/.claude-personal` | подписка Pro/Max |
| `codex-personal` | Через Xray, `CODEX_HOME=~/.codex-personal` | подписка ChatGPT |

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

## 5. Проверочный стенд

`tests/stand.sh` воспроизводит старый HTTP-вариант с тестовым Squid. Для него задайте
`GATEWAY=ai-gateway-prod` и `LLM_PORT=4000` в отдельном файле настроек. Схема продуктивного
HTTPS-входа и Xray описана в [NETWORK_SCHEME_NOTES.md](../NETWORK_SCHEME_NOTES.md).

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
sudo ./vnc-seat.sh firewall status               # адреса Nginx и Xray, правила и юниты
```

Проверка: в месте `curl -s -o /dev/null -w '%{http_code}\n' $LLM_GATEWAY_URL/v1/models` — `401` (шлюз
ответил, ключ не передавали), а не таймаут.

Для проверки нового тестового места пересоберите образ, удалите старый тестовый контейнер без
`--purge` и создайте его с текущими настройками. Внутри запустите `codex` без `-m` и отправьте
короткий запрос. В журналах LiteLLM ожидается вызов `/v1/responses` с ключом места и моделью
`deepseek-v4.1-flash`. В VS Code откройте Continue и проверьте, что его список совпадает с моделями
из памятки на рабочем столе.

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
