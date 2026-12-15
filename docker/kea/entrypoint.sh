#!/bin/bash
# Arranque de Kea DHCPv4. Sustituye __INTERFACE__ por KEA_INTERFACE, valida las
# configuraciones v4 y v6 con "kea-dhcpX -t" y ejecuta el servidor DHCPv4.
set -euo pipefail

IFACE="${KEA_INTERFACE:-eth0}"
[[ "$IFACE" =~ ^[A-Za-z0-9_.@-]+$ ]] || { echo "ERROR: KEA_INTERFACE inválida: '$IFACE'" >&2; exit 1; }
ip link show "$IFACE" >/dev/null 2>&1 || { echo "ERROR: la interfaz $IFACE no existe" >&2; exit 1; }

SRC=/etc/kea/src
RUNTIME=/etc/kea/runtime
install -d -m 0755 "$RUNTIME" /run/kea /var/lib/kea
export KEA_LOCKFILE_DIR=/run/kea KEA_PIDFILE_DIR=/run/kea

sed "s/__INTERFACE__/$IFACE/g" "$SRC/kea-dhcp4.conf" > "$RUNTIME/kea-dhcp4.conf"
sed "s/__INTERFACE__/$IFACE/g" "$SRC/kea-dhcp6.conf" > "$RUNTIME/kea-dhcp6.conf"

kea-dhcp4 -t "$RUNTIME/kea-dhcp4.conf" >/dev/null
echo "kea-dhcp4.conf válido"
kea-dhcp6 -t "$RUNTIME/kea-dhcp6.conf" >/dev/null
echo "kea-dhcp6.conf válido (DHCPv6 no se ejecuta: la red de Docker del laboratorio es solo IPv4)"

echo "Iniciando Kea DHCPv4 en $IFACE"
exec kea-dhcp4 -c "$RUNTIME/kea-dhcp4.conf"
