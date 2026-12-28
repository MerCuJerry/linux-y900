#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

src=$(cd "$(dirname "$0")/e2fsprogs" && pwd -P)
out=${1:-"$src/../../../.build/e2fsprogs"}
mkdir -p "$out/usr/bin"
out=$(realpath "$out")
work=$(mktemp -d "$out/.build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"

prefix=${CROSS_COMPILE:-}
export LC_ALL=C
export CC=${CC:-${prefix}gcc}
export AR=${AR:-${prefix}ar}
export RANLIB=${RANLIB:-${prefix}ranlib}
target=$("$CC" -dumpmachine)
case "$target" in
	aarch64*-linux-musl*) ;;
	*) echo "Expected an AArch64 musl compiler, got $target" >&2; exit 1 ;;
esac

"$src/configure" --build="$(sh "$src/config/config.guess")" --host="$target" \
	--disable-elf-shlibs --disable-nls --disable-fuse2fs --disable-uuidd \
	--without-libarchive --enable-libuuid --enable-libblkid

jobs=$(nproc)
make -j"$jobs" libs
for tool in e2fsck debugfs; do
	make -C "$tool" -j"$jobs" "$tool.static"
	"${STRIP:-${prefix}strip}" -o "$out/usr/bin/$tool" "$tool/$tool.static"
	chmod 0755 "$out/usr/bin/$tool"
done
