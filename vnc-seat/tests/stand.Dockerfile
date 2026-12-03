# Тестовый стенд «Debian-хост заказчика»: systemd + Docker внутри контейнера.
# Только для проверки vnc-seat.sh: запускается с --privileged (см. stand.sh).
FROM debian:trixie
ENV container=docker
RUN apt-get update \
 && apt-get install -y --no-install-recommends systemd systemd-sysv dbus docker.io docker-cli iptables iproute2 \
      curl ca-certificates procps less \
 && rm -rf /var/lib/apt/lists/* \
 && systemctl mask getty.target systemd-logind.service console-getty.service \
 && systemctl enable docker.service
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
