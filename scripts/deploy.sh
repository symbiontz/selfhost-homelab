#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

NAME="${1:?usage: deploy.sh <inventory-name> <service>}"
SERVICE="${2:?usage: deploy.sh <inventory-name> <service>}"

REPO="$(cd "$(dirname "$0")/.." && pwd)"
ENVFILE="$REPO/inventory/$NAME.env"
SVC_DIR="$REPO/services/$SERVICE"
ALLOWED_VARS_FILE="$SVC_DIR/allowed_vars"

[ -f "$ENVFILE" ] || { echo "Inventory file not found: $ENVFILE" >&2; exit 1; }
[ -f "$SVC_DIR/install.sh" ] || { echo "Install script not found: $SVC_DIR/install.sh" >&2; exit 1; }
[ -f "$ALLOWED_VARS_FILE" ] || { echo "Service variable list not found: $ALLOWED_VARS_FILE" >&2; exit 1; }

# Load shared settings first; inventory values override them.
if [ -f "$REPO/.env" ]; then
  source "$REPO/.env"
fi
source "$ENVFILE"
: "${CT_ID:?CT_ID is not set in $ENVFILE}"
[ "$(pct status "$CT_ID")" = "status: running" ] || { echo "CT $CT_ID is not running" >&2; exit 1; }

unset TAILSCALE_AUTHKEY

# Interactive prompts need a terminal; check it before stdin is redirected below
interactive=0
[ -t 0 ] && interactive=1

# Forward only variables listed for this service.
env_args=()
while IFS= read -r var; do
  [[ "$var" =~ ^[A-Z][A-Z0-9_]*$ ]] || continue
  [[ "$var" == "TAILSCALE_AUTHKEY" ]] && continue
  env_args+=("$var=${!var-}")
done < "$ALLOWED_VARS_FILE"
authkey_value=""
log "Deploying '$SERVICE' to CT $CT_ID"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

run_remote_install() {
  local include_authkey=0
  if [[ "${1:-}" == "--include-authkey" ]]; then
    include_authkey=1
    shift
  fi
  local install_args=("$@")
  if [[ "$include_authkey" -eq 1 ]]; then
    install_args+=("TAILSCALE_AUTHKEY=$authkey_value")
  fi
  pct exec "$CT_ID" -- env "${install_args[@]}" bash /root/service/install.sh
}

tar -C "$SVC_DIR" -czf "$tmp/service.tar.gz" .
pct push "$CT_ID" "$tmp/service.tar.gz" /root/service.tar.gz
pct exec "$CT_ID" -- bash -c \
  'rm -rf /root/service && mkdir -p /root/service && tar -xzf /root/service.tar.gz -C /root/service && rm /root/service.tar.gz'

if [[ "$SERVICE" == "tailscale" ]]; then
  run_remote_install "${env_args[@]}" TAILSCALE_INSTALL_ONLY=1
  if ! pct exec "$CT_ID" -- tailscale status >/dev/null 2>&1; then
    [[ "$interactive" -eq 1 && -r /dev/tty ]] || {
      echo "An interactive terminal is required to join Headscale with a fresh one-time auth key." >&2
      exit 1
    }
    read -rsp "Fresh one-time Headscale auth key for '$NAME' (expires in one hour): " authkey_value < /dev/tty
    echo
    [[ -n "$authkey_value" ]] || {
      echo "No Headscale auth key provided; Tailscale is installed but not joined." >&2
      exit 1
    }
    run_remote_install --include-authkey "${env_args[@]}" TAILSCALE_JOIN_ONLY=1
  fi
else
  run_remote_install "${env_args[@]}"
fi
