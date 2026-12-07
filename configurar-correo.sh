#!/usr/bin/env bash
# Elige o cambia el proveedor de correo de UN cliente (no toca sus datos).
#   ./configurar-correo.sh <cliente> <proveedor> <remitente> [usuario]
#
# Proveedores:
#   sendgrid  smtp.sendgrid.net:2525   (clave = API key "SG.xxx"; usuario fijo "apikey")
#   gmail     smtp.gmail.com:587       (usuario = la cuenta; clave = "contraseña de aplicación")
#   outlook   smtp.office365.com:587   (usuario = la cuenta)
#   custom    cualquier SMTP: exporta MAIL_HOST y, si hace falta, MAIL_PORT / MAIL_ENCRYPTION
#   log       no envía; solo escribe los correos en storage/logs (pruebas)
#
# La clave se pide en pantalla (no queda en el historial), o pásala con MAIL_PASSWORD=... en entorno.
# Ejemplos:
#   ./configurar-correo.sh panaderia sendgrid no-reply@panaderia.com
#   ./configurar-correo.sh panaderia gmail panaderia@gmail.com
#   MAIL_HOST=smtp.mailgun.org ./configurar-correo.sh panaderia custom no-reply@panaderia.com postmaster@mg.panaderia.com
set -euo pipefail
cd "$(dirname "$0")"

CLIENTE="${1:?Uso: $0 <cliente> <sendgrid|gmail|outlook|custom|log> <remitente> [usuario]}"
PROV="${2:?Falta el proveedor}"
FROM="${3:-}"
USUARIO="${4:-}"
ENVF="clientes/$CLIENTE.env"
[ -f "$ENVF" ] || { echo "No existe $ENVF (¿corriste new-client.sh?)"; exit 1; }

case "$PROV" in
  sendgrid) HOST=smtp.sendgrid.net;  PORT=2525; ENC=tls; MUSER=apikey ;;
  gmail)    HOST=smtp.gmail.com;     PORT=587;  ENC=tls; MUSER="${USUARIO:-$FROM}" ;;
  outlook)  HOST=smtp.office365.com; PORT=587;  ENC=tls; MUSER="${USUARIO:-$FROM}" ;;
  custom)   HOST="${MAIL_HOST:?Para custom exporta MAIL_HOST=...}"; PORT="${MAIL_PORT:-587}"; ENC="${MAIL_ENCRYPTION:-tls}"; MUSER="$USUARIO" ;;
  log)      ;;
  *) echo "Proveedor desconocido: $PROV"; exit 1 ;;
esac

setvar() {
  case "$2" in *"'"*) echo "El valor de $1 no puede contener comillas simples"; exit 1 ;; esac
  sed -i "/^$1=/d" "$ENVF"
  printf "%s='%s'\n" "$1" "$2" >> "$ENVF"
}
unsetvar() { sed -i "/^$1=/d" "$ENVF"; }

for v in MAIL_HOST MAIL_PORT MAIL_ENCRYPTION MAIL_USERNAME MAIL_PASSWORD SENDGRID_API_KEY COMPOSE_PROFILES; do unsetvar "$v"; done

if [ "$PROV" = log ]; then
  setvar MAIL_MAILER log
  echo ">> Correo en modo LOG: no se envía nada."
else
  [ -n "$FROM" ] || { echo "Falta el remitente (3er argumento)"; exit 1; }
  PASS="${MAIL_PASSWORD:-}"
  if [ -z "$PASS" ]; then read -r -s -p "Clave / API key de $PROV: " PASS; echo; fi
  [ -n "$PASS" ] || { echo "Sin clave no se puede configurar"; exit 1; }
  setvar MAIL_MAILER smtp
  setvar MAIL_HOST "$HOST"
  setvar MAIL_PORT "$PORT"
  setvar MAIL_ENCRYPTION "$ENC"
  setvar MAIL_USERNAME "$MUSER"
  setvar MAIL_PASSWORD "$PASS"
  setvar MAIL_FROM_ADDRESS "$FROM"
  echo ">> Correo de $CLIENTE: $PROV ($HOST:$PORT) remitente $FROM"
fi
chmod 600 "$ENVF"

docker compose -p "$CLIENTE" -f docker-compose.prod.yml --env-file "$ENVF" up -d api

echo ">> Listo. Para probar el envío:"
echo "   docker compose -p $CLIENTE exec api php artisan tinker --execute='Mail::raw(\"Prueba\", fn(\$m)=>\$m->to(\"destino@correo.com\")->subject(\"Prueba\")); echo \"enviado\";'"