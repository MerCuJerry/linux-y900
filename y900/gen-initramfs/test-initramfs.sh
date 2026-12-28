#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Native ARM64 smoke test. Only the disposable ext4 image is checked.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd -P)
inputs=$(realpath -e "${1:?missing initramfs tools directory}")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"

mkdir -p root marker/etc usr/lib/modules
cp "$src/etc/y900-arch-root" marker/etc/
truncate -s 32M root/userdata.img
mkfs.ext4 -q -L arch -d marker root/userdata.img
touch usr/lib/modules/test
tar -czf modules.tar.gz usr/lib/modules
"$src/build-initramfs.sh" "$inputs" modules.tar.gz test.cpio.gz
cd root
# Skip device nodes. A regular file suffices for redirected stdin in this test.
gzip -dc ../test.cpio.gz | cpio -id --no-preserve-owner -f 'dev/*'
touch dev/null
sudo chroot --userspec="$(id -u):$(id -g)" . /bin/sh -eu -c '
	export PATH=/bin:/usr/bin
	sh -n /init
	. /check-root
	tar -xzf /modules.tar.gz -C /
	test -f /lib/modules/test
	check_filesystem /userdata.img
'
