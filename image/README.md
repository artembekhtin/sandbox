# coding-sandbox/workstation

Образ рабочего места: XFCE в TigerVNC (`:1`, порт 5901) и sshd (2222, только ключи). Внутри стоят
Claude Code, Codex CLI, OpenCode v2, Pi и VS Code с Continue. При наличии ключа агенты
при старте настраиваются на корпоративный LiteLLM. Создание места описано в
[vnc-seat/README.md](../vnc-seat/README.md).

## Сборка и локальный запуск

```bash
docker build -t coding-sandbox/workstation:dev image/
cp image/.env.local.example image/.env.local      # заполнить; файл не коммитить
docker compose -f image/compose.local.yaml up -d
docker exec -i cs-test-seat1 bash -s < image/tests/smoke.sh
ssh -p 22001 dev@127.0.0.1                        # VNC-клиент: 127.0.0.1:5901
```

Если `downloads.claude.ai` недоступен из сети сборки: `--build-arg CLAUDE_CODE_SOURCE=npm`
(Claude Code ставится из npm `@anthropic-ai/claude-code`, версия в `CLAUDE_CODE_NPM_VERSION`).
Версии закреплены в `ARG` в Dockerfile. Node и uv качаются с проверкой sha256, у ключей apt
сверяются отпечатки.

## Переменные

Обязательные: `LLM_GATEWAY_URL` (без `/v1`), `LLM_API_KEY`, `LLM_MODEL_DEFAULT`, `VNC_PASSWORD` (6–8
символов), `SSH_AUTHORIZED_KEYS` (несколько ключей через `\n`). Необязательные: `SEAT_NAME`,
`LLM_MODEL_FAST` (по умолчанию равна DEFAULT), `CLAUDE_MODEL_OPUS/SONNET/HAIKU` (если не заданы,
Claude Code берёт свои имена), `HTTP_PROXY/HTTPS_PROXY/NO_PROXY`.

Новые необязательные (для `../vnc-seat/`; со старым набором env поведение прежнее):

| Переменная | Что делает |
|---|---|
| `SEAT_USER` (dev) | имя пользователя uid 1000: entrypoint делает `usermod -l`/`groupmod -n`, home `/home/<login>` (том монтировать туда; пустой root-овый том забирается себе) |
| `SEAT_PASSWORD` | пароль пользователя (`chpasswd` через stdin) и вход по паролю в SSH (`Match User` в `90-seat-password.conf`); тогда `SSH_AUTHORIZED_KEYS` не обязателен |
| `VNC_AUTH` | `vncauth` (пароль `VNC_PASSWORD` или первые 8 символов `SEAT_PASSWORD`) или `plain` (VeNCrypt `X509Plain,TLSPlain`, логин+пароль). По умолчанию `plain`, если есть `SEAT_PASSWORD` и нет `VNC_PASSWORD` |
| `VNC_GEOMETRY` (1920x1080) | разрешение Xvnc |
| `SEAT_SUDO` (0) | 1 — пользователь в группе sudo (нужен `SEAT_PASSWORD` и контейнер без `no-new-privileges`) |

`LLM_GATEWAY_URL`/`LLM_API_KEY`/`LLM_MODEL_DEFAULT` теперь можно не задавать вовсе: агенты стоят «как
из коробки», конфиги шлюза не пишутся, README на рабочем столе об этом предупреждает. Задать только
URL или только ключ — ошибка.

