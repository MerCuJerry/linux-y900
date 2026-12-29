#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Embed the initramfs, relink the kernel and publish release files.
set -euo pipefail
if (( $# > 1 )); then
	echo "Usage: $0 [TOOLS_DIR]" >&2
	exit 2
fi

source "$(dirname "$0")/prepare.sh"
setup_build
tools_dir=${1:-$ROOT/.build}
artifacts="$work/artifacts"
mkdir -p "$artifacts"
cp "$modules" "$artifacts/modules.tar.gz"

package_companions() {
	local pkg dir
	# Isolate makepkg output from the checkout.
	mkdir -p "$work/y900/packaging"
	cp y900/packaging/version.sh "$work/y900/packaging/"
	ln -s "$ROOT/y900/aon-cam" "$ROOT/y900/camera" "$work/y900/"
	# Older makepkg releases override CARCH from the environment.
	printf '%s\n' 'source /etc/makepkg.conf' 'CARCH=aarch64' 'PKGEXT=.pkg.tar.zst' \
		> "$work/makepkg.conf"
	for pkg in y900-aon-cam y900-gaze y900-camera; do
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

y900/gen-initramfs/build-initramfs.sh "$tools_dir" "$artifacts/modules.tar.gz" "$INIT"

"${kmake[@]}" Image.gz
package_companions

# Assemble and verify this build before publishing any files to OUT.
boot="$BUILD_DIR/arch/arm64/boot"
cp "$boot/Image" "$boot/Image.gz" "$boot/dts/qcom/sm8750-lenovo-y900-acm.dtb" "$artifacts/"
cp "$config" "$BUILD_DIR/Module.symvers" "$BUILD_DIR/System.map" "$INIT" "$artifacts/"

# Top-level firmware asset (standard /usr/lib/firmware/qcom/sm8750/lenovo/tb522fu
# layout).  publish-host-kernel-release.sh only uploads top-level regular files.
firmware=()
if [[ -n ${Y900_CAMERA_ICP_INPUTS:-} && -d $Y900_CAMERA_ICP_INPUTS ]]; then
	fw_stage="$work/firmware"
	install -d "$fw_stage/usr/lib/firmware/qcom/sm8750/lenovo/tb522fu"
	install -m644 "$Y900_CAMERA_ICP_INPUTS"/CAMERA_ICP.* \
		"$Y900_CAMERA_ICP_INPUTS"/CAMERA_ICP_1.* \
		"$fw_stage/usr/lib/firmware/qcom/sm8750/lenovo/tb522fu/"
	tar --zstd --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 \
		-C "$fw_stage" -cf "$artifacts/y900-camera-icp-fw.tar.zst" \
		usr/lib/firmware/qcom/sm8750/lenovo/tb522fu
	firmware=(y900-camera-icp-fw.tar.zst)
fi

# Publish only verified files, replacing destination symlinks instead of
# following them. Leave unrelated files alone and update the manifest last.
files=(
	Image sm8750-lenovo-y900-acm.dtb
	initramfs.cpio.gz modules.tar.gz
	.config Module.symvers System.map
	"${firmware[@]}"
)
(
	cd "$artifacts"
	files+=(y900-{aon-cam,gaze,camera}-*-aarch64.pkg.tar.zst)
	sha256sum "${files[@]}" > SHA256SUMS
	sha256sum -c SHA256SUMS
	for file in "${files[@]}" SHA256SUMS; do
		mv -fT -- "$file" "$OUT/$file"
	done
)
