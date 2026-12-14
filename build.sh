#!/bin/sh
# SPDX-License-Identifier: MIT
#
# Packs upstream numa's (https://github.com/razvandimescu/numa) prebuilt static binary, an
# OpenWrt init script and a default config into an OpenWrt apk. Nothing is compiled.
# Needs apk-tools 3 and root (file owners go into the package), e.g.:
#   docker run --rm -v "$PWD:/w" -w /w alpine:3.24 sh build.sh aarch64_generic dist
set -eu

PKG_VERSION=0.25.3
PKG_RELEASE=1
PKG_HASH_AARCH64=1e005b52b91d567cc2252bfc80525720f279beead5243f8443cc4e1eb4021045
PKG_HASH_ARMV6=542c303711510824fb4c9fd9f148929265ecdfe4bc094bf9784e8bf0cb260025
PKG_HASH_X86_64=52e19175fb2ddf38d3b9c6887c3d427d1fc9e89285be00fcb706bafc50187319

d=$(dirname "$0")
arch=$1
out=$2
# OpenWrt arch -> upstream asset. Only the arches CI builds. Upstream has no mips build.
# The armv6 build (arm-unknown-linux-musleabihf) runs on ARMv6+ with VFP, so on the Cortex-A cores below.
case $arch in
	aarch64_*) a=aarch64; hash=$PKG_HASH_AARCH64 ;;
	arm_cortex-*) a=armv6; hash=$PKG_HASH_ARMV6 ;;
	x86_64) a=x86_64; hash=$PKG_HASH_X86_64 ;;
	*) echo "numa: no upstream binary for $arch" >&2; exit 1 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
wget -qO "$work/src.tar.gz" \
	"https://github.com/razvandimescu/numa/releases/download/v$PKG_VERSION/numa-linux-$a.tar.gz"
echo "$hash  $work/src.tar.gz" | sha256sum -c -
tar -xzf "$work/src.tar.gz" -C "$work" numa
# The tarball has no license; MIT requires shipping the notice.
wget -qO "$work/LICENSE" "https://raw.githubusercontent.com/razvandimescu/numa/v$PKG_VERSION/LICENSE"
grep -q 'Permission is hereby granted' "$work/LICENSE"
r=$work/root

mkdir -p "$r/usr/bin" "$r/usr/libexec/numa" "$r/etc/init.d" "$r/etc/numa" "$r/lib/upgrade/keep.d" \
	"$r/lib/apk/packages" "$r/usr/share/licenses/numa"
cp "$work/numa" "$r/usr/bin/numa"
# The wrapper waits for a default route at boot, then execs /usr/bin/numa.
cp "$d/files/numa.wait" "$r/usr/libexec/numa/numa"
cp "$d/files/numa.init" "$r/etc/init.d/numa"
cp "$d/files/numa.toml" "$r/etc/numa/numa.toml"
cp "$work/LICENSE" "$r/usr/share/licenses/numa/LICENSE"
chmod 755 "$r/usr/bin/numa" "$r/usr/libexec/numa/numa" "$r/etc/init.d/numa"
chmod 644 "$r/etc/numa/numa.toml" "$r/usr/share/licenses/numa/LICENSE"
echo /etc/numa/ > "$r/lib/upgrade/keep.d/numa"

# OpenWrt package metadata, as the SDK's package-pack.mk writes it.
p=$r/lib/apk/packages
# add_group_and_user in /lib/functions.sh reads this and creates the user and group.
echo numa:numa > "$p/numa.rusers"
(cd "$r" && find . -type f -o -type l | sed 's/^\.//' | sort) > "$work/list"
mv "$work/list" "$p/numa.list"
echo /etc/numa/numa.toml > "$p/numa.conffiles"
echo "/etc/numa/numa.toml $(sha256sum < "$r/etc/numa/numa.toml" | cut -d' ' -f1)" > "$p/numa.conffiles_static"
chown -R 0:0 "$r"

# default_postinst enables and starts /etc/init.d entries of the .list; default_prerm stops them.
# On upgrade, start is a no-op for a running numa, so restart it onto the new binary.
body='[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="numa"'
printf '#!/bin/sh\n[ "${IPKG_NO_SCRIPT}" = "1" ] && exit 0\n%s\nadd_group_and_user\ndefault_postinst\n' "$body" > "$work/post-install"
{
	printf '#!/bin/sh\nexport PKG_UPGRADE=1\n'
	sed 1d "$work/post-install"
	echo 'if [ -z "$root" ] && /etc/init.d/numa enabled; then /etc/init.d/numa restart; fi'
} > "$work/post-upgrade"
printf '#!/bin/sh\n%s\ndefault_prerm\n' "$body" > "$work/pre-deinstall"

mkdir -p "$out"
apk mkpkg \
	--info name:numa \
	--info "version:$PKG_VERSION-r$PKG_RELEASE" \
	--info "description:numa DNS resolver: upstream static binary with an OpenWrt init script (procd, user numa). Listens on 127.0.0.1:5353 for dnsmasq; configure in /etc/numa/numa.toml." \
	--info "arch:$arch" \
	--info license:MIT \
	--info origin:numa \
	--info url:https://github.com/razvandimescu/numa \
	--info maintainer:Quer3q \
	--script "post-install:$work/post-install" \
	--script "post-upgrade:$work/post-upgrade" \
	--script "pre-deinstall:$work/pre-deinstall" \
	--files "$r" \
	--output "$out/numa-$PKG_VERSION-r$PKG_RELEASE-$arch.apk"
