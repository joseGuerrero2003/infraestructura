# Servicios de infraestructura para un ISP (DNS, DHCP y RADIUS)

Laboratorio con los servicios de red que necesita un proveedor de Internet para atender a sus clientes, ejecutados con **software real** en contenedores y verificados con **pruebas de integración automáticas** en GitHub Actions.

| Servicio | Software | Qué hace en el laboratorio |
|---|---|---|
| DNS primario (`ns1`) | BIND 9.18 | Zona autoritativa `myempresa.test` firmada con DNSSEC y zonas reversas IPv4 e IPv6 |
| DNS secundario (`ns2`) | BIND 9.18 | Copia de las zonas por transferencia autenticada con TSIG |
| DHCPv4 | Kea 2.4 | Asigna direcciones del pool y entrega los DNS y el dominio propios |
| AAA | FreeRADIUS 3.2 | Autentica suscriptores (Access-Accept / Access-Reject) |

## Objetivo y problema que resuelve

Un ISP necesita que sus clientes obtengan una dirección (DHCP), resuelvan nombres (DNS) y se autentiquen (RADIUS), y que esos servicios sean redundantes y seguros. El proyecto se planteó inicialmente sobre la red GPON del laboratorio i2t; para no depender del acceso físico se implementó con las mismas tecnologías en contenedores, con una topología reproducible en cualquier equipo con Docker.

## Arquitectura

```
                    Red del laboratorio 192.168.50.0/24 (Docker)
   ┌───────────────────────────────────────────────────────────────────────┐
   │                                                                       │
   │  ns1 .2  BIND primario ──(AXFR/IXFR + NOTIFY, firmados con TSIG)──▶ ns2 .3  BIND secundario
   │          myempresa.test (DNSSEC)                                      │
   │          50.168.192.in-addr.arpa / fd00:cafe:beef::/48 reversa        │
   │                                                                       │
   │  dhcp .4  Kea DHCPv4 ──▶ pool .100-.199, DNS .2 y .3, dominio myempresa.test
   │                                                                       │
   │  radius .5  FreeRADIUS ◀── NAS de la red .0/24 (secreto compartido + Message-Authenticator)
   │                                                                       │
   │  tester .60  cliente de pruebas: dig, dhclient, radclient (solo en pruebas)
   └───────────────────────────────────────────────────────────────────────┘
   Docker asigna .1-.62 a los servidores; el pool DHCP queda fuera de ese rango.
```

- **TSIG:** la llave `hmac-sha256` la genera el primario al primer arranque (`tsig-keygen`) en un volumen compartido; el secundario la monta en solo lectura. No está en el repositorio.
- **DNSSEC:** `dnssec-policy default` con *inline signing*; BIND genera y rota las llaves y el secundario sirve la zona firmada.
- **RADIUS:** el secreto y el usuario de laboratorio llegan por variables de entorno. Se exige `Message-Authenticator` en todas las peticiones (mitigación de BlastRADIUS, CVE-2024-3596).

## Estructura

```
docker-compose.yml           Servicios, red 192.168.50.0/24 con IP fijas y volumen de la llave TSIG
configs/dns-primary/         named.conf.options, named.conf.local y zonas (master_zones/)
configs/dns-secondary/       named.conf.options y named.conf.local
configs/dhcp/                kea-dhcp4.conf y kea-dhcp6.conf
freeradius/                  clients.conf y plantilla de usuarios
docker/{bind,kea,freeradius,tester}/   Dockerfile y entrypoint de cada imagen (Ubuntu 24.04)
tests/integration.sh         Pruebas de integración contra los servicios en ejecución
tests/radius_no_message_authenticator.py   Petición RADIUS sin Message-Authenticator (BlastRADIUS)
scripts/generate-env.sh      Genera .env con secretos aleatorios
.github/workflows/ci.yml     Validación estática + laboratorio completo + pruebas
```

## Requisitos

