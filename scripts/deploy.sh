#!/bin/sh
# Build the package and install it on a board.
# Usage: scripts/deploy.sh [user@host]   (default root@192.168.50.1)
# $SSH_OPTS: extra options for ssh and scp, for example "-o HostKeyAlias=radxa"
set -eu

cd "$(dirname "$0")/.."
TARGET=${1:-root@192.168.50.1}
PKG=luci-app-radxa

APK=$(scripts/build.sh | tail -n 1)

# shellcheck disable=SC2086
scp -O ${SSH_OPTS:-} "$APK" "$TARGET:/tmp/$PKG.apk"
# shellcheck disable=SC2086,SC2029
ssh ${SSH_OPTS:-} "$TARGET" "
	apk add --allow-untrusted /tmp/$PKG.apk &&
	rm -f /tmp/$PKG.apk /tmp/luci-indexcache.* &&
	/etc/init.d/radxa enable &&
	/etc/init.d/radxa restart &&
	/etc/init.d/rpcd restart"
