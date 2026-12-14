# wireguard-dns-gateway

[![ci](https://github.com/carolina-queiros/wireguard-dns-gateway/actions/workflows/ci.yml/badge.svg)](https://github.com/carolina-queiros/wireguard-dns-gateway/actions/workflows/ci.yml)

A WireGuard gateway for my homelab with its own DNS for internal names. Clients connect to the gateway, get an address in `10.8.0.0/24` and can resolve `*.lab.internal`. The DNS server only answers inside the tunnel, so from the normal network there's nothing listening on port 53.

It's a plain WireGuard setup (`wg-quick` + `dnsmasq` + `ufw`) on Debian 12, with two small scripts: one sets up the gateway and one adds clients.

## What's in here

~~~
scripts/setup-gateway.sh         installs wireguard-tools and dnsmasq, creates wg0, opens the firewall, starts everything
scripts/add-peer.sh              adds a client and writes its config file
config/dnsmasq/wg-gateway.conf   dnsmasq config: tunnel only, internal zone, upstream resolvers
~~~

**`setup-gateway.sh`** (run once, safe to run again):

- creates `/etc/wireguard/wg0.conf` with a new server key, root-only, and keeps the existing one if it's already there
- gives the gateway `10.8.0.1/24` and listens on `51820/udp`
- installs the dnsmasq config and checks it with `dnsmasq --test`
- ufw: allows `51820/udp`, and port 53 only on `wg0`
- enables `wg-quick@wg0` so the tunnel comes back after a reboot

**`add-peer.sh <name> <tunnel-ip> <endpoint>`**:

- refuses duplicate names, duplicate IPs and names with odd characters
- generates the client keys plus a preshared key
- adds the peer to `wg0.conf` and to the running interface, so it works without a restart
- writes the client config to `/etc/wireguard/peers/<name>.conf` (root-only). It holds the client's private key, so you copy it to the client and delete it from the gateway
- the client config is a split tunnel: only `10.8.0.0/24` goes through WireGuard, the rest of the client's traffic goes out normally

**dnsmasq:**

- listens on `wg0` (and localhost) only, with `bind-dynamic` so it doesn't matter whether wg0 or dnsmasq starts first
- `lab.internal` is a local zone: the listed names are answered here, anything else in it gets NXDOMAIN and is never sent upstream
- other names are forwarded to Quad9 and Cloudflare
- every query is logged to the journal, which helped a lot while testing

## How I tested it

The gateway is the same Debian 12 VM in UTM I used for my other homelab projects. The client is my MacBook, connecting from the Terminal with `wg-quick` (see below why not the app).

Gateway set up:

![gateway setup](docs/screenshots/01-gateway-setup.png)

Client added. dnsmasq only listens on `127.0.0.1`, `10.8.0.1` and `::1`, not on the VM's LAN address:

![peer added](docs/screenshots/02-peer-added.png)

Tunnel up from the Mac, with a handshake and the gateway answering pings over `10.8.0.1`:

![tunnel up](docs/screenshots/03-tunnel-up.png)

DNS through the tunnel: internal names resolve, an unknown internal name gets NXDOMAIN, and normal names still work:

![dns through the tunnel](docs/screenshots/04-dns-through-tunnel.png)

The same query sent to the VM's LAN address instead gets no answer:

![dns blocked outside the tunnel](docs/screenshots/05-dns-blocked-outside-tunnel.png)

From the gateway side: the peer connected from the Mac, and the dnsmasq log shows the queries coming from `10.8.0.3`, the tunnel address:

![gateway view](docs/screenshots/06-gateway-view.png)

## Things that went wrong

**The original version couldn't have worked.** This repo started as a Headscale + AdGuard Home setup. Headscale coordinates Tailscale clients (`tailscale0`), but the firewall script was written for a plain WireGuard `wg0` that nothing created. AdGuard was told to bind to `100.64.0.1` inside its container, which doesn't have that address, and Docker can't publish a port on an IP the host doesn't have either. The Headscale `server_url` was `https://` with no TLS configured, and its MagicDNS and AdGuard both claimed `lab.internal`. I rebuilt it as plain WireGuard, which I can actually test end to end.

**Docker skips ufw.** The old setup relied on `iptables -A INPUT ... --dport 53 -j DROP`, but traffic to published Docker ports goes through the FORWARD chain, not INPUT, so that rule would never have matched. Now dnsmasq runs on the host and only listens on the tunnel.

**The WireGuard app on macOS never got a handshake.** It said "Active" and the sent counter kept going up, but `tcpdump` on the VM showed zero packets arriving on `51820/udp`. Giving the app the macOS "Local Network" permission and restarting it didn't change anything. `wg-quick` from `wireguard-tools` (Homebrew) in the Terminal worked straight away, so that's what I used. I didn't find out exactly why the app can't reach the UTM network.

**A tunnel's DNS setting can take down all DNS.** With the broken tunnel active, the Mac sent every DNS query to `10.8.0.1`, which wasn't reachable. The VM uses the Mac as its DNS server in UTM's shared network mode, so the VM lost DNS too and `apt` hung. I took the `DNS =` line out of the client config for testing and queried the gateway directly with `dig @10.8.0.1`. On macOS `wg-quick` would set that DNS server for every network service, not only for `lab.internal`.

## Running it

On the gateway (Debian 12):

~~~bash
git clone https://github.com/carolina-queiros/wireguard-dns-gateway.git
cd wireguard-dns-gateway
sudo ./scripts/setup-gateway.sh
sudo ./scripts/add-peer.sh laptop 10.8.0.2 <gateway-public-ip-or-hostname>
~~~

Copy `/etc/wireguard/peers/laptop.conf` to the client over a secure channel, then delete it from the gateway.

On a Mac client with Homebrew:

~~~bash
brew install wireguard-tools
sudo mkdir -p /opt/homebrew/etc/wireguard
sudo install -m 600 laptop.conf /opt/homebrew/etc/wireguard/laptop.conf
sudo wg-quick up laptop
dig @10.8.0.1 gateway.lab.internal +short
sudo wg-quick down laptop
~~~

Internal names go in `config/dnsmasq/wg-gateway.conf` as `host-record=` lines. Run `setup-gateway.sh` again to apply them.

## Next steps

- [ ] a `remove-peer.sh`, right now removing a client is a `wg set ... remove` plus editing `wg0.conf` by hand
- [ ] use the tunnel DNS only for `lab.internal` on the client (a resolver file on macOS) instead of for everything
- [ ] route the rest of the homelab (`10.10.20.0/24`) through the gateway, with forwarding and NAT
- [ ] test from a real outside network, with the port forwarded on the router
- [ ] IPv6 inside the tunnel
