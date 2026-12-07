#!/usr/bin/env bash
# Descarga (o actualiza) el código del API y del front en ./repos/api y ./repos/front según repos.conf.
#   ./sync-repos.sh                 # usa los REF de repos.conf
#   API_REF_OVERRIDE=v1.2.0 FRONT_REF_OVERRIDE=v1.2.0 ./sync-repos.sh   # otra versión sin editar el archivo
# Los cambios locales dentro de ./repos se descartan: ese código se edita en su repositorio, no aquí.
set -euo pipefail
cd "$(dirname "$0")"

[ -f repos.conf ] || { echo "Falta repos.conf"; exit 1; }
. <(grep -E '^(API|FRONT)_(REPO|REF)=' repos.conf | tr -d '\r')

sync() {
  local dir="repos/$1" url="$2" ref="$3"
  [ -n "$url" ] && [ -n "$ref" ] || { echo "Falta URL o REF de $1 en repos.conf"; exit 1; }
  if [ ! -d "$dir/.git" ]; then
    mkdir -p repos
    git clone "$url" "$dir"
  fi
  git -C "$dir" remote set-url origin "$url"
  git -C "$dir" fetch --tags --prune origin
  if git -C "$dir" rev-parse --verify --quiet "origin/$ref" >/dev/null; then
    git -C "$dir" checkout -f -B "$ref" "origin/$ref"
  else
    git -C "$dir" checkout -f --detach "$ref"
  fi
  echo ">> $1: $(git -C "$dir" rev-parse --short HEAD) ($ref)"
}

sync api   "$API_REPO"   "${API_REF_OVERRIDE:-${API_REF}}"
sync front "$FRONT_REPO" "${FRONT_REF_OVERRIDE:-${FRONT_REF}}"
