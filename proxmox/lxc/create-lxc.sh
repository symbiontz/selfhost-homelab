#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib.sh"

ENVFILE="${1:?usage: create-lxc.sh inventory/<ctname>.env}"
source "$ENVFILE"

if pct status "$CT_ID" &>/dev/null; then
  log "CT $CT_ID already exists, nothing to do"
  exit 0
fi

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
SSH_KEYS_FILE="${SSH_KEYS_FILE:-$REPO/keys/authorized_keys}"

extra=()
if [ -f "$SSH_KEYS_FILE" ]; then
  extra+=(--ssh-public-keys "$SSH_KEYS_FILE")
else
  log "Warning: $SSH_KEYS_FILE not found, creating CT without SSH keys"
fi

log "Creando CT $CT_ID ($CT_HOSTNAME)"
pct create "$CT_ID" "$TEMPLATE" \
  --hostname "$HOSTNAME" \
  --cores "$CORES" --memory "$MEMORY" \
  --rootfs "$STORAGE:$DISK" \
  --net0 "name=eth0,bridge=$BRIDGE,ip=$IP,gw=$GW" \
  --nameserver "$DNS" \
  --unprivileged 1 --features nesting=1 \
  --onboot 1 \
  "${extra[@]}"

pct start "$CT_ID"
log "CT $CT_ID started"
