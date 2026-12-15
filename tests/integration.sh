#!/bin/bash
# Pruebas de integración contra los servicios reales del laboratorio.
# Se ejecuta desde el contenedor "tester" (docker compose run tester), que está
# en la red 192.168.50.0/24 con IP fija, o desde cualquier host de esa red.
#
# Variables (valores por defecto = docker-compose.yml):
#   NS1, NS2, RADIUS_HOST, DHCP_IFACE, TSIG_KEYFILE, DOMAIN
#   RADIUS_SECRET, RADIUS_USER, RADIUS_PASSWORD (obligatorias)
set -uo pipefail

NS1="${NS1:-192.168.50.2}"
NS2="${NS2:-192.168.50.3}"
RADIUS_HOST="${RADIUS_HOST:-192.168.50.5}"
DHCP_IFACE="${DHCP_IFACE:-eth0}"
TSIG_KEYFILE="${TSIG_KEYFILE:-/tsig/transfer.key}"
DOMAIN="${DOMAIN:-myempresa.test}"
: "${RADIUS_SECRET:?}" "${RADIUS_USER:?}" "${RADIUS_PASSWORD:?}"

PASS=0; FAIL=0
ok()   { echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad()  { echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (esperado: '$3', obtenido: '$2')"; fi; }
q()    { dig +short +time=2 +tries=2 "@$1" "$2" "$3" | grep -v '^;' | sort | tr '\n' ' ' | sed 's/ $//'; }

echo "== DNS: zona directa, reversas y servidor secundario"
for ns in "$NS1" "$NS2"; do
  check "$ns  A ns1.$DOMAIN"      "$(q "$ns" "ns1.$DOMAIN" A)"     "192.168.50.2"
  check "$ns  A www.$DOMAIN"      "$(q "$ns" "www.$DOMAIN" A)"     "192.168.50.10"
  check "$ns  A dhcp.$DOMAIN"     "$(q "$ns" "dhcp.$DOMAIN" A)"    "192.168.50.4"
  check "$ns  A radius.$DOMAIN"   "$(q "$ns" "radius.$DOMAIN" A)"  "192.168.50.5"
  check "$ns  AAAA ns2.$DOMAIN"   "$(q "$ns" "ns2.$DOMAIN" AAAA)"  "fd00:cafe:beef::3"
  check "$ns  NS $DOMAIN"         "$(q "$ns" "$DOMAIN" NS)"        "ns1.$DOMAIN. ns2.$DOMAIN."
  check "$ns  PTR 192.168.50.5"   "$(dig +short +time=2 "@$ns" -x 192.168.50.5)"       "radius.$DOMAIN."
  check "$ns  PTR fd00:cafe:beef::2" "$(dig +short +time=2 "@$ns" -x fd00:cafe:beef::2)" "ns1.$DOMAIN."
done

# El secundario debe tener el mismo serial que el primario (zona transferida)
serial() { dig +short +time=2 +tries=1 "@$1" "$2" SOA 2>/dev/null | grep -v '^;' | awk 'NF==7 {print $3}'; }
is_num() { [[ "$1" =~ ^[0-9]+$ ]]; }
for _ in $(seq 1 30); do
  s1="$(serial "$NS1" "$DOMAIN")"; s2="$(serial "$NS2" "$DOMAIN")"
  is_num "$s1" && [ "$s1" = "$s2" ] && break; sleep 2
done
if is_num "$s1" && [ "$s1" = "$s2" ]; then ok "serial de $DOMAIN igual en primario y secundario ($s1)"; else bad "serial distinto o ilegible: primario '$s1', secundario '$s2'"; fi

echo "== DNS: transferencias de zona con TSIG"
if dig +time=3 +tries=1 "@$NS1" "$DOMAIN" AXFR | grep -q "Transfer failed"; then
  ok "AXFR sin llave TSIG: rechazada"
else
  bad "AXFR sin llave TSIG: NO fue rechazada"
fi
if [ -r "$TSIG_KEYFILE" ]; then
  axfr_records=$(dig +time=3 +tries=1 -k "$TSIG_KEYFILE" "@$NS1" "$DOMAIN" AXFR | grep -cE "IN\s+(A|AAAA)\s")
  if [ "$axfr_records" -ge 8 ]; then ok "AXFR con llave TSIG: aceptada ($axfr_records registros A/AAAA)"; else bad "AXFR con llave TSIG: falló"; fi
else
  bad "no se puede leer la llave TSIG en $TSIG_KEYFILE"
fi
if dig +time=3 +tries=1 -k "$TSIG_KEYFILE" "@$NS2" "$DOMAIN" AXFR | grep -q "Transfer failed"; then
  ok "el secundario no transfiere zonas a nadie"
else
  bad "el secundario permitió una transferencia"
fi

echo "== DNS: DNSSEC"
rrsig=""
for _ in $(seq 1 30); do
  rrsig=$(dig +dnssec +time=2 "@$NS1" "$DOMAIN" SOA | grep -c "RRSIG")
  [ "$rrsig" -ge 1 ] && break; sleep 2
done
if [ "${rrsig:-0}" -ge 1 ]; then ok "zona $DOMAIN firmada (RRSIG presente en el primario)"; else bad "zona $DOMAIN sin firma RRSIG"; fi
if [ "$(dig +short +time=2 "@$NS1" "$DOMAIN" DNSKEY | wc -l)" -ge 1 ]; then ok "DNSKEY publicada"; else bad "sin DNSKEY"; fi
for _ in $(seq 1 30); do
  [ "$(dig +dnssec +time=2 "@$NS2" "$DOMAIN" SOA | grep -c RRSIG)" -ge 1 ] && break; sleep 2
done
if [ "$(dig +dnssec +time=2 "@$NS2" "$DOMAIN" SOA | grep -c RRSIG)" -ge 1 ]; then ok "el secundario sirve la zona firmada"; else bad "el secundario no tiene la zona firmada"; fi

echo "== DHCPv4 (Kea)"
LEASES=$(mktemp)
# -sf /bin/true: se pide un lease sin reconfigurar la interfaz del cliente de pruebas
if timeout 40 dhclient -4 -1 -sf /bin/true -lf "$LEASES" -pf /tmp/dhclient-test.pid "$DHCP_IFACE" >/dev/null 2>&1; then
  addr=$(grep -m1 "fixed-address" "$LEASES" | awk '{print $2}' | tr -d ';')
  dns=$(grep -m1 "domain-name-servers" "$LEASES" | sed -E 's/.*domain-name-servers ([^;]+);/\1/')
  dom=$(grep -m1 "option domain-name " "$LEASES" | sed -E 's/.*domain-name "([^"]+)".*/\1/')
  last=${addr##*.}
  if [[ "$addr" == 192.168.50.* ]] && [ "$last" -ge 100 ] && [ "$last" -le 199 ]; then ok "lease $addr dentro del pool 192.168.50.100-199"; else bad "lease fuera del pool: '$addr'"; fi
  check "opción domain-name-servers" "$dns" "192.168.50.2,192.168.50.3"
  check "opción domain-name" "$dom" "$DOMAIN"
  dhclient -4 -r -sf /bin/true -lf "$LEASES" -pf /tmp/dhclient-test.pid "$DHCP_IFACE" >/dev/null 2>&1 || true
else
  bad "no se obtuvo un lease DHCP en $DHCP_IFACE"
fi
rm -f "$LEASES"

echo "== RADIUS (FreeRADIUS)"
# radclient (FreeRADIUS 3.2.5+) agrega Message-Authenticator automáticamente.
radius() { # $1 usuario, $2 contraseña, $3 secreto
  printf 'User-Name = "%s"\nUser-Password = "%s"\n' "$1" "$2" \
    | radclient -r 1 -t 3 "$RADIUS_HOST:1812" auth "$3" 2>&1 \
    | grep -oE '^Received Access-(Accept|Reject)' | awk '{print $2}'
}
check "usuario válido"              "$(radius "$RADIUS_USER" "$RADIUS_PASSWORD" "$RADIUS_SECRET")" "Access-Accept"
check "contraseña incorrecta"       "$(radius "$RADIUS_USER" "contrasena-incorrecta" "$RADIUS_SECRET")" "Access-Reject"
check "usuario inexistente"         "$(radius "no-existe" "cualquiera-123" "$RADIUS_SECRET")" "Access-Reject"
check "secreto compartido inválido (sin respuesta)" "$(radius "$RADIUS_USER" "$RADIUS_PASSWORD" "secreto-incorrecto-123")" ""
# Petición válida pero SIN Message-Authenticator, construida a mano: debe descartarse
check "sin Message-Authenticator (descartada, BlastRADIUS)" \
  "$(RADIUS_HOST="$RADIUS_HOST" python3 "$(dirname "$0")/radius_no_message_authenticator.py")" "sin-respuesta"

echo ""
echo "Resultado: $PASS pruebas superadas, $FAIL fallidas"
[ "$FAIL" -eq 0 ]
