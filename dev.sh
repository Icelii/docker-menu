#!/usr/bin/env bash
# Desarrollo local usando los datos de un cliente (Pusher, Beams, reCAPTCHA) de clientes/<cliente>.env:
#   ./dev.sh demo            # equivale a docker compose up --build con esas claves
#   ./dev.sh demo down       # cualquier otro argumento se pasa a docker compose
set -euo pipefail
cd "$(dirname "$0")"

CLIENTE="${1:-}"
[ $# -gt 0 ] && shift || true

if [ -z "$CLIENTE" ]; then
  exec docker compose up --build
fi

ENVF="clientes/$CLIENTE.env"
[ -f "$ENVF" ] || { echo "No existe $ENVF (crea el cliente con new-client.sh o copia su .env)"; exit 1; }

DEVENV=".dev.env"
grep -E '^(BROADCAST_DRIVER|PUSHER_APP_ID|PUSHER_APP_KEY|PUSHER_APP_SECRET|PUSHER_APP_CLUSTER|PUSHER_BEAMS_INSTANCE_ID|PUSHER_BEAMS_SECRET_KEY|RECAPTCHA_SITE_KEY|RECAPTCHA_SECRET)=' "$ENVF" | tr -d '\r' > "$DEVENV" || true
chmod 600 "$DEVENV"

echo ">> Desarrollo con los datos de '$CLIENTE' (Pusher/Beams/reCAPTCHA de $ENVF)"
if [ $# -eq 0 ]; then
  exec docker compose --env-file "$DEVENV" up --build
else
  exec docker compose --env-file "$DEVENV" "$@"
fi
