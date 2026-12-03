# syntax=docker/dockerfile:1.7
# Рабочее место разработчика: XFCE в TigerVNC (:1/5901) + sshd (2222) + кодинг-агенты на LiteLLM.
# Пользователь uid 1000 собирается как dev; cs-entrypoint переименовывает его по SEAT_USER.
# sudo стоит, но работает только при SEAT_SUDO=1 и без no-new-privileges (см. README).

ARG DEBIAN_IMAGE=debian:trixie-slim

# ---------- 1. Загрузки с проверкой sha256: Node, uv, ключи apt ----------
FROM ${DEBIAN_IMAGE} AS fetch
# Pi требует Node >=22.19; берём официальный tar.xz, а не nodesource, чтобы не тащить чужой apt-репозиторий
ARG NODE_VERSION=22.23.5
ARG NODE_SHA256=cdeb8670a0c81f51b4dc4ac61919f9b1ad917b304bf8221eb939570663d240f8
ARG UV_VERSION=0.13.9
ARG UV_SHA256=a7fbaff2b9a271d85c1bdb540941090fd1ce011797b4abeb48e4dcd39c2471d5
# Отпечатки ключей сверяем явно: подмена ключа = подмена всех пакетов из репозитория
ARG CLAUDE_KEY_FPR=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE
ARG MS_KEY_FPR=BC528686B50D79E339D3721CEB3E94ADBE1229CF

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl xz-utils gnupg \
 && rm -rf /var/lib/apt/lists/*

RUN set -eux; \
    curl -fsSLo /tmp/node.tar.xz "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz"; \
    echo "${NODE_SHA256}  /tmp/node.tar.xz" | sha256sum -c -; \
    mkdir -p /opt/node; \
    tar -xJf /tmp/node.tar.xz -C /opt/node --strip-components=1 --no-same-owner; \
    rm -f /tmp/node.tar.xz /opt/node/*.md /opt/node/LICENSE; \
    rm -rf /opt/node/include /opt/node/share/doc

RUN set -eux; \
    curl -fsSLo /tmp/uv.tar.gz "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-x86_64-unknown-linux-gnu.tar.gz"; \
    echo "${UV_SHA256}  /tmp/uv.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/uv.tar.gz -C /tmp; \
    install -D -m 0755 /tmp/uv-x86_64-unknown-linux-gnu/uv /opt/uv/uv; \
    install -D -m 0755 /tmp/uv-x86_64-unknown-linux-gnu/uvx /opt/uv/uvx

RUN set -eux; \
    mkdir -p /opt/keys; \
    curl -fsSLo /opt/keys/claude-code.asc https://downloads.claude.ai/keys/claude-code.asc; \
    curl -fsSLo /opt/keys/microsoft.asc https://packages.microsoft.com/keys/microsoft.asc; \
    gpg --show-keys --with-colons /opt/keys/claude-code.asc | grep -q "^fpr:::::::::${CLAUDE_KEY_FPR}:"; \
    gpg --show-keys --with-colons /opt/keys/microsoft.asc | grep -q "^fpr:::::::::${MS_KEY_FPR}:"

# ---------- 2. npm-агенты в отдельный префикс, потом копируем в /usr/local ----------
FROM fetch AS npm-tools
ARG CODEX_VERSION=0.172.0
ARG OPENCODE_VERSION=2.4.1
ARG PI_VERSION=1.6.0
# apt | npm: npm — запасной путь, если downloads.claude.ai недоступен из сети сборки
ARG CLAUDE_CODE_SOURCE=apt
ARG CLAUDE_CODE_NPM_VERSION=2.1.325
ENV PATH=/opt/node/bin:/opt/npm-global/bin:$PATH \
    NPM_CONFIG_UPDATE_NOTIFIER=false NPM_CONFIG_FUND=false NPM_CONFIG_AUDIT=false
# --ignore-scripts: чужой postinstall не должен исполняться при сборке
RUN set -eux; \
    npm install -g --prefix /opt/npm-global --ignore-scripts \
        "@openai/codex@${CODEX_VERSION}" \
        "@earendil-works/pi-coding-agent@${PI_VERSION}"; \
    # Исключение: без postinstall @opencode/cli не выбирает нативный бинарник и падает при запуске
    npm install -g --prefix /opt/npm-global "@opencode/cli@${OPENCODE_VERSION}"; \
    # postinstall уже положил нужный бинарник в bin/ (выбор avx2/baseline — по CPU машины сборки);
    # четыре варианта по ~260 МБ в node_modules в рантайме не нужны
    rm -rf /opt/npm-global/lib/node_modules/@opencode/cli/node_modules/@opencode/cli-linux-*; \
    if [ "${CLAUDE_CODE_SOURCE}" = npm ]; then \
        npm install -g --prefix /opt/npm-global "@anthropic-ai/claude-code@${CLAUDE_CODE_NPM_VERSION}"; \
    fi; \
    npm cache clean --force; \
    codex --version; pi --version; opencode --version

# ---------- 3. Итоговый образ ----------
FROM ${DEBIAN_IMAGE}
ARG CLAUDE_CODE_SOURCE=apt
ARG CLAUDE_CODE_VERSION=2.1.325-1
ARG VSCODE_VERSION=1.147.0-1794903003
ARG CONTINUE_VERSION=2.0.0
ENV DEBIAN_FRONTEND=noninteractive \
    LANG=en_US.UTF-8 LC_ALL= \
    NPM_CONFIG_UPDATE_NOTIFIER=false

# Документацию и чужие локали не ставим: это сотни мегабайт, которые никто не читает в песочнице
RUN printf '%s\n' \
      'path-exclude=/usr/share/doc/*' 'path-include=/usr/share/doc/*/copyright' \
      'path-exclude=/usr/share/man/*' 'path-exclude=/usr/share/info/*' \
      'path-exclude=/usr/share/locale/*' 'path-include=/usr/share/locale/ru/*' \
      'path-include=/usr/share/locale/en*' 'path-include=/usr/share/locale/locale.alias' \
      > /etc/dpkg/dpkg.cfg.d/01-slim

COPY --from=fetch /opt/keys/ /etc/apt/keyrings/
# Сначала CA-бандл: без него apt не проверит TLS сторонних https-репозиториев
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
RUN set -eux; \
    chmod 0644 /etc/apt/keyrings/*.asc; \
    printf '%s\n' 'Types: deb' 'URIs: https://packages.microsoft.com/repos/code' 'Suites: stable' \
      'Components: main' 'Architectures: amd64' 'Signed-By: /etc/apt/keyrings/microsoft.asc' \
      > /etc/apt/sources.list.d/vscode.sources; \
    if [ "${CLAUDE_CODE_SOURCE}" = apt ]; then \
      printf '%s\n' 'Types: deb' 'URIs: https://downloads.claude.ai/claude-code/apt/stable' 'Suites: stable' \
        'Components: main' 'Signed-By: /etc/apt/keyrings/claude-code.asc' \
        > /etc/apt/sources.list.d/claude-code.sources; \
      CLAUDE_PKG="claude-code=${CLAUDE_CODE_VERSION}"; \
    else CLAUDE_PKG=""; fi; \
    # Пакет code иначе сам допишет свой vscode.list рядом с нашим .sources
    echo 'code code/add-microsoft-repo boolean false' | debconf-set-selections; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg locales tzdata procps iproute2 less nano vim-tiny file unzip xz-utils \
      gettext-base jq ripgrep fd-find git git-lfs openssh-client openssh-server supervisor \
      sudo libpam-pwdfile openssl \
      build-essential python3 python3-venv pipx \
      xfce4 xfce4-terminal dbus-x11 adwaita-icon-theme fonts-dejavu-core fonts-noto-core \
      tigervnc-standalone-server tigervnc-tools x11-xserver-utils \
      "code=${VSCODE_VERSION}" ${CLAUDE_PKG}; \
    apt-get clean; rm -rf /var/lib/apt/lists/* /var/cache/debconf/*-old; \
    sed -i -E 's/^# *(en_US\.UTF-8 UTF-8|ru_RU\.UTF-8 UTF-8)/\1/' /etc/locale.gen; locale-gen; \
    ln -s /usr/bin/fdfind /usr/local/bin/fd; \
    # Ключи хоста из пакета были бы общими для всех мест — генерируются в entrypoint
    rm -f /etc/ssh/ssh_host_*; \
    git lfs install --system --skip-repo

COPY --from=fetch /opt/node/ /usr/local/
COPY --from=fetch /opt/uv/ /usr/local/bin/
COPY --from=npm-tools /opt/npm-global/lib/node_modules/ /usr/local/lib/node_modules/
COPY --from=npm-tools /opt/npm-global/bin/ /usr/local/bin/
COPY rootfs/ /

RUN set -eux; \
    chmod 0755 /usr/local/sbin/cs-entrypoint /usr/local/bin/cs-xfce-session /usr/local/bin/cs-xvnc /usr/local/bin/code \
          /usr/local/bin/claude-personal /usr/local/bin/codex-personal; \
    # Без default-конфига панель на первом входе показывает диалог выбора
    cp /etc/xdg/xfce4/panel/default.xml /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml; \
    # Кнопка «веб-браузер» в доке ведёт в никуда: браузера в образе нет намеренно
    sed -i -e '/<value type="int" value="15"\/>/d' -e '/name="plugin-15"/,+4d' \
      /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml; \
    ! grep -q web-browser /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml; \
    # source до проверки PS1: иначе неинтерактивный ssh-вызов (VS Code Remote, ssh host cmd) ключ не увидит
    sed -i '1i # coding-sandbox: окружение агентов для любых bash, не только login\nfor f in /etc/profile.d/10-dev-env.sh /etc/profile.d/llm-gateway.sh; do [ -r "$f" ] && . "$f"; done; unset f\n' /etc/bash.bashrc; \
    groupadd -g 1000 dev; \
    useradd -u 1000 -g 1000 -m -s /bin/bash dev; \
    # '*' вместо '!': при UsePAM no sshd не пускает даже по ключу в «заблокированную» учётку
    usermod -p '*' dev; \
    chmod 0750 /home/dev; \
    chmod +x /home/dev/Desktop/*.desktop; \
    mkdir -p /tmp/.X11-unix && chmod 1777 /tmp/.X11-unix; \
    mkdir -p /var/log/supervisor /etc/claude-code /etc/codex /etc/opencode; \
    claude --version; /usr/local/bin/code --version --user-data-dir /tmp/vsc; rm -rf /tmp/vsc

# Общее расширение VS Code для всех мест, включая места с существующим домашним томом.
RUN set -eux; \
    code --user-data-dir /tmp/cs-vscode-data --extensions-dir /tmp/cs-vscode-extensions \
      --install-extension "Continue.continue@${CONTINUE_VERSION}" --force; \
    extension="$(find /tmp/cs-vscode-extensions -mindepth 1 -maxdepth 1 -type d \
      -iname "continue.continue-${CONTINUE_VERSION}*" -print -quit)"; \
    test -n "$extension"; \
    jq -e --arg version "$CONTINUE_VERSION" \
      '.publisher == "Continue" and .name == "continue" and .version == $version' "$extension/package.json"; \
    mv "$extension" /usr/share/code/resources/app/extensions/continue-coding-sandbox; \
    rm -rf /tmp/cs-vscode-data /tmp/cs-vscode-extensions

EXPOSE 2222 5901
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s \
  CMD bash -c '</dev/tcp/127.0.0.1/2222 && </dev/tcp/127.0.0.1/5901' || exit 1
ENTRYPOINT ["/usr/local/sbin/cs-entrypoint"]
CMD ["/usr/bin/supervisord", "-n", "-c", "/etc/supervisor/supervisord.conf"]
