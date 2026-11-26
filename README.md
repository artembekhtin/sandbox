# sandbox

Изолированные рабочие места разработчиков на Debian-машине с Docker: Debian-контейнер с XFCE
по VNC (логин и пароль), SSH, sudo, VS Code, Claude Code, Codex CLI, OpenCode, Pi. Модели — через
AI gateway (LiteLLM), веб — через Squid на gateway, прямой выход из контейнеров закрыт.

- `vnc-seat/` — скрипт `vnc-seat.sh` и инструкция: [vnc-seat/README.md](vnc-seat/README.md)
- `image/` — образ рабочего места (собирается `vnc-seat.sh build`)
- `docs/interfaces.md` — переменные окружения, порты и пути образа

```bash
git clone https://github.com/artembekhtin/sandbox && cd sandbox/vnc-seat
sudo ./vnc-seat.sh build && sudo ./vnc-seat.sh init
sudo ./vnc-seat.sh create alice --vnc-port 5911
```
