#!/usr/bin/env bash
set -euo pipefail

ENVFILE="${1:?usage: create-lxc.sh inventory/<ctname>.env}"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/lib.sh"
if [ -f "$REPO/.env" ]; then
    source "$REPO/.env"
fi
source "$ENVFILE"

: "${CT_ID:?CT_ID is not set in $ENVFILE}"
if pct status "$CT_ID" &>/dev/null; then
    log "CT $CT_ID already exists, nothing to do"
    exit 0
fi

SSH_KEYS_FILE="${SSH_KEYS_FILE:-$REPO/keys/authorized_keys}"
[[ "$SSH_KEYS_FILE" = /* ]] || SSH_KEYS_FILE="$REPO/$SSH_KEYS_FILE"
CT_IP="${CT_IP:-${IP:?CT_IP (or IP) is not set in $ENVFILE}}"

extra=()
if [ -f "$SSH_KEYS_FILE" ]; then
    extra+=(--ssh-public-keys "$SSH_KEYS_FILE")
else
    log "Warning: $SSH_KEYS_FILE not found, creating CT without SSH keys"
fi

log "Creando CT $CT_ID ($CT_HOSTNAME)"
pct create "$CT_ID" "$TEMPLATE" \
    --hostname "$CT_HOSTNAME" \
    --cores "$CORES" --memory "$MEMORY" \
    --rootfs "$STORAGE:$DISK" \
    --net0 "name=eth0,bridge=$BRIDGE,ip=$CT_IP,gw=$GW" \
    --nameserver "$LOCAL_DNS" \
    --unprivileged 1 --features nesting=1 \
    --onboot 1 \
    "${extra[@]}"

if [ "${TUN:-0}" = "1" ]; then
    log "Enabling TUN device passthrough"
    cat >> "/etc/pve/lxc/${CT_ID}.conf" <<'EOF'
lxc.cgroup2.devices.allow: c 10:200 rwm
lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file
EOF
fi

pct start "$CT_ID"
log "CT $CT_ID started"
