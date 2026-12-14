#!/usr/bin/env bash
# Sets up the WireGuard gateway on a Debian 12 host: wg0, dnsmasq on the
# tunnel only, and the ufw rules. Safe to run more than once.
# Run from the repo root: sudo ./scripts/setup-gateway.sh
set -euo pipefail

WG_IF="${WG_IF:-wg0}"
WG_ADDR="${WG_ADDR:-10.8.0.1/24}"
WG_PORT="${WG_PORT:-51820}"
WG_CONF="/etc/wireguard/$WG_IF.conf"

if [ "$(id -u)" -ne 0 ]; then
    echo "[!] run as root (sudo)" >&2
    exit 1
fi
if [ ! -f config/dnsmasq/wg-gateway.conf ]; then
    echo "[!] run this from the repo root" >&2
    exit 1
fi

echo '[*] installing wireguard-tools and dnsmasq...'
apt-get install -y wireguard-tools dnsmasq >/dev/null

# the private key never leaves this file, so it's root-only
umask 077
mkdir -p /etc/wireguard
if [ -f "$WG_CONF" ]; then
    echo "[*] $WG_CONF already exists, keeping it (and its key)"
else
    echo "[*] creating $WG_CONF with a new server key..."
    {
        echo '[Interface]'
        echo "Address = $WG_ADDR"
        echo "ListenPort = $WG_PORT"
        echo "PrivateKey = $(wg genkey)"
    } > "$WG_CONF"
fi

echo '[*] installing the dnsmasq config...'
install -m 644 config/dnsmasq/wg-gateway.conf /etc/dnsmasq.d/wg-gateway.conf
dnsmasq --test

# ufw skips rules that already exist, so running this twice is fine
echo '[*] opening the wireguard port and dns on the tunnel only...'
ufw allow "$WG_PORT"/udp comment 'wireguard'
ufw allow in on "$WG_IF" to any port 53 comment 'dns, tunnel only'

echo '[*] starting wg-quick and dnsmasq...'
systemctl enable --now "wg-quick@$WG_IF"
systemctl restart dnsmasq

echo "[+] gateway is up, public key: $(wg show "$WG_IF" public-key)"
