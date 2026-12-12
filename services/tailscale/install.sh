#!/usr/bin/env bash
set -euo pipefail

log() { echo "[$(date +%T)] $*"; }

: "${HEADSCALE_DOMAIN:?HEADSCALE_DOMAIN is not set (see .env.example)}"
HEADSCALE_PORT="${HEADSCALE_PORT:-8443}"
LOGIN_SERVER="https://${HEADSCALE_DOMAIN}:${HEADSCALE_PORT}"
TS_HOSTNAME="${TS_HOSTNAME:-$(hostname)}"
TS_EXTRA_ARGS="${TS_EXTRA_ARGS:-}"
TAILSCALE_VERSION="${TAILSCALE_VERSION:-}"    # empty = latest from the repository

[ -c /dev/net/tun ] || {
  echo "/dev/net/tun is missing: set TUN=1 in the inventory file and recreate the CT" >&2
  exit 1
}

# Optional: pin the control server to its LAN address. Needed on networks where the
# router does not support NAT hairpin (the public IP is unreachable from the LAN).
if [ -n "${HEADSCALE_IP:-}" ]; then
  sed -i "/[[:space:]]${HEADSCALE_DOMAIN}\$/d" /etc/hosts
  echo "${HEADSCALE_IP} ${HEADSCALE_DOMAIN}" >> /etc/hosts
fi

apt-get update -qq
apt-get install -y -qq curl ca-certificates gnupg

# Official Tailscale apt repository for this Debian release
. /etc/os-release
KEYRING=/usr/share/keyrings/tailscale-archive-keyring.gpg
if [ ! -f "$KEYRING" ]; then
  curl -fsSL "https://pkgs.tailscale.com/stable/debian/${VERSION_CODENAME}.noarmor.gpg" -o "$KEYRING"
  curl -fsSL "https://pkgs.tailscale.com/stable/debian/${VERSION_CODENAME}.tailscale-keyring.list" \
    -o /etc/apt/sources.list.d/tailscale.list
  apt-get update -qq
fi
apt-get install -y -qq "tailscale${TAILSCALE_VERSION:+=$TAILSCALE_VERSION}"
systemctl enable --now tailscaled

# "tailscale status" exits 0 only when the node is connected; give the daemon time to start
connected() { tailscale status >/dev/null 2>&1; }
for _ in $(seq 1 15); do connected && break; sleep 1; done

if connected; then
  log "Already connected to $LOGIN_SERVER with IP $(tailscale ip -4)"
else
  : "${TAILSCALE_AUTHKEY:?TAILSCALE_AUTHKEY is empty: run the deploy from a terminal to be prompted, or export it}"
  log "Joining $LOGIN_SERVER as $TS_HOSTNAME"
  # Word splitting of TS_EXTRA_ARGS is intended (e.g. "--accept-dns=false --advertise-exit-node")
  # shellcheck disable=SC2086
  tailscale up --login-server="$LOGIN_SERVER" --authkey="$TAILSCALE_AUTHKEY" \
    --hostname="$TS_HOSTNAME" $TS_EXTRA_ARGS
  log "Connected with IP $(tailscale ip -4)"
fi