Docker con el plugin Compose v2. Alternativa sin instalar nada: abrir el repositorio en GitHub Codespaces (`.devcontainer/` incluye Docker).

## Instalación y ejecución

```bash
./scripts/generate-env.sh                       # crea .env con secretos aleatorios
docker compose up -d --build --wait             # construye y levanta los 4 servicios
docker compose run --rm tester /tests/integration.sh
docker compose down -v                          # apaga y borra el volumen de la llave TSIG
```

En Git Bash (Windows), anteponer `MSYS_NO_PATHCONV=1` al comando de pruebas para que Git Bash no convierta `/tests/integration.sh` en una ruta de Windows:

```bash
MSYS_NO_PATHCONV=1 docker compose run --rm tester /tests/integration.sh
```

Consultas manuales desde el contenedor de pruebas:

```bash
docker compose run --rm tester -c 'dig @192.168.50.2 www.myempresa.test +short'
docker compose run --rm tester -c 'dig @192.168.50.3 -x fd00:cafe:beef::2 +short'
docker compose run --rm tester -c 'dig +dnssec @192.168.50.2 myempresa.test SOA'
```

### Configuración

| Variable (`.env`) | Uso |
|---|---|
| `RADIUS_SECRET` | Secreto compartido NAS ↔ FreeRADIUS (mínimo 16 caracteres) |
| `RADIUS_USER`, `RADIUS_PASSWORD` | Suscriptor de laboratorio (contraseña mínimo 12 caracteres) |

FreeRADIUS no arranca con el secreto por defecto `testing123` ni con los valores de ejemplo de `.env.example`.

## Pruebas y resultados

`tests/integration.sh` ejecuta 31 comprobaciones contra los servicios reales:

| Área | Comprobaciones |
|---|---|
| DNS (en ns1 y ns2) | Registros A, AAAA y NS; PTR IPv4 e IPv6; mismo serial en primario y secundario |
| TSIG | AXFR sin llave rechazada; AXFR con llave aceptada; el secundario no transfiere a nadie |
| DNSSEC | RRSIG y DNSKEY en el primario; el secundario sirve la zona firmada |
| DHCPv4 | Un cliente obtiene un lease del pool con los DNS `192.168.50.2, 192.168.50.3` y el dominio `myempresa.test` |
| RADIUS | Usuario válido aceptado; contraseña incorrecta y usuario inexistente rechazados; secreto inválido y petición sin `Message-Authenticator` descartadas |

**Dónde se ejecutaron:**

- **Servicios reales sin contenedores:** BIND 9.18.39, Kea 2.4.1 y FreeRADIUS 3.2.5 (las mismas versiones de Ubuntu 24.04), cada uno en su propio *network namespace* con las IP del compose y los `entrypoint.sh` de este repositorio. Resultado: **31/31 en 3 ejecuciones desde cero**.
- **Comprobación de que la prueba de BlastRADIUS es válida:** la misma petición sin `Message-Authenticator` recibe `Access-Accept` de un servidor configurado con `require_message_authenticator = no`, y se descarta con la configuración del repositorio.
- **Contenedores en Windows:** Docker Desktop 25.0.3 con Git Bash, construyendo las imágenes desde cero. Resultado: **31/31**. Esta ejecución encontró tres problemas que no aparecían en Linux y que quedaron corregidos (ver Lecciones aprendidas).
- **Contenedores en GitHub Actions:** el workflow `CI` construye las imágenes, levanta el compose y ejecuta las mismas pruebas en cada push y pull request.
- **DHCPv6:** `kea-dhcp6 -t` valida la configuración en cada arranque del contenedor, pero el servidor no se ejecuta: la red del laboratorio en Docker es solo IPv4.

## Seguridad

