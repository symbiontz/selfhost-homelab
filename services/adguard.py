import ipaddress
import os
import re
import shlex
from pathlib import Path

from pyinfra.operations import apt, files, server, systemd
from services.lib.helper import required



version = os.environ.get("ADGUARD_VERSION", "v1.0.2")
if not re.fullmatch(r"v?\d+\.\d+\.\d+", version):
    raise ValueError("ADGUARD_VERSION must be a release tag such as v1.0.2")

headscale_domain = required("HEADSCALE_DOMAIN")
if len(headscale_domain) > 253 or any(
    not re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?", label)
    for label in headscale_domain.rstrip(".").split(".")
):
    raise ValueError("HEADSCALE_DOMAIN must be a valid DNS hostname")

headscale_ip = str(ipaddress.ip_address(required("HEADSCALE_IP")))
lan_ip = str(ipaddress.ip_address(required("IP")))
if ipaddress.ip_address(lan_ip).version != 4:
    raise ValueError("IP must be an IPv4 address for the AdGuard UI")

adguard_user = required("ADGUARD_USER")
adguard_password_hash = required("ADGUARD_PASSWORD_HASH")
adguard_ui_bind = f"{lan_ip}:80"

install_dir = "/opt/AdGuardHome"
template_path = Path(__file__).parent / "adguard/config/AdGuardHome.yaml.j2"
config_path = f"{install_dir}/AdGuardHome.yaml"

apt.update(name="Refresh apt package index", cache_time=3600)
apt.packages(
    name="Install AdGuard Home prerequisites",
    packages=["ca-certificates", "curl", "openssl", "tar"],
)

files.directory(name="Create AdGuard Home directory", path=install_dir)
files.directory(
    name="Create AdGuard Home TLS directory",
    path=f"{install_dir}/tls",
)

quoted_version = shlex.quote(version)
server.shell(
    name=f"Install AdGuard Home {version} with checksum verification",
    commands=[
        f"""set -eu
VERSION={quoted_version}
DIR={shlex.quote(install_dir)}
FILE=AdGuardHome_linux_amd64.tar.gz
BASE="https://github.com/AdguardTeam/AdGuardHome/releases/download/$VERSION"
if [ -x "$DIR/AdGuardHome" ]; then
    installed_version=$("$DIR/AdGuardHome" --version 2>&1 || true)
    if [ "${{installed_version##* }}" = "$VERSION" ]; then exit 0; fi
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/$FILE" "$BASE/$FILE"
curl -fsSL -o "$tmp/checksums.txt" "$BASE/checksums.txt"
expected=$(awk -v f="$FILE" '$2 == f || $2 == "./" f {{ print $1 }}' "$tmp/checksums.txt")
[ -n "$expected" ] || {{ echo "No checksum found for $FILE in checksums.txt" >&2; exit 1; }}
printf '%s  %s\\n' "$expected" "$tmp/$FILE" | sha256sum -c -
tar -xzf "$tmp/$FILE" -C "$tmp"
systemctl stop AdGuardHome.service 2>/dev/null || true
install -m 755 "$tmp/AdGuardHome/AdGuardHome" "$DIR/AdGuardHome"
"""
    ],
)

server.shell(
    name=f"Ensure TLS certificate covers {lan_ip}",
    commands=[
        f"""set -eu
TLS_DIR={shlex.quote(f"{install_dir}/tls")}
TLS_CERT="$TLS_DIR/localhost.crt"
TLS_KEY="$TLS_DIR/localhost.key"
LAN_IP={shlex.quote(lan_ip)}
if [ ! -s "$TLS_CERT" ] || [ ! -s "$TLS_KEY" ] \\
    || ! openssl x509 -checkend 86400 -noout -in "$TLS_CERT" >/dev/null 2>&1 \\
    || ! openssl x509 -noout -checkip "$LAN_IP" -in "$TLS_CERT" >/dev/null 2>&1; then
    openssl req -x509 -nodes -newkey rsa:3072 -sha256 -days 825 \\
        -keyout "$TLS_KEY" -out "$TLS_CERT" \\
        -subj '/CN=localhost' \\
        -addext "subjectAltName=DNS:localhost,IP:127.0.0.1,IP:$LAN_IP"
    chmod 600 "$TLS_KEY"
fi
"""
    ],
)

domain_re = headscale_domain.replace(".", r"\.")
files.line(
    name="Ensure Headscale hosts entry",
    path="/etc/hosts",
    line=rf"^[^#]*[[:space:]]{domain_re}$",
    replace=f"{headscale_ip} {headscale_domain}",
    ensure_newline=True,
)

server.shell(
    name="Install the AdGuard Home systemd service if missing",
    commands=[
        f"""set -eu
DIR={shlex.quote(install_dir)}
if ! systemctl cat AdGuardHome.service >/dev/null 2>&1; then
    "$DIR/AdGuardHome" -s install
fi
"""
    ],
)

config = files.template(
    name="Render AdGuard Home configuration",
    src=str(template_path),
    dest=config_path,
    mode="600",
    ADGUARD_UI_BIND=adguard_ui_bind,
    ADGUARD_LAN_IP=lan_ip,
    ADGUARD_USER=adguard_user,
    ADGUARD_PASSWORD_HASH=adguard_password_hash,
    HEADSCALE_DOMAIN=headscale_domain,
    HEADSCALE_IP=headscale_ip,
)

systemd.service(
    name="Ensure AdGuard Home is enabled and running",
    service="AdGuardHome",
    running=True,
    enabled=True,
)

systemd.service(
    name="Restart AdGuard Home after config changes",
    service="AdGuardHome",
    restarted=True,
    _if=config.did_change,
)
