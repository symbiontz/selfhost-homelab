#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

NAME="${1:?usage: deploy.sh <inventory-name> <service>}"
SERVICE="${2:?usage: deploy.sh <inventory-name> <service>}"

REPO="$(cd "$(dirname "$0")/.." && pwd)"
ENVFILE="$REPO/inventory/$NAME.env"
SVC_DIR="$REPO/services/$SERVICE"

[ -f "$ENVFILE" ] || { echo "Inventory file not found: $ENVFILE" >&2; exit 1; }
[ -f "$SVC_DIR/install.sh" ] || { echo "Install script not found: $SVC_DIR/install.sh" >&2; exit 1; }

source "$ENVFILE"
: "${CT_ID:?CT_ID is not set in $ENVFILE}"
[ "$(pct status "$CT_ID")" = "status: running" ] || { echo "CT $CT_ID is not running" >&2; exit 1; }

# Load local secrets (not tracked by git)
if [ -f "$REPO/.env" ]; then
  set -a; source "$REPO/.env"; set +a
fi

# Interactive prompts need a terminal; check it before stdin is redirected below
interactive=0
[ -t 0 ] && interactive=1

# Forward only the variables the service declares in its .env.example
env_args=()
if [ -f "$SVC_DIR/.env.example" ]; then
  while IFS='=' read -r var _; do
    [[ "$var" =~ ^[A-Z][A-Z0-9_]*$ ]] || continue
    # One-time secrets (names ending in _AUTHKEY) are asked for when not already set
    if [[ "$var" == *_AUTHKEY && -z "${!var-}" && "$interactive" -eq 1 ]]; then
      read -rsp "$var for '$NAME' (leave empty if the node is already joined): " value < /dev/tty
      echo
      printf -v "$var" '%s' "$value"
    fi
    env_args+=("$var=${!var-}")
  done < "$SVC_DIR/.env.example"
fi

log "Deploying '$SERVICE' to CT $CT_ID"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tar -C "$SVC_DIR" -czf "$tmp/service.tar.gz" .
pct push "$CT_ID" "$tmp/service.tar.gz" /root/service.tar.gz
pct exec "$CT_ID" -- bash -c \
  'rm -rf /root/service && mkdir -p /root/service && tar -xzf /root/service.tar.gz -C /root/service && rm /root/service.tar.gz'
pct exec "$CT_ID" -- env "${env_args[@]}" bash /root/service/install.sh
