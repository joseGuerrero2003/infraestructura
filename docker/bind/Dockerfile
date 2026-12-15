FROM ubuntu:24.04

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends bind9 bind9-utils bind9-dnsutils \
 && rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh \
 && install -d -o root -g bind -m 0750 /etc/bind/tsig

EXPOSE 53/udp 53/tcp

HEALTHCHECK --interval=5s --timeout=3s --retries=12 \
  CMD dig +short +time=2 +tries=1 @127.0.0.1 myempresa.test SOA | grep -q ns1.myempresa.test

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
