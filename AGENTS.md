# AGENTS.md

Signed OpenWrt apk feed for upstream numa and its LuCI page. README.md has install and maintainer docs.

## Layout

- `build.sh`: the whole numa package. It downloads the pinned upstream `numa-linux-<arch>.tar.gz`, checks the per-arch hash, fetches upstream's LICENSE (the tarball has none), stages `/usr/bin/numa`, the boot wrapper `/usr/libexec/numa/numa`, the init script and `/etc/numa/numa.toml` from `files/`, writes OpenWrt's `lib/apk/packages/numa.{list,conffiles,conffiles_static,rusers}` and lifecycle scripts (as the SDK's `include/package-pack.mk` does), then runs `apk mkpkg`.
- `files/`: `numa.toml` (default config: listens on 127.0.0.1:5353 for dnsmasq), `numa.init` (procd, user `numa`, `RUST_LOG=off`), `numa.wait` (waits for a default route at boot, then execs numa).
- `luci-app-numa/`: the noarch LuCI page. `build.sh` packs `files/` as they are (rpcd ucode object `numa`, the view, css, ACL and menu) and takes its version from the top `build.sh`, so one release carries both packages.
- `docs/`: the two screenshots the README shows. No other files.
- `.github/workflows/release.yml`: `check` (daily upstream check, bumps the `PKG_` lines in build.sh, pushes main + tag; a manual run with no upstream update tags main's current version; a tag with a release means do nothing, a tag without a release is built again, nothing is ever overwritten) → `build` (build.sh per arch and the LuCI package in Alpine, signs `packages-<arch>.adb`, installs both on stock `openwrt/rootfs` for `TEST_ARCHES`) → `publish` (GitHub release, Latest).

## Rules

- **Never build from source or use the OpenWrt SDK.** Repack upstream's prebuilt static binaries only.
- Keep numa's deps at the base system only. No dnsmasq or firewall changes from the package: the user points dnsmasq at numa. LuCI lives only in `luci-app-numa`.
- The five lines `PKG_VERSION=`, `PKG_RELEASE=`, `PKG_HASH_AARCH64=`, `PKG_HASH_ARMV6=` and `PKG_HASH_X86_64=` in build.sh are rewritten by CI with sed. Keep that exact format.
- Release assets are flat, so everything is per arch: `numa-<ver>-r<rel>-<arch>.apk`, `packages-<arch>.adb`, plus one `luci-app-numa-<ver>-r<rel>-noarch.apk` listed in every index. The published index uses an absolute `--pkgname-spec` pointing at `releases/download/v<ver>/`, so routers with a cached index survive a new Latest.
- Arches: 8 in `ARCHES` (4 aarch64, 3 arm Cortex-A, x86_64). There is no mips because upstream ships no mips binary. Add `mips_24kc` and `mipsel_24kc` only if it does. New arch = `ARCHES` in the workflow + a `case` row in build.sh; check the binary first (`qemu-<arch> -cpu <cpu> numa --version`, or `readelf -A`). The armv6 build (ARMv6+VFP) serves the three arm Cortex-A arches.
- Signing key: secrets `APK_SIGNING_KEY` / `APK_PUBLIC_KEY` (ECDSA P-256 PEM; usign keys don't work with apk v3). Secrets go only to the check and sign steps. Never write them to the host or commit them.
- Don't commit or push unless the user asks.

## Test locally (Docker)

```sh
docker run --rm -v "$PWD:/w" -w /w alpine:3.24 sh build.sh aarch64_generic dist
docker run --rm -v "$PWD:/w" -w /w alpine:3.24 sh luci-app-numa/build.sh dist
```

Then install it on `openwrt/rootfs:aarch64_generic-v25.12.5` (runs natively on Apple Silicon) with `apk add --allow-untrusted /dist/*.apk`, or extract the workflow's `run:` blocks and run them with a throwaway key. Inside the container ubus errors are expected; `apk add` must still succeed, `numa --version` must run, and `/etc/rc.d/S*numa` must exist. Delete `dist/` afterwards.
