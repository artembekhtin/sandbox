# sandbox

Изолированные рабочие места разработчиков на Debian-машине с Docker: Debian-контейнер с XFCE
по VNC (логин и пароль), SSH, sudo, VS Code с Continue, Claude Code, Codex CLI, OpenCode и Pi.
Корпоративные модели идут через `https://ai-gateway-prod.dom.com` (Nginx и LiteLLM), веб и личные
подписки — через HTTP-прокси Xray на `192.168.28.20:3128`.

- `vnc-seat/` — скрипт `vnc-seat.sh` и инструкция: [vnc-seat/README.md](vnc-seat/README.md)
- `image/` — образ рабочего места (собирается `vnc-seat.sh build`)
- `docs/interfaces.md` — контракт образа для Ansible
- [NETWORK_SCHEME_NOTES.md](NETWORK_SCHEME_NOTES.md) — изменения для сетевой схемы

```bash
git clone https://github.com/artembekhtin/sandbox && cd sandbox/vnc-seat
sudo ./vnc-seat.sh build && sudo ./vnc-seat.sh init
# Перед созданием места настройте ключ по инструкции в vnc-seat/README.md.
sudo ./vnc-seat.sh create alice --vnc-port 5911
```
