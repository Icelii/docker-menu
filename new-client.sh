#!/usr/bin/env bash
# Alta o actualización de un cliente:
#   ./new-client.sh <cliente> <dominio>
#   ./new-client.sh panaderia panaderia.com              # servidor -> usa Nginx + Certbot (Let's Encrypt)
#   LOCAL=1 ./new-client.sh demo demo.localhost          # local    -> usa Caddy (HTTPS local automático)
#
# Selección de proxy inverso (variable PROXY opcional):
#   - Por defecto: "caddy" si LOCAL=1 o dominio *.localhost / localhost; "nginx" para dominios reales.
#   - Forzar uno:  PROXY=nginx ...  |  PROXY=caddy ...
#   - Email opcional para avisos de Let's Encrypt (con Nginx): CERTBOT_EMAIL=admin@dominio.com ...
#
# Volver a ejecutarlo con el mismo cliente lo ACTUALIZA (conserva claves y datos): sincroniza los
# repos del API y del front (repos.conf) y reconstruye. Con LOCAL=1 usa las carpetas locales sin descargar.
# Con correo desde el alta:
#   SENDGRID_API_KEY=SG.xxxx MAIL_FROM_ADDRESS=no-reply@panaderia.com ./new-client.sh panaderia panaderia.com
set -euo pipefail
cd "$(dirname "$0")"

CLIENTE="${1:?Uso: $0 <cliente> <dominio>}"
DOMINIO="${2:?Uso: $0 <cliente> <dominio>}"
[[ "$CLIENTE" =~ ^[a-z0-9-]+$ ]] || { echo "cliente: solo minusculas, numeros y guiones"; exit 1; }
[[ "$DOMINIO" =~ ^[a-zA-Z0-9.-]+$ ]] || { echo "dominio: escribe solo el host sin https:// (ej. panaderia.com)"; exit 1; }

ES_DOMINIO_LOCAL=0
if [[ "$DOMINIO" == "localhost" || "$DOMINIO" == *.localhost || "$DOMINIO" == *.local || "$DOMINIO" == *.test ]]; then
  ES_DOMINIO_LOCAL=1
fi

if [ -z "${PROXY:-}" ]; then
  if [ "${LOCAL:-0}" = "1" ] || [ "$ES_DOMINIO_LOCAL" = "1" ]; then
    PROXY=caddy
  else
    PROXY=nginx
  fi
fi
case "$PROXY" in
  nginx|caddy) ;;
  *) echo "PROXY inválido: '$PROXY' (usa PROXY=nginx o PROXY=caddy)"; exit 1 ;;
esac

OTRO_PROXY=$([ "$PROXY" = nginx ] && echo caddy || echo nginx)
if [ -n "$(docker compose -f proxy/docker-compose.yml --profile "$OTRO_PROXY" ps --status running -q "$OTRO_PROXY" 2>/dev/null)" ]; then
  echo ">> OJO: el proxy '$OTRO_PROXY' ya está ocupando los puertos 80/443."
  echo "   Para seguir usando '$OTRO_PROXY': PROXY=$OTRO_PROXY $0 $CLIENTE $DOMINIO"
  echo "   Para cambiar a '$PROXY', detén primero '$OTRO_PROXY':"
  echo "     docker compose -f proxy/docker-compose.yml --profile $OTRO_PROXY down"
  exit 1
fi

echo ">> Proxy seleccionado: $PROXY"
mkdir -p clientes proxy/sites proxy/nginx/sites
ENVF="clientes/$CLIENTE.env"

# 1) Variables del cliente (se generan una sola vez)
if [ ! -f "$ENVF" ]; then
  cat > "$ENVF" <<EOF
