#!/usr/bin/env bash
# Asigna Pusher Channels (tiempo real) y Pusher Beams (push) a UN cliente.
#   ./configurar-pusher.sh <cliente>
#
# IMPORTANTE: cada cliente necesita SU PROPIA app de Pusher Channels y SU PROPIA instancia de Beams.
# Los canales (App.Models.User.<id>, admin-channel) y los intereses de Beams (user-<id>) se repiten
# entre clientes; si comparten claves, las notificaciones de uno llegan al otro.
#
# Datos que se piden.
#   PUSHER_APP_ID, PUSHER_APP_KEY, PUSHER_APP_SECRET, PUSHER_APP_CLUSTER,
#   PUSHER_BEAMS_INSTANCE_ID, PUSHER_BEAMS_SECRET_KEY
set -euo pipefail
cd "$(dirname "$0")"

CLIENTE="${1:?Uso: $0 <cliente>}"
ENVF="clientes/$CLIENTE.env"
[ -f "$ENVF" ] || { echo "No existe $ENVF (¿corriste new-client.sh?)"; exit 1; }

ask()  { local v="${!1:-}"; if [ -z "$v" ]; then read -r -p "$2: " v; fi; printf -v "$1" '%s' "$v"; }
asks() { local v="${!1:-}"; if [ -z "$v" ]; then read -r -s -p "$2: " v; echo; fi; printf -v "$1" '%s' "$v"; }

echo "== Pusher Channels (dashboard.pusher.com -> Channels -> App Keys)"
ask  PUSHER_APP_ID         "app_id"
ask  PUSHER_APP_KEY        "key (pública)"
asks PUSHER_APP_SECRET     "secret"
ask  PUSHER_APP_CLUSTER    "cluster (ej. us2, mt1, eu)"
echo "== Pusher Beams (dashboard.pusher.com -> Beams -> Instance)"
ask  PUSHER_BEAMS_INSTANCE_ID "Instance ID"
asks PUSHER_BEAMS_SECRET_KEY  "Secret key de Beams"

for v in PUSHER_APP_ID PUSHER_APP_KEY PUSHER_APP_SECRET PUSHER_APP_CLUSTER PUSHER_BEAMS_INSTANCE_ID PUSHER_BEAMS_SECRET_KEY; do
  [ -n "${!v}" ] || { echo "Falta $v"; exit 1; }
  case "${!v}" in *"'"*) echo "$v no puede contener comillas simples"; exit 1 ;; esac
done

setvar() { sed -i "/^$1=/d" "$ENVF"; printf "%s='%s'\n" "$1" "$2" >> "$ENVF"; }
setvar BROADCAST_DRIVER           pusher
setvar PUSHER_APP_ID              "$PUSHER_APP_ID"
setvar PUSHER_APP_KEY             "$PUSHER_APP_KEY"
setvar PUSHER_APP_SECRET          "$PUSHER_APP_SECRET"
setvar PUSHER_APP_CLUSTER         "$PUSHER_APP_CLUSTER"
setvar PUSHER_BEAMS_INSTANCE_ID   "$PUSHER_BEAMS_INSTANCE_ID"
setvar PUSHER_BEAMS_SECRET_KEY    "$PUSHER_BEAMS_SECRET_KEY"
chmod 600 "$ENVF"

echo ">> Reconstruyendo front (la clave pública va compilada) y recreando la API..."
docker compose -p "$CLIENTE" -f docker-compose.prod.yml --env-file "$ENVF" up -d --build front api
echo ">> Listo. Recarga el navegador con Ctrl+F5 (y quita el Service Worker viejo si pruebas en local)."