#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Shared by prepare.sh and finalize.sh. Resolve overrides from the source root.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$ROOT"
BUILD_DIR=$(realpath -m -- "${BUILD_DIR:-$ROOT/.build/loom10}")
if [[ $BUILD_DIR == "$ROOT" ]]; then
	echo "Build directory must differ from the source root" >&2
	exit 1
fi

mkdir -p "$BUILD_DIR"
exec 8<"$BUILD_DIR"
flock -n 8 || { echo "Build directory already in use: $BUILD_DIR" >&2; exit 1; }

work=$(mktemp -d "$BUILD_DIR/.work.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
export TMPDIR="$work"
unset KBUILD_EXTMOD KBUILD_EXTMOD_OUTPUT
unset KCONFIG_CONFIG KCONFIG_AUTOCONFIG KCONFIG_AUTOHEADER KCONFIG_RUSTCCFG
commit_info=$(git log -1 --format='%ct %H')
commit_hash=${commit_info##* }
kmake=(make -j"$(nproc)" ARCH=arm64 LLVM=1 LOCALVERSION="-g${commit_hash:0:12}" O="$BUILD_DIR")
config="$BUILD_DIR/.config"
INIT="$BUILD_DIR/initramfs.cpio.gz"
modules="$BUILD_DIR/y900-modules.tar"
