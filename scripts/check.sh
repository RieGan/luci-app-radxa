#!/bin/sh
# Static checks and unit tests. Run from anywhere.
# $UCODE: ucode command to use instead of a container. It must see the repo as /w.
set -eu

cd "$(dirname "$0")/.."
PKG=luci-app-radxa
IMAGE=docker.io/openwrt/rootfs:x86_64-25.12.0

# Prints the container tool, or fails.
container() {
	command -v podman || command -v docker || {
		echo "podman or docker is needed" >&2
		return 1
	}
}

if [ -z "${UCODE:-}" ]; then
	UCODE="$(container) run --rm -v $PWD:/w:Z -w /w $IMAGE ucode"
fi

echo "== ucode syntax and unit tests"
LIB=/w/$PKG/root/usr/share/ucode
$UCODE -L "$LIB" -c -o /dev/null "$PKG/root/usr/sbin/radxad"
$UCODE -L "$LIB" tests/run.uc

echo "== js syntax"
# LuCI views use a top-level `return`, so wrap each file in a function body.
find "$PKG/htdocs" -name '*.js' -print0 | xargs -0 node -e '
for (const f of process.argv.slice(1)) {
	try { new Function(require("fs").readFileSync(f, "utf8")); }
	catch (e) { console.error(f + ": " + e.message); process.exitCode = 1; }
}'

echo "== json"
jq empty "$PKG"/root/usr/share/luci/menu.d/*.json "$PKG"/root/usr/share/rpcd/acl.d/*.json tests/fixtures/*.json

echo "== shellcheck"
if command -v shellcheck >/dev/null 2>&1; then
	SC=shellcheck
else
	SC="$(container) run --rm -v $PWD:/w:Z -w /w docker.io/koalaman/shellcheck:stable"
fi
# busybox ash supports `local`; rc.common reads the variables and functions
$SC -s sh -e SC1008,SC2034,SC2317,SC2329,SC3043 "$PKG/root/etc/init.d/radxa"
$SC -s sh scripts/*.sh

echo "== privacy"
# No IMEI/IMSI/ICCID-like numbers, phone numbers or real MAC addresses.
if git ls-files --cached --others --exclude-standard -z |
	xargs -0 grep -nE '\b[0-9]{14,}\b|\+?62[0-9]{8,}|\b([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}\b' |
	grep -v '00:00:00:00:00:00'; then
	echo "private data found" >&2
	exit 1
fi

echo "all checks passed"
