# recetario-infra

```
Internet → Proxy HTTPS (uno por servidor) ─┬→ <cliente>-front  (nginx + PWA Angular/Ionic)
                                           └→ <cliente>-api    (nginx → PHP-FPM Laravel → MariaDB, red privada)

Proxy HTTPS = Nginx + Certbot en servidor  |  Caddy en pruebas locales
```

- [Levantar en local](#levantar-en-local)
- [Levantar con dominio](#levantar-con-dominio)
- [Primer administrador](#primer-administrador)
- [Configurar los servicios](#configurar-los-servicios)
- [Operación](#operación)
- [Desarrollo](#desarrollo)
- [Bajar un cliente](#bajar-un-cliente)
- [Archivos](#archivos)

Requisitos: Docker con `docker compose`, `git` y `openssl`. En Windows, ejecuta los comandos desde Git Bash o WSL.

---

## Levantar en local

HTTPS local con **Caddy**, sin DNS ni certificados que configurar.

```bash
bash new-client.sh demo demo.localhost
```

Un dominio `*.localhost` (también `.local` o `.test`) ya activa Caddy y HTTPS local, así que ese comando basta. Abre `https://demo.localhost`.

Dos formas de obtener el código:

| Comando | Código que construye |
|---|---|
| `bash new-client.sh demo demo.localhost` | Lo **descarga de GitHub** según `repos.conf` (en `./repos`) |
| `LOCAL=1 bash new-client.sh demo demo.localhost` | **No descarga nada**: usa tus carpetas locales `./API-Recetario` y `./FRONT-Recetario` |

Si tus repos locales están en otro lado:
```bash
API_DIR=../API-Recetario FRONT_DIR=../FRONT-Recetario LOCAL=1 bash new-client.sh demo demo.localhost
```

Notas:
- Queda un `caddy-root.crt` en la raíz: instálalo como entidad de confianza si el navegador avisa del certificado.
- Para probar Nginx en local (certificado autofirmado): `PROXY=nginx bash new-client.sh demo demo.localhost`.
- Sin `RECAPTCHA_SITE_KEY` y `RECAPTCHA_SECRET`, el login y el registro fallan; pásalos como variables delante del comando.

## Levantar con dominio

Usa **Nginx + Certbot**: pide y renueva el certificado de Let's Encrypt automáticamente.

Antes de empezar:

- El dominio debe tener un registro **A** apuntando a la IP de la máquina.
- Los puertos **80 y 443** deben estar libres y abiertos a Internet (el 80 lo necesita Let's Encrypt). No publiques ningún otro.
- Ten a mano las claves de reCAPTCHA v3 del dominio (Site key y Secret).

```bash
export CLIENTE=acme               # solo minúsculas, números y guiones
export DOMINIO=acme.com           # solo el host, sin https://

git clone <url de este repo> recetario-infra && cd recetario-infra
RECAPTCHA_SITE_KEY=xxxx RECAPTCHA_SECRET=yyyy CERTBOT_EMAIL=admin@$DOMINIO \
  ./new-client.sh $CLIENTE $DOMINIO
```

- Descarga el API y el front según `repos.conf` (quedan en `./repos`).
- `CERTBOT_EMAIL` es opcional (avisos de Let's Encrypt).
- Si Certbot falla, casi siempre es el DNS o el puerto 80 cerrado. Corrige y repite el mismo comando.
- **Guarda copia de `clientes/$CLIENTE.env`**: tiene las contraseñas de la base de datos.

### Qué hace `new-client.sh` (en ambos casos)

1. Crea `clientes/$CLIENTE.env` con claves aleatorias (solo la primera vez).
2. Sincroniza los repos (omitido con `LOCAL=1`).
3. Levanta el proxy compartido y la red `proxy`.
4. Construye y levanta el stack: `docker compose -p $CLIENTE -f docker-compose.prod.yml --env-file clientes/$CLIENTE.env up -d --build`.
5. Crea los roles iniciales (sin ellos nadie puede registrarse).
6. Registra el dominio y su certificado en el proxy.

Volver a ejecutarlo con el mismo cliente **actualiza**: reconstruye con el código nuevo y conserva claves, certificado y datos.

Solo hay un proxy a la vez (Nginx o Caddy; ambos usan 80/443). Para cambiar de uno a otro: `docker compose -f proxy/docker-compose.yml --profile <el-actual> down`.

---

## Primer administrador

Los registros nuevos entran como usuario. Tras registrarse y activar la cuenta, sube el rol (1 = admin):

```bash
docker compose -p $CLIENTE exec api php artisan tinker --execute="App\Models\User::where('email','correo@cliente.com')->update(['rol_id'=>1]);"
```

---

## Configurar los servicios

Cada script edita `clientes/$CLIENTE.env` y reconstruye lo necesario:

```bash
# Correo (2FA y activación): sendgrid | gmail | outlook | custom | log
./configurar-correo.sh $CLIENTE sendgrid no-reply@$DOMINIO

# Tiempo real y push (Pusher Channels + Beams); lee variables o las pregunta
./configurar-pusher.sh $CLIENTE

# Fotos: local (volumen del API) o s3 (aws | spaces | r2 | b2 | minio | custom)
./configurar-almacenamiento.sh $CLIENTE local
./configurar-almacenamiento.sh $CLIENTE s3 spaces
```

- Mientras no se configuren, el correo solo se escribe en el log y Pusher queda desactivado.
- Cada cliente necesita su **propia** app de Pusher y su propia instancia de Beams; si se comparten, las notificaciones se cruzan.
- Las claves públicas del front se compilan dentro de la imagen, por eso `configurar-pusher.sh` reconstruye `front` y `api`.
- Con `local`, las fotos se sirven en `/storage` y **no** entran en el respaldo. Cambiar de destino no mueve las fotos ya subidas.
- Para probar correos sin enviarlos: perfil `mailtest` (Mailpit), bandeja en `http://localhost:8025`.

---

## Operación

```bash
docker compose -p $CLIENTE ps
docker compose -p $CLIENTE logs -f api
docker compose -p $CLIENTE exec api tail -n 100 storage/logs/laravel.log
```

El API usa OPcache sin revisar archivos: un cambio de código solo se ve al reconstruir (`./new-client.sh $CLIENTE $DOMINIO` ya lo hace).

### Versiones del código

`repos.conf` indica qué se despliega (no aplica con `LOCAL=1`):

```
API_REPO=https://github.com/Recetario-PWA/API-Recetario.git
API_REF=main
FRONT_REPO=https://github.com/Recetario-PWA/FRONT-Recetario.git
FRONT_REF=master
```

- `REF` puede ser rama, etiqueta o commit. Lo que no esté subido a GitHub no se despliega, y **los cambios locales dentro de `./repos` se descartan** en cada ejecución.
- Otra versión puntual: `API_REF_OVERRIDE=v1.2.0 FRONT_REF_OVERRIDE=v1.2.0 ./new-client.sh $CLIENTE $DOMINIO`.
- Es común a todos los clientes de la máquina.
- Repos privados: URLs SSH y una deploy key de solo lectura por repositorio.

### Respaldos

```bash
sudo ./backup-clientes.sh        # todas las bases, en /var/backups/recetario/<cliente> (14 días)

gunzip -c /var/backups/recetario/$CLIENTE/AAAA-MM-DD_HHMM.sql.gz | \
  docker compose -p $CLIENTE exec -T db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD"'
```

Se guardan en la misma máquina: copia esa carpeta a otro lugar.

---

## Desarrollo

Usa las claves de un cliente (Pusher, Beams, reCAPTCHA) tomadas de `clientes/<cliente>.env`:

```bash
export API_DIR=../API-Recetario FRONT_DIR=../FRONT-Recetario
./dev.sh $CLIENTE          # API en :8000, front en :4200
./dev.sh $CLIENTE down     # el resto de argumentos pasan a docker compose
```

- El front genera `src/environments/environment.docker.ts` (ignorado por git) a partir de `environment.ts`.
- La base de datos de desarrollo no cambia.
- Sin cliente (`./dev.sh` o `docker compose up --build`) usa el `.env` del API y `environment.ts`.

---

## Bajar un cliente

```bash
docker compose -p $CLIENTE down            # conserva los datos
docker compose -p $CLIENTE down -v         # BORRA la base de datos y los archivos (respalda antes)

# Quitar su ruta del proxy (Nginx, con dominio):
rm -f proxy/nginx/sites/$CLIENTE.conf
docker compose -f proxy/docker-compose.yml --profile nginx exec nginx nginx -s reload

# Quitar su ruta del proxy (Caddy, local):
rm -f proxy/sites/$CLIENTE.caddy
docker compose -f proxy/docker-compose.yml --profile caddy exec caddy caddy reload --config /etc/caddy/Caddyfile
```

---

## Archivos

| Archivo | Para qué sirve |
|---|---|
| `docker-compose.prod.yml` | Stack de un cliente (front, api-web, api, db) |
| `docker-compose.yml` | Stack de desarrollo |
| `proxy/` | Proxy compartido (Nginx + Certbot / Caddy); las rutas por cliente se generan solas |
| `new-client.sh` | Alta o actualización de un cliente |
| `configurar-correo.sh` / `configurar-pusher.sh` / `configurar-almacenamiento.sh` | Servicios del cliente |
| `backup-clientes.sh` | Respaldo de las bases |
| `sync-repos.sh` / `repos.conf` | Qué código y versión se construyen |
| `dev.sh` | Desarrollo con las claves de un cliente |
| `clientes/<cliente>.env` | Claves del cliente (no se sube a git) |
