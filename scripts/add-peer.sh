#!/usr/bin/env bash
# Adds a WireGuard client and writes its config to /etc/wireguard/peers/<name>.conf
# usage: sudo ./scripts/add-peer.sh <name> <tunnel-ip> <endpoint-host>
#   e.g. sudo ./scripts/add-peer.sh macbook 10.8.0.2 192.168.64.23
set -euo pipefail

NAME="${1:?usage: add-peer.sh <name> <tunnel-ip> <endpoint-host>}"
PEER_IP="${2:?usage: add-peer.sh <name> <tunnel-ip> <endpoint-host>}"
ENDPOINT="${3:?usage: add-peer.sh <name> <tunnel-ip> <endpoint-host>}"

WG_IF="${WG_IF:-wg0}"
WG_PORT="${WG_PORT:-51820}"
GATEWAY_IP="${GATEWAY_IP:-10.8.0.1}"
TUNNEL_NET="${TUNNEL_NET:-10.8.0.0/24}"
WG_CONF="/etc/wireguard/$WG_IF.conf"
PEERS_DIR="/etc/wireguard/peers"

if [ "$(id -u)" -ne 0 ]; then
    echo "[!] run as root (sudo)" >&2
    exit 1
fi
if ! [[ "$NAME" =~ ^[A-Za-z0-9_-]+$ ]]; then
    echo "[!] peer name can only have letters, numbers, - and _" >&2
    exit 1
fi
if grep -q "^# peer: $NAME\$" "$WG_CONF"; then
    echo "[!] there is already a peer called $NAME" >&2
    exit 1
fi
if grep -q "^AllowedIPs = $PEER_IP/32\$" "$WG_CONF"; then
    echo "[!] $PEER_IP is already used by another peer" >&2
    exit 1
fi

umask 077
mkdir -p "$PEERS_DIR"

# keys for the client are generated here, so its config file holds its
# private key: hand it over and then delete it from the gateway
priv="$(wg genkey)"
pub="$(printf '%s' "$priv" | wg pubkey)"
psk="$(wg genpsk)"
server_pub="$(wg show "$WG_IF" public-key)"

# saved in the config file so the peer survives a restart...
{
    echo ""
    echo "# peer: $NAME"
    echo "[Peer]"
    echo "PublicKey = $pub"
    echo "PresharedKey = $psk"
    echo "AllowedIPs = $PEER_IP/32"
} >> "$WG_CONF"

# ...and added to the running interface so it works right away
wg set "$WG_IF" peer "$pub" preshared-key <(printf '%s' "$psk") allowed-ips "$PEER_IP/32"

# split tunnel: only the tunnel subnet goes through wg, the rest of the
# client's traffic goes out normally. DNS points at dnsmasq on the gateway.
{
    echo "[Interface]"
    echo "PrivateKey = $priv"
    echo "Address = $PEER_IP/32"
    echo "DNS = $GATEWAY_IP"
    echo ""
    echo "[Peer]"
    echo "PublicKey = $server_pub"
    echo "PresharedKey = $psk"
    echo "Endpoint = $ENDPOINT:$WG_PORT"
    echo "AllowedIPs = $TUNNEL_NET"
    echo "PersistentKeepalive = 25"
} > "$PEERS_DIR/$NAME.conf"

echo "[+] peer $NAME added with $PEER_IP, client config: $PEERS_DIR/$NAME.conf"