- **Sin secretos en el repositorio:** la llave TSIG se genera al arrancar; los secretos de RADIUS viven en `.env` (ignorado por Git). La llave TSIG que existió en versiones anteriores del repositorio quedó en el historial de Git y ya no se usa: el laboratorio genera una nueva en cada volumen.
- **DNS:** consultas y recursión solo desde la red del laboratorio; transferencias solo con TSIG; versión de BIND oculta.
- **RADIUS:** clientes limitados a `192.168.50.0/24`; `Message-Authenticator` obligatorio; validación de los valores de entrada en el arranque.
- **DHCP:** `authoritative` y pool separado del rango de IP fijas.

## Limitaciones conocidas

- **DHCPv6 no se ejecuta en Docker** (red solo IPv4); la configuración está validada sintácticamente.
- **Usuario RADIUS en texto claro** en el archivo `authorize` del contenedor: aceptable en laboratorio; en producción se usaría un backend SQL/LDAP con contraseñas cifradas.
- **Sin integración DHCP → DNS (DDNS):** los leases no crean registros en BIND.
- **No se ejecutó sobre una red GPON real** ni con equipos de cliente físicos.
- **Codespaces:** la configuración de `.devcontainer/` usa la feature oficial `docker-in-docker`, pero no se probó en un Codespace.

## Lecciones aprendidas

- Las zonas reversas IPv6 necesitan los 32 nibbles de la dirección: los registros PTR originales tenían 24 y nunca resolvían; `dig -x` lo dejó en evidencia.
- `radclient` 3.2.5 agrega `Message-Authenticator` por su cuenta, así que comprobar BlastRADIUS exige construir el paquete a mano (y una prueba de control con la exigencia desactivada).
- `inline-signing` escribe la zona firmada junto al archivo original: las zonas deben estar en un directorio escribible por BIND.
- Docker Desktop en Windows monta los archivos con permisos 777 y FreeRADIUS se niega a arrancar si `clients.conf` es escribible por todos: la configuración se monta aparte y el entrypoint la copia con permisos 0640. FreeRADIUS escribe los errores de `freeradius -C` en su propio log, así que el entrypoint los redirige al log del contenedor para que un fallo no sea silencioso.
- Un healthcheck que solo comprueba que el proceso existe no detecta un servicio que se reinicia en bucle: los de RADIUS y DHCP verifican que el puerto UDP esté escuchando.
- Las dependencias de las pruebas deben probarse en la misma imagen donde corren: `python3-minimal` no incluye módulos como `secrets`, y el entorno de desarrollo sí los tenía. `generate-env.sh` tampoco debe depender de Python, que no existe en Git Bash.
- Validar configuraciones (`named-checkconf -z`, `kea-dhcp4 -t`, `freeradius -C`) no reemplaza probar los servicios: varios scripts de la versión anterior tenían rutas que hacían fallar el aprovisionamiento sin que la sintaxis mostrara errores.

## Versión anterior (no mantenida)

Estos archivos se conservan como registro del diseño original y **no forman parte del laboratorio actual**:

| Archivo o carpeta | Estado |
|---|---|
| `Vagrantfile`, `scripts/*-setup.sh`, `scripts/bootstrap.sh`, `scripts/client-setup.sh` | Laboratorio original con VMs. No aprovisiona correctamente (rutas inexistentes, BIND sin instalar, redes de clientes y servidores sin enrutamiento). Reemplazado por `docker-compose.yml`. |
| `docker/sim/`, `monitoring/prometheus_codespaces.yml` | Demo anterior con servicios **simulados** en Python (no eran DNS, DHCP ni RADIUS reales). |
| `k8s/`, `libreqos/`, `librenms/`, `openstack/` y sus scripts | Esqueletos de trabajo futuro, **no implementados**. |
| `freeradius/eap.conf` | Incompleto (declara PEAP sin configurarlo); no se usa. |
| `.devcontainer/Dockerfile` | De la demo anterior; el devcontainer actual usa una imagen base y la feature `docker-in-docker`. |
| `PRESENTATION.md` | Guion de la presentación de clase (noviembre de 2025) sobre la demo simulada. |
