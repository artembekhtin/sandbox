#!/usr/bin/env bash
# Тестовый стенд для vnc-seat.sh: «хост заказчика» (Debian trixie, systemd, Docker внутри)
# и «GATEWAY-AI» (Squid + проброс к LiteLLM) — два контейнера в отдельной сети, как два хоста.
#   tests/stand.sh up     — поднять, загрузить образ места внутрь стенда
#   tests/stand.sh regw [IP] — пересоздать gateway с другим IP под тем же именем (по умолчанию 10.89.0.11)
#   tests/stand.sh down   — убрать всё vs-test-*
# --privileged только здесь: вложенному Docker и iptables нужен полный доступ к ядру.
# На Windows из Git Bash: MSYS_NO_PATHCONV=1 tests/stand.sh up
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
SRC=$(cd .. && { pwd -W 2>/dev/null || pwd; })
IMAGE=${VNC_SEAT_IMAGE:-coding-sandbox/workstation:dev}
NET=vs-test-net STAND=vs-test-stand GW=vs-test-gw
# Имя gateway, как у заказчика: резолвится на «хосте» через DNS Docker (алиас в сети стенда)
GW_NAME=ai-gateway-prod

# LITELLM_UPSTREAM — куда gateway пробрасывает :4000 (по умолчанию LiteLLM на хосте Docker Desktop)
run_gw() {
  docker run -d --name "$GW" --network "$NET" --network-alias "$GW_NAME" --ip "$1" \
    -e LITELLM_UPSTREAM="${LITELLM_UPSTREAM:-host.docker.internal:4000}" vs-test-gw >/dev/null
}

regw() {
  docker rm -f "$GW" >/dev/null 2>&1 || true
  run_gw "${1:-10.89.0.11}"
  echo "gateway $GW_NAME -> ${1:-10.89.0.11}"
}

up() {
  docker network inspect "$NET" >/dev/null 2>&1 || docker network create --subnet 10.89.0.0/24 "$NET" >/dev/null
  docker build -q -t vs-test-stand -f stand.Dockerfile . >/dev/null
  docker build -q -t vs-test-gw -f gateway.Dockerfile . >/dev/null
  docker rm -f "$GW" "$STAND" >/dev/null 2>&1 || true
  run_gw 10.89.0.10
  docker run -d --privileged --name "$STAND" --hostname vs-test-stand --network "$NET" --ip 10.89.0.2 \
    -v vs-test-stand-docker:/var/lib/docker -v "$SRC:/opt/vnc-seat-src:ro" vs-test-stand >/dev/null
  # Скрипт копируем, а не исполняем с bind-mount: на томе Windows права 0777, как у чужого файла
  for _ in $(seq 1 60); do docker exec "$STAND" docker info >/dev/null 2>&1 && break; sleep 2; done
  docker exec "$STAND" docker info >/dev/null || { echo "Docker в стенде не поднялся" >&2; exit 1; }
  docker exec "$STAND" install -m 0755 /opt/vnc-seat-src/vnc-seat.sh /usr/local/sbin/vnc-seat.sh
  if ! docker exec "$STAND" docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "загружаю $IMAGE в стенд…"
    docker save "$IMAGE" | docker exec -i "$STAND" docker load >/dev/null
  fi
  echo "стенд готов: docker exec -it $STAND bash; gateway — $GW_NAME, 10.89.0.10 (Squid :3128, LiteLLM :4000)"
}

down() {
  docker rm -f "$STAND" "$GW" >/dev/null 2>&1 || true
  docker volume rm vs-test-stand-docker >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  docker image rm vs-test-stand vs-test-gw >/dev/null 2>&1 || true
  echo "стенд убран"
}

case "${1:-}" in up) up ;; regw) regw "${2:-}" ;; down) down ;; *) echo "usage: $0 up|regw [IP]|down" >&2; exit 2 ;; esac