CLIENTE=$CLIENTE
DOMINIO=$DOMINIO
APP_KEY=base64:$(openssl rand -base64 32)
DB_DATABASE=recetario
DB_USERNAME=recetario
DB_PASSWORD=$(openssl rand -hex 16)
DB_ROOT_PASSWORD=$(openssl rand -hex 16)
MAIL_MAILER=${SENDGRID_API_KEY:+smtp}
MAIL_FROM_ADDRESS=${MAIL_FROM_ADDRESS:-}
MAIL_FROM_NAME=${MAIL_FROM_NAME:-$CLIENTE}
SENDGRID_API_KEY=${SENDGRID_API_KEY:-}
SESSION_DRIVER=file
RECAPTCHA_SITE_KEY=${RECAPTCHA_SITE_KEY:-}
RECAPTCHA_SECRET=${RECAPTCHA_SECRET:-}
EOF
  echo ">> Tiempo real y push: aún en modo log. Cada cliente necesita su propia app de Pusher y su propia instancia de Beams:"
  echo "   ./configurar-pusher.sh $CLIENTE"
  if [ -z "${RECAPTCHA_SECRET:-}" ]; then
    echo ">> OJO: sin RECAPTCHA_SECRET la API rechazará el reCAPTCHA (login/registro). Edita $ENVF"
  fi
  sed -i 's/^MAIL_MAILER=$/MAIL_MAILER=log/' "$ENVF"   # sin API key: los correos solo se escriben al log
  if [ -z "${SENDGRID_API_KEY:-}" ]; then
    echo ">> OJO: los correos (2FA, activación) NO se envían todavía. Elige el proveedor del cliente:"
    echo "   ./configurar-correo.sh $CLIENTE sendgrid|gmail|outlook|custom remitente@dominio.com"
  fi
  chmod 600 "$ENVF"
  echo ">> Creado $ENVF (guarda copia: contiene las claves del cliente)"
fi

# 1b) Código del API y del front (dos repositorios aparte, ver repos.conf).
#     LOCAL=1 usa las carpetas ./API-Recetario y ./FRONT-Recetario de este equipo (pruebas locales).
setenvvar() { sed -i "/^$1=/d" "$ENVF"; printf "%s=%s\n" "$1" "$2" >> "$ENVF"; }
if [ "${LOCAL:-0}" != "1" ] && [ -f repos.conf ]; then
  ./sync-repos.sh
  setenvvar API_DIR   ./repos/api
  setenvvar FRONT_DIR ./repos/front
else
  sed -i '/^API_DIR=/d;/^FRONT_DIR=/d' "$ENVF"   # compose usa ./API-Recetario y ./FRONT-Recetario
  echo ">> Usando las carpetas locales ${API_DIR:-./API-Recetario} y ${FRONT_DIR:-./FRONT-Recetario}"
fi

# 2) Levantar el proxy compartido (crea la red 'proxy' y abre 80/443)
docker compose -f proxy/docker-compose.yml --profile "$PROXY" up -d

# 3) Stack del cliente (front + api-web + api + db)
docker compose -p "$CLIENTE" -f docker-compose.prod.yml --env-file "$ENVF" up -d --build

# 3b) Roles iniciales (admin/guest/user). users.rol_id depende de ellos; sin esto NADIE puede registrarse.
#     Solo RolSeeder, nunca db:seed (UserSeeder trae usuarios reales). Es idempotente.
echo ">> Esperando a la base de datos para crear los roles..."
for i in $(seq 1 40); do
  if out=$(docker compose -p "$CLIENTE" -f docker-compose.prod.yml --env-file "$ENVF" exec -T api \
      php artisan tinker --execute="if (DB::table('rols')->count() === 0) { (new Database\\Seeders\\RolSeeder)->run(); echo 'roles creados'; } else { echo 'roles ya existen'; }" 2>/dev/null); then
    echo ">> $out"; break
  fi
  [ "$i" = 40 ] && echo ">> No pude crear los roles; corre a mano: docker compose -p $CLIENTE exec api php artisan db:seed --class=RolSeeder --force"
  sleep 3
done

# 4) Registrar la ruta y el certificado SSL en el proxy elegido
if [ "$PROXY" = "caddy" ]; then
  cat > "proxy/sites/$CLIENTE.caddy" <<EOF
