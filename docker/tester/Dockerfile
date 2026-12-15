# Cliente de pruebas: dig, radclient y dhclient para las pruebas de integración.
FROM ubuntu:24.04

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      bind9-dnsutils freeradius-utils isc-dhcp-client iproute2 python3 \
 && rm -rf /var/lib/apt/lists/*

ENTRYPOINT ["/bin/bash"]
