#!/usr/bin/env bash
set -euo pipefail

# Pinned version; override with ADGUARD_VERSION=vX.Y.Z
VERSION="${ADGUARD_VERSION:-v1.0.2}"
DIR=/opt/AdGuardHome
BASE="https://github.com/AdguardTeam/AdGuardHome/releases/download/${VERSION}"
FILE="AdGuardHome_linux_amd64.tar.gz"

# The public IP is not reachable from inside the LAN (no NAT hairpin), so pin the
# Headscale control server to its LAN address. Replaces any previous entry.
: "${HEADSCALE_DOMAIN:?HEADSCALE_DOMAIN is not set (see .env.example)}"
: "${HEADSCALE_IP:?HEADSCALE_IP is not set (see .env.example)}"
: "${LAN_LXC_IP:?LAN_LXC_IP is not set in the inventory}"
ADGUARD_UI_BIND="${LAN_LXC_IP}:80"
ADGUARD_LAN_IP="$LAN_LXC_IP"
[[ "$ADGUARD_LAN_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || {
  echo "AdGuard UI requires an IPv4 LAN address: $ADGUARD_LAN_IP" >&2
  exit 1
}
export ADGUARD_UI_BIND ADGUARD_LAN_IP
sed -i "/[[:space:]]${HEADSCALE_DOMAIN}\$/d" /etc/hosts
echo "${HEADSCALE_IP} ${HEADSCALE_DOMAIN}" >> /etc/hosts

log() { echo "[$(date +%T)] $*"; }

apt-get update -qq
apt-get install -y -qq curl ca-certificates tar openssl

installed_version=""
if [ -x "$DIR/AdGuardHome" ]; then
  installed_version=$("$DIR/AdGuardHome" --version 2>&1 || true)
fi

if [[ "$installed_version" == *"$VERSION"* ]]; then
  log "AdGuard Home $VERSION already installed"
else
  log "Downloading AdGuard Home $VERSION"
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/$FILE" "$BASE/$FILE"
  curl -fsSL -o "$tmp/checksums.txt" "$BASE/checksums.txt"

  # checksums.txt may list files as "name" or "./name"; accept both
  expected=$(awk -v f="$FILE" '$2 == f || $2 == "./" f { print $1 }' "$tmp/checksums.txt")
  [ -n "$expected" ] || { echo "No checksum found for $FILE in checksums.txt" >&2; exit 1; }
  echo "$expected  $tmp/$FILE" | sha256sum -c -

  tar -xzf "$tmp/$FILE" -C "$tmp"
  mkdir -p "$DIR"
  systemctl stop AdGuardHome 2>/dev/null || true
  # Replace only the binary so config and data survive upgrades
  install -m 755 "$tmp/AdGuardHome/AdGuardHome" "$DIR/AdGuardHome"
fi

TLS_DIR="$DIR/tls"
TLS_CERT="$TLS_DIR/localhost.crt"
TLS_KEY="$TLS_DIR/localhost.key"
mkdir -p "$TLS_DIR"
if [[ ! -s "$TLS_CERT" || ! -s "$TLS_KEY" ]] \
  || ! openssl x509 -checkend 86400 -noout -in "$TLS_CERT" >/dev/null 2>&1 \
  || ! openssl x509 -noout -checkip "$ADGUARD_LAN_IP" -in "$TLS_CERT" >/dev/null 2>&1; then
  log "Generating a self-signed TLS certificate for $ADGUARD_LAN_IP"
  openssl req -x509 -nodes -newkey rsa:3072 -sha256 -days 825 \
    -keyout "$TLS_KEY" -out "$TLS_CERT" \
    -subj "/CN=localhost" \
    -addext "subjectAltName=DNS:localhost,IP:127.0.0.1,IP:$ADGUARD_LAN_IP"
  chmod 600 "$TLS_KEY"
fi

# "systemctl cat" succeeds only if the unit exists (no pipe, so no SIGPIPE issues)
if systemctl cat AdGuardHome.service &>/dev/null; then
  systemctl enable --now AdGuardHome
else
  log "Installing systemd service"
  "$DIR/AdGuardHome" -s install
fi

# --- Configuration: render the template and apply it only if it changed ---
SERVICE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE="$SERVICE_DIR/config/AdGuardHome.yaml.template"

if [ -f "$TEMPLATE" ]; then
    # Build the variable list from the placeholders used in the template itself
    vars=""
    while read -r v; do
      : "${!v:?$v is not set (declare it in .env.example and in the host .env)}"
      vars="$vars \${$v}"
    done < <(grep -oP '(?<=\$\{)[A-Z_][A-Z0-9_]*(?=\})' "$TEMPLATE" | sort -u)

    apt-get install -y -qq gettext-base
    rendered=$(mktemp)
    # Substitute only these variables so any other "$" in the YAML is left untouched
    envsubst "$vars" < "$TEMPLATE" > "$rendered"

  if cmp -s "$rendered" "$DIR/AdGuardHome.yaml"; then
    log "Configuration unchanged"
  else
    log "Applying configuration"
    systemctl stop AdGuardHome
    install -m 600 "$rendered" "$DIR/AdGuardHome.yaml"
    systemctl start AdGuardHome
  fi
  rm -f "$rendered"
else
  log "Warning: no config template at $TEMPLATE, AdGuard will start in setup wizard mode"
fi

# Free the apt package cache to keep the root filesystem small
apt-get clean

log "Done."
