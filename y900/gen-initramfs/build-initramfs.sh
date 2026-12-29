#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Usage: build-initramfs.sh TOOLS_DIR OUTPUT.cpio.gz
set -euo pipefail
export LC_ALL=C
if (( $# != 2 )); then
	echo "Usage: $0 TOOLS_DIR OUTPUT.cpio.gz" >&2
	exit 2
fi

src=$(cd "$(dirname "$0")" && pwd -P)
inputs=$(realpath -e "${1:?missing initramfs tools directory}")
out=$(realpath -m "${2:?missing output archive path}")
work=$(mktemp -d "$(dirname "$out")/.initramfs.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
ln -s "$inputs/busybox" build
ln -s "$inputs/e2fsprogs" tools
ln -s "$src" src

for file in build/busybox tools/usr/bin/{debugfs,e2fsck}; do
	header=$(readelf -h "$file")
	if ! grep -q 'Machine: *AArch64' <<< "$header"; then
		echo "Expected ARM64 ELF: $file" >&2
		exit 1
	fi
	linkage=$(readelf -l -d "$file")
	if grep -Eq 'INTERP|NEEDED' <<< "$linkage"; then
		echo "Expected a statically linked executable: $file" >&2
		exit 1
	fi
done

# Both boot scripts expect all BusyBox commands in /bin.
awk -F/ '{print $NF}' build/busybox.links | sort -u > applets
for cmd in '[' awk basename cat grep hexdump ip ln ls mdev mkdir \
	mount printf seq setsid sh sleep stat switch_root; do
	grep -Fxq "$cmd" applets || { echo "Missing applet: $cmd" >&2; exit 1; }
done
{
	cat "$src/initramfs.list"
	awk '{print "slink /bin/" $0 " busybox 0777 0 0"}' applets
} > manifest
cc -O2 -o gen_init_cpio "$src/../../scripts/gen_init_cpio.c"
./gen_init_cpio -t 0 manifest | gzip -n -9 > initramfs.cpio.gz
mv initramfs.cpio.gz "$out"
