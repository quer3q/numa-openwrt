Signed OpenWrt apk feed for [numa](https://github.com/razvandimescu/numa), a DNS resolver with ad blocking. It has two packages:

- `numa` repacks upstream's prebuilt static binary with an OpenWrt init script (procd) and a default config. Nothing is compiled. It has no dependencies beyond the base system. procd restarts numa if it exits, and a package upgrade restarts the service.
- `luci-app-numa` adds a LuCI page under Services > Numa. It pulls in `numa`.

CI checks upstream every day and publishes a release when a new version comes out. The feed needs OpenWrt 25.12 or newer (apk).

## LuCI page

<p>
  <img src="docs/luci-dark.png" alt="numa LuCI page, dark theme" width="49%"><img src="docs/luci-light.png" alt="numa LuCI page, light theme" width="49%">
</p>

The page shows whether numa runs, its version, uptime and memory, with Stop, Start and Restart buttons. The Dashboard field links to numa's web dashboard when it listens on a LAN address.

The editor below holds `/etc/numa/numa.toml`. Save writes the new text and restarts numa. If numa does not stay up for three seconds, the page shows numa's error and puts the old file back. If numa is stopped, Save only writes the file. Every button asks before it acts. The page follows LuCI's dark or light mode.

## Install

On the router:

```sh
mkdir -p /etc/apk/keys /etc/apk/repositories.d
wget -O /etc/apk/keys/numa.pem https://github.com/quer3q/numa-openwrt/releases/latest/download/numa.pem
sha256sum /etc/apk/keys/numa.pem
```

Compare the key's SHA-256 with the release notes before adding the feed:

```sh
echo "https://github.com/quer3q/numa-openwrt/releases/latest/download/packages-$(cat /etc/apk/arch).adb" >> /etc/apk/repositories.d/customfeeds.list
apk update && apk add numa
```

For the LuCI page, run `apk add luci-app-numa` instead. It installs numa too.

## Setup

numa listens on `127.0.0.1:5353`, and the service is enabled automatically. dnsmasq stays on port 53 and does not use numa yet. To send its queries to numa:

```sh
uci add_list dhcp.@dnsmasq[0].server='127.0.0.1#5353'
uci set dhcp.@dnsmasq[0].noresolv=1
uci commit dhcp
service dnsmasq restart
```

To undo it:

```sh
uci del_list dhcp.@dnsmasq[0].server='127.0.0.1#5353'
uci delete dhcp.@dnsmasq[0].noresolv
uci commit dhcp
service dnsmasq restart
```

The dashboard is on `127.0.0.1:5380`. To open it from the LAN, set `api_bind_addr` in `/etc/numa/numa.toml` to the router's LAN address (for example `192.168.1.1`), restart numa and open `http://192.168.1.1:5380`. numa then asks for `api_token`. `numa -c /etc/numa/numa.toml token` prints it.

Edit `/etc/numa/numa.toml`. The config and everything in `/etc/numa/` survive sysupgrade, and the config is preserved on package upgrades (a new default lands as `numa.toml.apk-new`). Upstream lists all options in its [example config](https://github.com/razvandimescu/numa/blob/main/numa.toml), and its [documentation](https://github.com/razvandimescu/numa) covers the rest. Apply a change with `service numa restart`. Use `apk upgrade` for updates.

numa logs nothing: the init script sets `RUST_LOG=off`. To see what it does, stop the service and run it by hand:

```sh
service numa stop
RUST_LOG=debug numa -c /etc/numa/numa.toml
```

## Architectures

`cat /etc/apk/arch` on the router shows its architecture. The feed covers the common ones:

- `aarch64_cortex-a53`: MediaTek Filogic (Xiaomi AX3000T, GL.iNet MT3000/MT6000, BPI-R3), Qualcomm IPQ807x/IPQ60xx, Raspberry Pi 3
- `aarch64_cortex-a72`, `aarch64_cortex-a76`: Raspberry Pi 4 and 5
- `aarch64_generic`: Rockchip (NanoPi R2S to R6S), ARM virtual machines
- `arm_cortex-a7_neon-vfpv4`: Qualcomm IPQ40xx
- `arm_cortex-a9_vfpv3-d16`: Marvell Armada (Linksys WRT, Turris Omnia)
- `arm_cortex-a15_neon-vfpv4`: Qualcomm IPQ806x (Netgear R7800)
- `x86_64`: PCs and virtual machines

MIPS routers (`mips_24kc`, `mipsel_24kc`) are not covered because upstream ships no MIPS binary. They will be added if upstream does. For another arm architecture, open an issue: upstream's armv6 build runs on ARMv6 and newer cores with VFP.
