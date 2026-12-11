#!/usr/bin/env bash
set -euo pipefail

# Pinned version; override with ADGUARD_VERSION=vX.Y.Z
VERSION="${ADGUARD_VERSION:-v1.0.2}"
DIR=/opt/AdGuardHome
BASE="https://github.com/AdguardTeam/AdGuardHome/releases/download/${VERSION}"
FILE="AdGuardHome_linux_amd64.tar.gz"

log() { echo "[$(date +%T)] $*"; }

apt-get update -qq
apt-get install -y -qq curl ca-certificates tar

if [ -x "$DIR/AdGuardHome" ] && "$DIR/AdGuardHome" --version | grep -q "$VERSION"; then
  log "AdGuard Home $VERSION already installed"
else
  log "Downloading AdGuard Home $VERSION"
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/$FILE" "$BASE/$FILE"
  curl -fsSL -o "$tmp/checksums.txt" "$BASE/checksums.txt"

  # Verify the download against the published checksum
  expected=$(awk -v f="$FILE" '$2 == f || $2 == "./" f { print $1 }' "$tmp/checksums.txt")
  [ -n "$expected" ] || { echo "No checksum found for $FILE in checksums.txt" >&2; exit 1; }
  echo "$expected  $tmp/$FILE" | sha256sum -c -

  tar -xzf "$tmp/$FILE" -C "$tmp"
  mkdir -p "$DIR"
  systemctl stop AdGuardHome 2>/dev/null || true
  # Replace only the binary so config and data survive upgrades
  install -m 755 "$tmp/AdGuardHome/AdGuardHome" "$DIR/AdGuardHome"
fi

if ! systemctl list-unit-files | grep -q '^AdGuardHome.service'; then
  log "Installing systemd service"
  "$DIR/AdGuardHome" -s install
else
  systemctl start AdGuardHome
fi

log "Done. Initial setup wizard at http://<CT-IP>:3000"
