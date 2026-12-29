#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Embed the initramfs, relink the kernel and publish release files.
set -euo pipefail
if (( $# > 1 )); then
	echo "Usage: $0 [TOOLS_DIR]" >&2
	exit 2
fi

source "$(dirname "$0")/common.sh"
OUT=$(realpath -m -- "${OUT:-$ROOT/artifacts}")
if [[ $OUT == "$ROOT" || $OUT == "$BUILD_DIR" ]]; then
	echo "Artifact directory must differ from the source and build directories" >&2
	exit 1
fi
mkdir -p "$OUT"
exec 9<"$OUT"
flock -n 9 || { echo "Artifact directory already in use: $OUT" >&2; exit 1; }

tools_dir=${1:-$ROOT/.build}
artifacts="$work/artifacts"
mkdir -p "$artifacts"
read -r prepared_release < "$BUILD_DIR/include/config/kernel.release"
if [[ $(<"$BUILD_DIR/y900-commit") != "$commit_info" ]]; then
	echo "Source commit changed since prepare.sh" >&2
	exit 1
fi

packages=(linux-modules-y900 y900-aon-cam y900-gaze y900-camera)
build_packages() {
	local pkg dir
	# Isolate makepkg output from the checkout.
	mkdir -p "$work/y900/packaging"
	cp y900/packaging/version.sh "$work/y900/packaging/"
	ln -s "$ROOT/y900/aon-cam" "$ROOT/y900/camera" "$work/y900/"
	# Older makepkg releases override CARCH from the environment.
	printf '%s\n' 'source /etc/makepkg.conf' 'CARCH=aarch64' 'PKGEXT=.pkg.tar.zst' \
		> "$work/makepkg.conf"
	for pkg in "${packages[@]}"; do
		dir="$work/y900/packaging/$pkg"
		install -Dm644 "y900/packaging/$pkg/PKGBUILD" "$dir/PKGBUILD"
		(
			cd "$dir"
			# Runtime dependencies belong on the target.
			BUILD_DIR="$BUILD_DIR" PKGDEST="$artifacts" BUILDDIR="$dir" \
				CARCH=aarch64 PKGEXT=.pkg.tar.zst makepkg --config "$work/makepkg.conf" \
				--nodeps --nocheck --nosign
		)
	done
}

y900/gen-initramfs/build-initramfs.sh "$tools_dir" "$INIT"

"${kmake[@]}" Image
read -r final_release < "$BUILD_DIR/include/config/kernel.release"
if [[ $prepared_release != "$final_release" ]]; then
	echo "Kernel release changed: $prepared_release -> $final_release" >&2
	exit 1
fi
build_packages

# Assemble and verify this build before publishing any files to OUT.
boot="$BUILD_DIR/arch/arm64/boot"
cp "$boot/Image" "$boot/dts/qcom/sm8750-lenovo-y900-acm.dtb" "$artifacts/"
cp "$config" "$BUILD_DIR/Module.symvers" "$BUILD_DIR/System.map" "$INIT" "$artifacts/"
files=(
	Image sm8750-lenovo-y900-acm.dtb
	initramfs.cpio.gz
	.config Module.symvers System.map
)

# Top-level firmware asset (standard /usr/lib/firmware/qcom/sm8750/lenovo/tb522fu
# layout).  publish-host-kernel-release.sh only uploads top-level regular files.
if [[ -n ${Y900_CAMERA_ICP_INPUTS:-} && -d $Y900_CAMERA_ICP_INPUTS ]]; then
	fw_stage="$work/firmware"
	fw_path=usr/lib/firmware/qcom/sm8750/lenovo/tb522fu
	install -Dm644 -t "$fw_stage/$fw_path" "$Y900_CAMERA_ICP_INPUTS"/CAMERA_ICP{,_1}.*
	tar --zstd --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 \
		-C "$fw_stage" -cf "$artifacts/y900-camera-icp-fw.tar.zst" "$fw_path"
	files+=(y900-camera-icp-fw.tar.zst)
fi

# Publish only verified files, replacing destination symlinks instead of
# following them. Leave unrelated files alone and update the manifest last.
(
	cd "$artifacts"
	for pkg in "${packages[@]}"; do
		files+=("$pkg"-*-aarch64.pkg.tar.zst)
	done
	sha256sum "${files[@]}" > SHA256SUMS
	sha256sum -c SHA256SUMS
	for file in "${files[@]}" SHA256SUMS; do
		mv -fT -- "$file" "$OUT/$file"
	done
)
