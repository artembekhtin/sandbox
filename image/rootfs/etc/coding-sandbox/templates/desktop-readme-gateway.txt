Рабочее место coding-sandbox
# cs-entrypoint: README (файл обновляется при старте места; свои заметки держите в другом файле)

Агенты уже настроены на корпоративный LiteLLM, логиниться никуда не нужно.
Откройте «Терминал» (или терминал VS Code), перейдите в проект и запустите:

  claude      Claude Code            -> корпоративный LiteLLM (ключ места)
  codex       Codex CLI              -> корпоративный LiteLLM (модель по умолчанию из настроек места)
  opencode    OpenCode               -> корпоративный LiteLLM
  pi          Pi coding agent        -> корпоративный LiteLLM

В VS Code откройте Continue в боковой панели. Оно получает список моделей
с вашим ключом LiteLLM при загрузке конфигурации.

Модели, которые LiteLLM вернул для ключа при старте места:
${GATEWAY_MODEL_LIST}

Как выбрать модель в терминале:
  claude      /model <id> в сессии или claude --model <id>
  codex       codex -m <id> (возьмите ID из списка выше)
  opencode    /models в сессии или opencode run -m litellm/<id>; весь список — opencode models
  pi          /model в сессии или pi --model litellm/<id>; список — pi --list-models litellm

Проверить, что окружение на месте:  echo $ANTHROPIC_BASE_URL $OPENAI_BASE_URL

Личная подписка через прокси Xray:
  claude-personal   Claude Code по подписке Pro/Max, настройки в ~/.claude-personal.
                    Первый запуск покажет ссылку: откройте её в браузере на своём компьютере,
                    войдите и вставьте код в терминал (строка «Paste code here»).
  codex-personal    Codex по подписке ChatGPT, настройки в ~/.codex-personal.
                    Вход: codex-personal login --device-auth — печатает ссылку и одноразовый код;
                    перед этим включите «device code login» в настройках безопасности ChatGPT.
Токены подписок лежат только в вашем home; claude/codex без -personal их не видят.

Сеть: веб (apt, npm, pip, git по https) — через прокси, если он задан ($HTTPS_PROXY);
остальное наружу закрыто. Браузера в образе нет намеренно.
Свои npm-пакеты:   npm i -g <пакет>     (ставятся в ~/.npm-global)
Python-утилиты:    pipx install <пакет> или uv tool install <пакет>   (в ~/.local)
${SUDO_LINE} Всё ваше — в ${SEAT_HOME}, он переживает пересоздание контейнера.
Конфиги агентов (~/.codex/config.toml, ~/.config/opencode/opencode.json, ~/.pi/agent/*.json)
перезаписываются при каждом старте места — свои настройки кладите в другие файлы.
