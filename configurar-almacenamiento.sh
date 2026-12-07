#!/usr/bin/env bash
# Elige dónde guarda las fotos de recetas UN cliente.
#   ./configurar-almacenamiento.sh <cliente> local
#   ./configurar-almacenamiento.sh <cliente> s3 [aws|spaces|r2|b2|minio|custom]
#
#   local : en el servidor (volumen api_storage, se sirve en https://dominio/storage).
#           NOTA!: backup-clientes.sh solo respalda la base de datos, NO este volumen.
#   s3    : almacenamiento compatible con S3. Presets para el endpoint:
#             aws     -> región (ej. us-east-1), sin endpoint
#             spaces  -> DigitalOcean Spaces  (https://<region>.digitaloceanspaces.com)
#             r2      -> Cloudflare R2        (https://<cuenta>.r2.cloudflarestorage.com, región "auto")
#             b2      -> Backblaze B2         (https://s3.<region>.backblazeb2.com)
#             minio   -> MinIO propio         (path-style)
#             custom  -> pregunta el endpoint
#
# Datos (puedes pasarlos por entorno): AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY (no se muestra), AWS_BUCKET,
#   AWS_DEFAULT_REGION, AWS_ENDPOINT, AWS_URL (URL pública base de las fotos, opcional)
set -euo pipefail
cd "$(dirname "$0")"

CLIENTE="${1:?Uso: $0 <cliente> local | s3 [aws|spaces|r2|b2|minio|custom]}"
MODO="${2:?Uso: $0 <cliente> local | s3 [aws|spaces|r2|b2|minio|custom]}"
PROVEEDOR="${3:-aws}"
ENVF="clientes/$CLIENTE.env"
[ -f "$ENVF" ] || { echo "No existe $ENVF (¿corriste new-client.sh?)"; exit 1; }

ask()  { local v="${!1:-}"; if [ -z "$v" ]; then read -r -p "$2: " v; fi; printf -v "$1" '%s' "$v"; }
asks() { local v="${!1:-}"; if [ -z "$v" ]; then read -r -s -p "$2: " v; echo; fi; printf -v "$1" '%s' "$v"; }
setvar() { sed -i "/^$1=/d" "$ENVF"; printf "%s='%s'\n" "$1" "$2" >> "$ENVF"; }
chk() { case "$2" in *"'"*) echo "$1 no puede contener comillas simples"; exit 1 ;; esac; }

case "$MODO" in
  local)
    setvar RECIPES_DISK public
    ;;
  s3)
    ask  AWS_BUCKET            "Bucket / Space"
    ask  AWS_ACCESS_KEY_ID     "Access key"
    asks AWS_SECRET_ACCESS_KEY "Secret key"
    AWS_USE_PATH_STYLE_ENDPOINT=false
    S3_VISIBILITY=public
    case "$PROVEEDOR" in
      aws)    ask AWS_DEFAULT_REGION "Región (ej. us-east-1)"; AWS_ENDPOINT=""; S3_VISIBILITY=private
              echo ">> AWS: pon el bucket público de lectura con una política (las ACL vienen desactivadas) o usa AWS_URL con CloudFront." ;;
      spaces) ask AWS_DEFAULT_REGION "Región del Space (ej. nyc3, sfo3)"; AWS_ENDPOINT="https://${AWS_DEFAULT_REGION}.digitaloceanspaces.com" ;;
      r2)     ask R2_CUENTA "ID de cuenta de Cloudflare"; AWS_DEFAULT_REGION=auto; AWS_ENDPOINT="https://${R2_CUENTA}.r2.cloudflarestorage.com"; S3_VISIBILITY=private
              echo ">> R2: activa el acceso público del bucket (dominio r2.dev o propio) y pásalo como AWS_URL." ;;
      b2)     ask AWS_DEFAULT_REGION "Región (ej. us-west-004)"; AWS_ENDPOINT="https://s3.${AWS_DEFAULT_REGION}.backblazeb2.com" ;;
      minio)  ask AWS_ENDPOINT "Endpoint de MinIO (ej. https://minio.midominio.com)"; AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"; AWS_USE_PATH_STYLE_ENDPOINT=true ;;
      custom) ask AWS_ENDPOINT "Endpoint S3"; ask AWS_DEFAULT_REGION "Región"; ask AWS_USE_PATH_STYLE_ENDPOINT "¿Path-style? (true/false)" ;;
      *) echo "Proveedor desconocido: $PROVEEDOR"; exit 1 ;;
    esac
    AWS_URL="${AWS_URL:-}"
    if [ -z "$AWS_URL" ]; then read -r -p "URL pública base de las fotos (Enter = la del proveedor): " AWS_URL; fi
    for v in AWS_BUCKET AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_DEFAULT_REGION AWS_ENDPOINT AWS_URL; do chk "$v" "${!v:-}"; done
    [ -n "$AWS_BUCKET" ] && [ -n "$AWS_ACCESS_KEY_ID" ] && [ -n "$AWS_SECRET_ACCESS_KEY" ] || { echo "Faltan bucket o claves"; exit 1; }

    setvar RECIPES_DISK                  s3
    setvar AWS_BUCKET                    "$AWS_BUCKET"
    setvar AWS_ACCESS_KEY_ID             "$AWS_ACCESS_KEY_ID"
    setvar AWS_SECRET_ACCESS_KEY         "$AWS_SECRET_ACCESS_KEY"
    setvar AWS_DEFAULT_REGION            "$AWS_DEFAULT_REGION"
    setvar AWS_ENDPOINT                  "${AWS_ENDPOINT:-}"
    setvar AWS_URL                       "$AWS_URL"
    setvar AWS_USE_PATH_STYLE_ENDPOINT   "$AWS_USE_PATH_STYLE_ENDPOINT"
    setvar S3_VISIBILITY                 "$S3_VISIBILITY"
    ;;
  *) echo "Modo desconocido: $MODO (usa local o s3)"; exit 1 ;;
esac
chmod 600 "$ENVF"

echo ">> Recreando api y api-web..."
docker compose -p "$CLIENTE" -f docker-compose.prod.yml --env-file "$ENVF" up -d --build api api-web
echo ">> Listo. Sube una foto desde la app y comprueba que se vea."