Значения проверяются по белому списку символов. Кавычки, `$`, пробелы и `\` отклоняются, поэтому
подстановка в shell, JSON и TOML безопасна без eval.

## Что делает entrypoint при каждом старте

| Файл | Права | Ключ внутри |
|---|---|---|
| `/etc/profile.d/llm-gateway.sh`: `ANTHROPIC_*`, `OPENAI_*`, `LITELLM_API_KEY`, `PI_*`, `DISABLE_*`, прокси | 0640 root:dev | да |
| `/etc/claude-code/managed-settings.json`: только отключение телеметрии и обновлений (адрес шлюза — в profile.d, чтобы работал `claude-personal`) | 0644 | нет |
| `/etc/codex/config.toml` (общее: без обновлений и аналитики), `~/.codex/config.toml` (провайдер litellm), `/etc/codex/requirements.toml` | 0644 / 0600 | нет (`env_key`) |
| `/etc/apt/apt.conf.d/90cs-proxy` (если задан `HTTP(S)_PROXY`) | 0644 | — |
| `/etc/opencode/opencode.json` (с `policies`), `~/.config/opencode/opencode.json` | 0644 / 0600 | нет (`env`) |
| `~/.continue/config.yaml` | 0600 | нет (ссылка на `LITELLM_API_KEY`) |
| `~/.pi/agent/models.json`, `settings.json` | 0600 | нет (`$LITELLM_API_KEY`) |
| `~/.ssh/authorized_keys` | 0600 dev | — |
| `/run/coding-sandbox/vncpasswd` (vncauth) или `vnc-plain.pwd` + `vnc-tls.*` (plain), `xvnc.args` | 0440 root:dev | — |
| `/etc/ssh/sshd_config.d/05-seat-user.conf` (AllowUsers), `90-seat-password.conf` (если `SEAT_PASSWORD`) | 0644 | — |

Шаблоны лежат в `rootfs/etc/coding-sandbox/templates/`, подстановка идёт через `envsubst` с явным
списком переменных. Ключ попадает только в profile.d. Его подключают `/etc/profile` (SSH login)
и `/etc/bash.bashrc` в самом начале, до проверки PS1. Поэтому ключ видят интерактивный SSH,
`ssh host cmd`, терминал XFCE и терминал VS Code. Сессия XFCE тоже загружает файл при старте, так
что GUI-приложения получают ключ из окружения. supervisord запускается без `LLM_API_KEY`,
`VNC_PASSWORD` и `SSH_AUTHORIZED_KEYS` в env. Ключа нет ни в `ps`, ни в логах, ни в файлах,
доступных всем на чтение (это проверяет `tests/smoke.sh`).

Continue устанавливается общей версией при сборке образа. Параметр `AUTODETECT` загружает модели
из LiteLLM при открытии конфигурации расширения. Ключ доступен процессу VS Code через окружение
сессии XFCE. Существующий пользовательский конфиг Continue сохраняется.

В домашний каталог (том) недостающие файлы из `/etc/skel` докладываются через `cp --update=none`.
Существующие файлы пользователя не трогаются, кроме перечисленных конфигов агентов.

## Почему так

- **TigerVNC, а не KasmVNC.** Клиент — бастион заказчика, он говорит на обычном RFB (как и на
  RDP/SSH). KasmVNC сделан под собственный веб-клиент, и бастиону это ничего не даёт.
  Аутентификация VncAuth: пароль не длиннее 8 символов, трафик не шифруется. Шифрование нужно
  обеспечивать на участке бастион → хост: порт 5901 открыт только для `bastion_ips`.
- **Браузера нет.** Браузер внутри места — это готовый обход egress-политики (прокси, DoH, ручные
  загрузки) и самый тяжёлый по RAM и CVE компонент. Документация и GitLab открываются в браузере на
  стороне пользователя. Из дока XFCE убрана кнопка «веб-браузер».
- **sudo по умолчанию недоступен.** Пакеты dev ставит в home: `npm i -g` попадает в `~/.npm-global`, `pipx` и
  `uv tool` — в `~/.local`. У root в контейнере нет `DAC_OVERRIDE`, поэтому даже через
  `docker exec` в файлы dev он не лезет, а apt внутри места не работает. Пакет `sudo` в образе
  есть, но без `SEAT_SUDO=1` пользователь не в группе sudo, а под `no-new-privileges` setuid-бинарь
  вообще не повышает права. Режим `SEAT_SUDO=1` имеет смысл только в контейнере без
  `no-new-privileges` и с набором capabilities Docker по умолчанию (так делает `vnc-seat.sh`).
- **VNC_AUTH=plain: PAM через pam_pwdfile, не pam_unix.** Xvnc работает от пользователя, и pam_unix
  проверяет пароль через setgid `unix_chkpwd`. Под `no-new-privileges` setgid не срабатывает:
  проверено pamtester, отказ даже на верный пароль. Поэтому сервис `/etc/pam.d/cs-vnc` использует
  `pam_pwdfile`, а entrypoint при старте копирует хэш из `/etc/shadow` в
  `/run/coding-sandbox/vnc-plain.pwd` (0440 root:<user>). TLS-сертификат (самоподписанный, EC P-256)
  создаётся один раз в `/etc/ssh/hostkeys/vnc-tls.*`. Это тот же том, что у ключей хоста SSH: у них
  общий жизненный цикл (переживают пересоздание, отпечаток должен быть стабилен), и нового тома в
  контракте Ansible не нужно. Xvnc читает копию из `/run/coding-sandbox`, потому что
  `/etc/ssh/hostkeys` закрыт правами 0700 root.
- **Capabilities.** `cap_drop: ALL`, затем добавлены `CHOWN SETUID SETGID SYS_CHROOT KILL AUDIT_WRITE`.
  Набор подобран перебором, и без любой из них место ломается:
  без CHOWN, SETUID и SETGID падает entrypoint (chown, setpriv);
  без SYS_CHROOT не работает SSH-вход (privsep chroot);
  без AUDIT_WRITE рвётся SSH с tty (`linux_audit_write_entry failed`);
  без KILL supervisord не может перезапустить Xvnc или XFCE (`PermissionError` на `os.kill`).
- **VS Code запускается с `--disable-gpu --no-sandbox`** (обёртка `/usr/local/bin/code`). Без
  `--no-sandbox` Electron падает: `The setuid sandbox is not running as root` и `Failed to move to
  new namespace ... Operation not permitted`. Под `no-new-privileges` setuid-песочница не
  работает, а userns-песочницу режет seccomp Docker. Изоляцию в этом случае даёт контейнер.
  Телеметрия, обновления и автообновление расширений выключены через `/etc/vscode/policy.json`.
  Политики пользователь не перекроет (в логе VS Code видно `updates are disabled by policy`).
  Значения по умолчанию лежат в skel `settings.json`, там же выключены AI-функции
  (`chat.disableAIFeatures`).
- **Codex: `sandbox_mode = "danger-full-access"`.** Встроенная песочница Codex (bubblewrap) в
  контейнере не стартует: `bwrap: No permissions to create a new namespace`. Если её оставить, Codex
  не выполнит ни одной команды. Изоляцию даёт контейнер. `requirements.toml` закрывает веб-поиск,
  а провайдера и base_url он принудительно задать не умеет.
- **OpenCode:** `policies` в `/etc/opencode/opencode.json` запрещают все провайдеры, кроме
  `litellm`. Проверено: `opencode models` показывает только `litellm/*`, без них показывал
  встроенные `openai/*`.
- **SSH:** `UsePAM no`. В контейнере `pam_loginuid` без `CAP_AUDIT_CONTROL` роняет вход, а
  пользы от PAM здесь нет. У dev пароль `*` (не `!`): при `UsePAM no` sshd не пускает в
  «заблокированную» учётную запись даже по ключу. Ключи хоста генерируются при первом старте
  контейнера, в образе их нет.

## Замеры (Docker Desktop, WSL2, 24.11.2026)

| | RAM (`docker stats`) | PIDs |
|---|---|---|
| Место сразу после старта (XFCE + Xvnc + sshd) | 170–195 MiB | 48 |
| В покое после запуска всех агентов (в счёт попадает page cache их бинарников) | ~395–425 MiB | 48 |
| С открытым VS Code (одна папка, без расширений) | 705–757 MiB | 191–241 |

OpenCode после первого запуска оставляет фоновый `opencode serve --service`, это ещё около 290 MiB RSS.
С 4 ГБ на место хватает на VS Code и пару агентов одновременно.

Размер образа: 1,34 ГБ в сжатом виде (`docker image inspect .Size`), 3,5 ГБ на диске внутри
контейнера, 4,98 ГБ в `docker image ls` на Docker Desktop (containerd считает сжатые и
распакованные слои вместе). Самые большие части: VS Code (~1,1 ГБ), Codex (~430 МБ), Claude Code
(~350 МБ), OpenCode (~265 МБ), build-essential и XFCE.

## Известные ограничения

- Ярлыки на рабочем столе XFCE 4.20 может пометить как «недоверенные» и спросить подтверждение
  при первом запуске (доверие хранится в gvfs-метаданных, а gvfs не установлен).
- Бинарник OpenCode (вариант avx2 или baseline) выбирается по CPU машины сборки. Собирать нужно
  на CPU того же класса, что и хост песочницы.
- `~/.codex/config.toml` перезаписывается при старте, поэтому доверенные проекты, которые туда
  пишет Codex, теряются после рестарта места. Так требует контракт.
