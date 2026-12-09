#!/bin/sh
# SPDX-License-Identifier: MIT
#
# Builds luci-app-numa (Services -> Numa): status, start/stop/restart and a config editor. Noarch, nothing is compiled: the files are packed with apk-tools 3, e.g.
#   docker run --rm -v "$PWD:/w" -w /w alpine:3.24 sh luci-app-numa/build.sh dist
set -eu

d=$(dirname "$0")
# Same version as numa, so one release carries both.
PKG_VERSION=$(sed -n 's/^PKG_VERSION=//p' "$d/../build.sh")
PKG_RELEASE=$(sed -n 's/^PKG_RELEASE=//p' "$d/../build.sh")
[ -n "$PKG_VERSION" ] && [ -n "$PKG_RELEASE" ] || { echo "luci-app-numa: no version in build.sh" >&2; exit 1; }

out=$1
f=$d/files
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
r=$work/root

mkdir -p "$r/usr/share/rpcd/ucode" "$r/usr/share/rpcd/acl.d" "$r/usr/share/luci/menu.d" \
	"$r/www/luci-static/resources/view" "$r/www/luci-static/resources/numa"
cp "$f/numa.uc" "$r/usr/share/rpcd/ucode/numa.uc"
cp "$f/acl.json" "$r/usr/share/rpcd/acl.d/luci-app-numa.json"
cp "$f/menu.json" "$r/usr/share/luci/menu.d/luci-app-numa.json"
# ?v= changes with each build, so the browser skips a cached stylesheet
sed "s/@VERSION@/$PKG_VERSION-r$PKG_RELEASE/" "$f/numa.js" > "$r/www/luci-static/resources/view/numa.js"
cp "$f/numa.css" "$r/www/luci-static/resources/numa/numa.css"
grep -q '@VERSION@' "$r/www/luci-static/resources/view/numa.js" && { echo "@VERSION@ left in numa.js" >&2; exit 1; }
chmod -R u=rwX,go=rX "$r"
chown -R 0:0 "$r"

# rpcd loads ucode plugins and ACLs only on restart
printf '#!/bin/sh\n[ -n "${IPKG_INSTROOT}" ] && exit 0\nrm -rf /tmp/luci-indexcache* /tmp/luci-modulecache\n/etc/init.d/rpcd restart\nexit 0\n' > "$work/reload"

mkdir -p "$out"
# coreutils-timeout: Save checks a rejected config under timeout, which stock BusyBox lacks.
apk mkpkg \
	--info name:luci-app-numa \
	--info "version:$PKG_VERSION-r$PKG_RELEASE" \
	--info "description:LuCI page for numa: status, start/stop/restart and the config editor." \
	--info arch:noarch \
	--info license:MIT \
	--info origin:luci-app-numa \
	--info url:https://github.com/quer3q/numa-openwrt \
	--info maintainer:Quer3q \
	--info "depends:numa luci-base rpcd-mod-ucode coreutils-timeout" \
	--script "post-install:$work/reload" \
	--script "post-upgrade:$work/reload" \
	--script "post-deinstall:$work/reload" \
	--files "$r" \
	--output "$out/luci-app-numa-$PKG_VERSION-r$PKG_RELEASE-noarch.apk"
