Рабочее место coding-sandbox
# cs-entrypoint: README (файл обновляется при старте места; свои заметки держите в другом файле)

ШЛЮЗ LLM НЕ НАСТРОЕН: агенты стоят «как из коробки», входите своими аккаунтами.
Откройте «Терминал» (или терминал VS Code), перейдите в проект и запустите:

  claude      Claude Code       (вход: /login — аккаунт Claude или ключ API)
  codex       OpenAI Codex CLI  (вход: codex login)
  opencode    OpenCode          (вход: opencode auth login)
  pi          Pi coding agent   (вход: /login внутри pi)

Браузера в образе нет намеренно: ссылку для входа откройте в браузере на своём компьютере.
claude-personal и codex-personal — то же, но с отдельными настройками (~/.claude-personal,
~/.codex-personal); codex-personal login --device-auth — вход подпиской ChatGPT по коду.
Свои npm-пакеты:   npm i -g <пакет>     (ставятся в ~/.npm-global)
Python-утилиты:    pipx install <пакет> или uv tool install <пакет>   (в ~/.local)
${SUDO_LINE} Всё ваше — в ${SEAT_HOME}, он переживает пересоздание контейнера.
