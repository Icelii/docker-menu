#!/usr/bin/env bash
# Respalda la base de datos de TODOS los clientes en /var/backups/recetario/<cliente>/
# Conserva 14 días. Prográmalo con cron (diario, 03:00).
# IMPORTANTE: esto queda en el MISMO servidor.
set -euo pipefail
cd "$(dirname "$0")"
DEST=/var/backups/recetario
DIAS=14

for envf in clientes/*.env; do
  [ -e "$envf" ] || continue
  c="$(basename "$envf" .env)"
  mkdir -p "$DEST/$c"
  out="$DEST/$c/$(date +%F_%H%M).sql.gz"
  if docker compose -p "$c" -f docker-compose.prod.yml --env-file "$envf" exec -T db \
      sh -c 'mariadb-dump -uroot -p"$MARIADB_ROOT_PASSWORD" --single-transaction --all-databases' \
      | gzip > "$out"; then
    echo "OK  $c -> $out"
  else
    echo "ERROR respaldando $c" >&2; rm -f "$out"
  fi
  find "$DEST/$c" -name '*.sql.gz' -mtime +"$DIAS" -delete
done
chmod -R go-rwx "$DEST"
