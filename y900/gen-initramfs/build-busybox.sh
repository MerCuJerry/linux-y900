#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd -P)
out=${1:-"$src/../../.build/busybox"}
mkdir -p "$out"
out=$(realpath "$out")
export KCONFIG_NOTIMESTAMP=1 LC_ALL=C
build=(make -C "$src/busybox" O="$out" CROSS_COMPILE="${CROSS_COMPILE:-}")

cp "$src/busybox.config" "$out/.config"
"${build[@]}" oldconfig </dev/null
diff -u "$src/busybox.config" "$out/.config"
"${build[@]}" -j"$(nproc)" busybox busybox.links
