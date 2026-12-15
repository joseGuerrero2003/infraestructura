#!/bin/bash
# Arranque de FreeRADIUS. Exige el secreto y el usuario de laboratorio por
# variables de entorno, genera el archivo authorize desde la plantilla y valida
# la configuración antes de iniciar. Los valores nunca se imprimen.
set -euo pipefail

: "${RADIUS_SECRET:?Defina RADIUS_SECRET}"
: "${RADIUS_USER:?Defina RADIUS_USER}"
: "${RADIUS_PASSWORD:?Defina RADIUS_PASSWORD}"

# Caracteres seguros para el formato de FreeRADIUS (sin comillas ni espacios)
SAFE='^[A-Za-z0-9._@+-]+$'
[[ "$RADIUS_USER" =~ $SAFE ]]     || { echo "ERROR: RADIUS_USER contiene caracteres no permitidos" >&2; exit 1; }
[[ "$RADIUS_PASSWORD" =~ $SAFE ]] || { echo "ERROR: RADIUS_PASSWORD contiene caracteres no permitidos" >&2; exit 1; }
[[ "$RADIUS_SECRET" =~ $SAFE ]]   || { echo "ERROR: RADIUS_SECRET contiene caracteres no permitidos" >&2; exit 1; }
[ "${#RADIUS_SECRET}" -ge 16 ]   || { echo "ERROR: RADIUS_SECRET debe tener al menos 16 caracteres" >&2; exit 1; }
[ "${#RADIUS_PASSWORD}" -ge 12 ] || { echo "ERROR: RADIUS_PASSWORD debe tener al menos 12 caracteres" >&2; exit 1; }
case "$RADIUS_SECRET" in testing123) echo "ERROR: no use el secreto por defecto de FreeRADIUS" >&2; exit 1 ;; esac
case "$RADIUS_SECRET$RADIUS_PASSWORD" in *reemplace*) echo "ERROR: .env tiene los valores de ejemplo; ejecute scripts/generate-env.sh" >&2; exit 1 ;; esac

RADDB=/etc/freeradius/3.0
AUTHORIZE="$RADDB/mods-config/files/authorize"

# Los archivos montados desde el host pueden llegar con permisos 777 (Docker
# Desktop en Windows) y FreeRADIUS rechaza configuraciones escribibles por todos.
# Se copian con dueño root:freerad y permisos 0640.
install -m 0640 -o root -g freerad /etc/freeradius/src/clients.conf "$RADDB/clients.conf"
# Bash reemplaza los marcadores sin pasar los valores como argumentos de procesos
template="$(cat /etc/freeradius/src/users)"
template="${template//__RADIUS_USER__/$RADIUS_USER}"
template="${template//__RADIUS_PASSWORD__/$RADIUS_PASSWORD}"
umask 027
printf '%s\n' "$template" > "$AUTHORIZE"
chown root:freerad "$AUTHORIZE"
chmod 0640 "$AUTHORIZE"

# FreeRADIUS escribe los errores de validación en su log: se envían a stdout
if ! check="$(freeradius -C -l stdout 2>&1)"; then
  printf '%s\n' "$check" >&2
  echo "ERROR: la configuración de FreeRADIUS no es válida" >&2
  exit 1
fi
echo "Configuración de FreeRADIUS válida"
echo "Iniciando FreeRADIUS"
exec freeradius -f -l stdout
