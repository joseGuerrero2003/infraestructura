FROM ubuntu:24.04

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends freeradius freeradius-utils \
 && rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh

EXPOSE 1812/udp 1813/udp

# Sano solo si hay un proceso escuchando en el puerto UDP 1812 (0714 en hexadecimal)
HEALTHCHECK --interval=5s --timeout=3s --start-period=10s --retries=3 \
  CMD awk 'NR>1 && $2 ~ /:0714$/ {f=1} END {exit !f}' /proc/net/udp

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
