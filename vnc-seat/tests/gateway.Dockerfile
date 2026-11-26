# Тестовый GATEWAY-AI: Squid :3128 и проброс :4000 к LiteLLM на машине разработчика.
FROM debian:trixie
RUN apt-get update && apt-get install -y --no-install-recommends squid socat ca-certificates \
 && rm -rf /var/lib/apt/lists/*
COPY squid.conf /etc/squid/squid.conf
# LITELLM_UPSTREAM — host:port настоящего LiteLLM (по умолчанию LiteLLM на хосте Docker Desktop)
CMD ["sh", "-c", "socat TCP-LISTEN:4000,fork,reuseaddr TCP:${LITELLM_UPSTREAM:-host.docker.internal:4000} & squid -N -f /etc/squid/squid.conf"]
