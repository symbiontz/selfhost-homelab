
import getpass
import ipaddress
import os
import re
import shlex

from pyinfra import host
from pyinfra.facts.server import Command, Hostname, OsRelease, Which
from pyinfra.operations import apt, files, server, systemd

from services.lib.helper import required


headscale_domain = required("HEADSCALE_DOMAIN")
if len(headscale_domain) > 253 or any(
    not re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?", label)
    for label in headscale_domain.rstrip(".").split(".")
):
    raise ValueError("HEADSCALE_DOMAIN must be a valid DNS hostname")

headscale_port = int(os.environ.get("HEADSCALE_PORT", "8443"))
if not 1 <= headscale_port <= 65535:
    raise ValueError("HEADSCALE_PORT must be between 1 and 65535")
login_server = f"https://{headscale_domain}:{headscale_port}"

headscale_ip = os.environ.get("HEADSCALE_IP")
if headscale_ip:
    headscale_ip = str(ipaddress.ip_address(headscale_ip))
    domain_re = headscale_domain.replace(".", r"\.")
    files.line(
        name="Pin Headscale to its LAN address",
        path="/etc/hosts",
        line=rf"^[^#]*[[:space:]]{domain_re}$",
        replace=f"{headscale_ip} {headscale_domain}",
        ensure_newline=True,
    )

server.shell(
    name="Verify TUN device is available",
    commands=[
        """if [ ! -c /dev/net/tun ]; then
    echo '/dev/net/tun is missing: set TUN=1 in the inventory file and recreate the CT' >&2
    exit 1
fi"""
    ],
)

tailscale_binary = host.get_fact(Which, command="tailscale")
if not tailscale_binary:
    apt.update(name="Refresh apt package index", cache_time=3600)
    apt.packages(
        name="Install Tailscale repository prerequisites",
        packages=["ca-certificates", "curl", "gnupg"],
    )

    os_release = host.get_fact(OsRelease)
    distro = os_release.get("id")
    if distro not in ("debian", "ubuntu") or not os_release.get("version_codename"):
        raise ValueError("Tailscale installation requires Debian or Ubuntu with VERSION_CODENAME")
    codename = os_release["version_codename"]
    keyring = "/usr/share/keyrings/tailscale-archive-keyring.gpg"
    files.download(
        name="Install Tailscale repository signing key",
        src=f"https://pkgs.tailscale.com/stable/{distro}/{codename}.noarmor.gpg",
        dest=keyring,
        mode="644",
    )
    apt.repo(
        name="Configure the official Tailscale apt repository",
        src=(
            "deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] "
            f"https://pkgs.tailscale.com/stable/{distro} {codename} main"
        ),
        filename="tailscale",
    )

    tailscale_version = os.environ.get("TAILSCALE_VERSION", "")
    if tailscale_version and not re.fullmatch(r"[A-Za-z0-9.+:~_-]+", tailscale_version):
        raise ValueError("TAILSCALE_VERSION contains unsupported characters")
    package = f"tailscale={tailscale_version}" if tailscale_version else "tailscale"
    apt.packages(
        name="Install Tailscale",
        packages=[package],
        latest=not tailscale_version,
        allow_downgrades=bool(tailscale_version),
        update=True,
    )
    server.shell(name="Clean apt package cache", commands=["apt-get clean"])

systemd.service(
    name="Enable and start Tailscale daemon",
    service="tailscaled",
    running=True,
    enabled=True,
)

hostname = os.environ.get("TS_HOSTNAME") or host.get_fact(Hostname)
extra_args = shlex.split(os.environ.get("TS_EXTRA_ARGS", ""))
is_connected = (
    host.get_fact(
        Command,
        command=(
            "if tailscale status >/dev/null 2>&1; then "
            "printf connected; else printf disconnected; fi"
        ),
    )
    == "connected"
)
authkey = ""
if not is_connected:
    authkey = getpass.getpass(
        "Generate a one-time Headscale auth key and paste it here: "
    )
    if not authkey:
        raise ValueError("A Headscale auth key is required to join this node")

up_args = [
    "tailscale",
    "up",
    f"--login-server={login_server}",
    f"--hostname={hostname}",
    *extra_args,
]
if authkey:
    up_args.insert(3, f"--auth-key={authkey}")

server.shell(
    name="Verify tailscale net join",
    commands=[
        f"""set -eu
LOGIN_SERVER={shlex.quote(login_server)}
connected=0
for _ in $(seq 1 15); do
    if tailscale status >/dev/null 2>&1; then
        connected=1
        break
    fi
    sleep 1
done
if [ "$connected" = 1 ]; then
    echo "Already connected to $LOGIN_SERVER with IP $(tailscale ip -4)"
else
    {shlex.join(up_args) if authkey else "echo 'Node disconnected after status check; rerun deployment' >&2; exit 1"}
    echo "Connected with IP $(tailscale ip -4)"
fi
"""
    ],
)
