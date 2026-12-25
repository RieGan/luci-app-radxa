#!/bin/sh
# Build dist/luci-app-radxa-<version>.apk with the OpenWrt SDK.
# $SDK_DIR: an unpacked SDK to use instead of the SDK container image.
set -eu

cd "$(dirname "$0")/.."
ROOT=$PWD
PKG=luci-app-radxa
FEED=radxa
IMAGE=docker.io/openwrt/sdk:aarch64_generic-25.12.0

# Runs inside the SDK directory. $1: directory holding the package.
# shellcheck disable=SC2016
STEPS='
set -e
[ -f feeds.conf ] || cp feeds.conf.default feeds.conf
sed -i "/^src-link '$FEED' /d" feeds.conf
echo "src-link '$FEED' $1" >>feeds.conf
if [ -d feeds/luci ]; then ./scripts/feeds update '$FEED'; else ./scripts/feeds update -a; fi
./scripts/feeds install -p '$FEED' -f '$PKG'
make defconfig
rm -f bin/packages/*/'$FEED/$PKG'-*.apk
make package/'$PKG'/compile -j"$(nproc)" V=s
'

mkdir -p dist
rm -f dist/"$PKG"-*.apk

if [ -n "${SDK_DIR:-}" ]; then
	(cd "$SDK_DIR" && sh -c "$STEPS" sh "$ROOT") >&2
	cp "$SDK_DIR"/bin/packages/*/"$FEED/$PKG"-*.apk dist/
else
	TOOL=$(command -v podman || command -v docker) || {
		echo "podman, docker or SDK_DIR is needed" >&2
		exit 1
	}
	# The package comes back as a tar stream, so no writable mount is needed.
	# shellcheck disable=SC2016
	"$TOOL" run --rm -v "$ROOT/$PKG:/feed/$PKG:ro,Z" -e STEPS="$STEPS" -e FEED="$FEED" "$IMAGE" sh -c '
		{ if [ -f setup.sh ]; then bash setup.sh; fi; sh -c "$STEPS" sh /feed; } >&2 &&
		cd bin/packages/*/"$FEED" && tar -c ./*.apk' | tar -x -C dist
fi

ls "$PWD"/dist/"$PKG"-*.apk
