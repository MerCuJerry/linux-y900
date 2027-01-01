#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Build the bootstrap kernel, DTB and module objects.
set -euo pipefail

if (( $# )); then
	echo "Usage: $0" >&2
	exit 2
fi

source "$(dirname "$0")/common.sh"
printf '%s\n' "$commit_info" > "$work/y900-commit"

# Kbuild resolves INITRAMFS_SOURCE relative to O=. Keep the path stable
# across the bootstrap and final link, including incremental builds.
cpio --quiet -o -H newc </dev/null | gzip -n > "$work/empty.cpio.gz"
mv -T "$work/empty.cpio.gz" "$INIT"
cp --remove-destination y900/loom10.config "$config"
scripts/config --file "$config" --set-str INITRAMFS_SOURCE initramfs.cpio.gz
"${kmake[@]}" olddefconfig

awk '
	FILENAME == ARGV[1] { config[$0] = 1; next }
	/^CONFIG_.*=/ && !($0 in config) {
		print "Missing kernel requirement: " $0 > "/dev/stderr"
		failed = 1
	}
	END { exit failed }
' "$config" y900/droidloom.fragment

# Defer module linking and split BTF until the final initramfs is embedded.
"${kmake[@]}" KBUILD_MODPOST_NOFINAL=1 vmlinux modules
mv -T "$work/y900-commit" "$BUILD_DIR/y900-commit"