$DOMINIO {
	handle /api/* {
		reverse_proxy $CLIENTE-api:80
	}
	handle /sanctum/* {
		reverse_proxy $CLIENTE-api:80
	}
	handle /storage/* {
		reverse_proxy $CLIENTE-api:80
	}
	handle {
		reverse_proxy $CLIENTE-front:80
	}
}
EOF
  docker compose -f proxy/docker-compose.yml --profile caddy exec -T caddy caddy reload --config /etc/caddy/Caddyfile
  if [ "$ES_DOMINIO_LOCAL" = "1" ]; then
    docker compose -f proxy/docker-compose.yml --profile caddy cp caddy:/data/caddy/pki/authorities/local/root.crt ./caddy-root.crt >/dev/null 2>&1 || true
  fi
else
  # Nginx + Certbot: obtener certificado antes de activar el bloque 443 para no romper nginx -s reload
  if ! docker compose -f proxy/docker-compose.yml --profile nginx exec -T certbot \
      test -f "/etc/letsencrypt/live/$DOMINIO/fullchain.pem"; then
    if [ "$ES_DOMINIO_LOCAL" = "1" ]; then
      echo ">> Dominio local con Nginx: generando certificado autofirmado para $DOMINIO..."
      TMPDIR_CERT="$(mktemp -d)"
      trap 'rm -rf "$TMPDIR_CERT"' EXIT
      (umask 077 && openssl req -x509 -nodes -newkey rsa:2048 -days 365 \
        -subj "/CN=$DOMINIO" -addext "subjectAltName=DNS:$DOMINIO" \
        -keyout "$TMPDIR_CERT/privkey.pem" -out "$TMPDIR_CERT/fullchain.pem" 2>/dev/null \
      || openssl req -x509 -nodes -newkey rsa:2048 -days 365 \
        -subj "/CN=$DOMINIO" \
        -keyout "$TMPDIR_CERT/privkey.pem" -out "$TMPDIR_CERT/fullchain.pem" 2>/dev/null)
      docker compose -f proxy/docker-compose.yml --profile nginx exec -T certbot \
        mkdir -p "/etc/letsencrypt/live/$DOMINIO"
      docker compose -f proxy/docker-compose.yml --profile nginx exec -T certbot \
        sh -c "cat > '/etc/letsencrypt/live/$DOMINIO/privkey.pem'" < "$TMPDIR_CERT/privkey.pem"
      docker compose -f proxy/docker-compose.yml --profile nginx exec -T certbot \
        sh -c "cat > '/etc/letsencrypt/live/$DOMINIO/fullchain.pem'" < "$TMPDIR_CERT/fullchain.pem"
      rm -rf "$TMPDIR_CERT"
      trap - EXIT
    else
      echo ">> Solicitando certificado SSL (Let's Encrypt) para $DOMINIO..."
      if [ -n "${CERTBOT_EMAIL:-}" ]; then
        EMAIL_ARGS=(--email "$CERTBOT_EMAIL" --no-eff-email)
      else
        EMAIL_ARGS=(--register-unsafely-without-email)
      fi
      if ! docker compose -f proxy/docker-compose.yml --profile nginx exec -T certbot \
          certbot certonly --webroot -w /var/www/certbot \
          -d "$DOMINIO" --non-interactive --agree-tos "${EMAIL_ARGS[@]}"; then
        echo ">> ERROR: Certbot no pudo emitir el certificado para $DOMINIO."
        echo "   Verifica que el registro DNS A de $DOMINIO apunte a este servidor y que el puerto 80 esté abierto,"
        echo "   y vuelve a ejecutar: $0 $CLIENTE $DOMINIO"
        exit 1
      fi
    fi
  fi

  cat > "proxy/nginx/sites/$CLIENTE.conf" <<EOF
server {
    listen 443 ssl;
    http2 on;
    server_name $DOMINIO;

    ssl_certificate     /etc/letsencrypt/live/$DOMINIO/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOMINIO/privkey.pem;

    location ^~ /api/ {
        set \$upstream_api $CLIENTE-api:80;
        proxy_pass http://\$upstream_api;
    }

    location ^~ /sanctum/ {
        set \$upstream_api $CLIENTE-api:80;
        proxy_pass http://\$upstream_api;
    }

    location ^~ /storage/ {
        set \$upstream_api $CLIENTE-api:80;
        proxy_pass http://\$upstream_api;
    }

    location / {
        set \$upstream_front $CLIENTE-front:80;
        proxy_pass http://\$upstream_front;
    }
}
EOF
  docker compose -f proxy/docker-compose.yml --profile nginx exec -T nginx nginx -t
  docker compose -f proxy/docker-compose.yml --profile nginx exec -T nginx nginx -s reload
fi

if [ "$ES_DOMINIO_LOCAL" = "1" ]; then
  echo ">> Listo (modo local con $PROXY): https://$DOMINIO"
else
  echo ">> Listo (proxy $PROXY): https://$DOMINIO  (el DNS de $DOMINIO debe apuntar a este servidor)"
fi
