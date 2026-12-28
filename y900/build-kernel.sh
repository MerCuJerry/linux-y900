#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Build Y900/TB522FU loom10 kernel + ABI-matched modules on GitHub Actions.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$ROOT"

tools_dir="$ROOT/.build"
case "$#:${1:-}" in
	0:|1:--prepare) ;;
	2:--finalize) tools_dir=${2:?missing initramfs tools directory} ;;
	*) echo "Usage: $0 [--prepare | --finalize TOOLS_DIR]" >&2; exit 2 ;;
esac

# Paths are relative to the repository root, including user overrides.
BUILD_DIR=$(realpath -m -- "${BUILD_DIR:-$ROOT/.build/loom10}")
OUT=$(realpath -m -- "${OUT:-$ROOT/artifacts}")
if [[ $BUILD_DIR == "$ROOT" || $OUT == "$ROOT" || $BUILD_DIR == "$OUT" ]]; then
	echo "Source, build and artifact directories must be distinct" >&2
	exit 1
fi

# Kbuild and publication both need exclusive access to their destinations.
mkdir -p "$BUILD_DIR" "$OUT"
exec 8<"$BUILD_DIR" 9<"$OUT"
if ! flock -n 8 || ! flock -n 9; then
	echo "Build or artifact directory already in use" >&2
	exit 1
fi

work=$(mktemp -d "$BUILD_DIR/.work.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
export TMPDIR="$work"
unset KBUILD_EXTMOD KBUILD_EXTMOD_OUTPUT
unset KCONFIG_CONFIG KCONFIG_AUTOCONFIG KCONFIG_AUTOHEADER KCONFIG_RUSTCCFG
kmake=(make -j"$(nproc)" ARCH=arm64 LLVM=1 LOCALVERSION=-loom10 O="$BUILD_DIR")
config="$BUILD_DIR/.config"
stage="$work/stage"
artifacts="$work/artifacts"
mkdir -p "$artifacts"

INIT="$BUILD_DIR/initramfs.cpio.gz"
modules="$BUILD_DIR/y900-modules.tar.gz"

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

finalize() {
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
		Image.gz initramfs.cpio.gz modules.tar.gz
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
}

if [[ ${1:-} == --finalize ]]; then
	cp "$modules" "$artifacts/modules.tar.gz"
	finalize
	exit 0
fi

# Kbuild resolves INITRAMFS_SOURCE relative to O=. Keep the path stable
# across the bootstrap and final link, including incremental builds.
cpio --quiet -o -H newc </dev/null | gzip -n > "$work/empty.cpio.gz"
mv -T "$work/empty.cpio.gz" "$INIT"
cp --remove-destination y900/loom10.config "$config"
scripts/config --file "$config" --set-str INITRAMFS_SOURCE initramfs.cpio.gz
"${kmake[@]}" olddefconfig

while IFS= read -r req; do
	[[ "$req" == CONFIG_*=* ]] || continue
	grep -Fqx "$req" "$config" || { echo "Missing kernel requirement: $req" >&2; exit 1; }
done < y900/droidloom.fragment

REL=$("${kmake[@]}" -s kernelrelease)
echo "Building $REL"

"${kmake[@]}" qcom/sm8750-lenovo-y900-acm.dtb
"${kmake[@]}" vmlinux modules

mkdir -p "$stage/usr/lib"
ln -s usr/lib "$stage/lib"
"${kmake[@]}" INSTALL_MOD_PATH="$stage" INSTALL_MOD_STRIP=1 modules_install
lib="$stage/usr/lib/modules/$REL"
[ -L "$lib/build" ] && unlink "$lib/build"

# A fresh MO= per module prevents reuse of objects from an incompatible
# configuration even when vermagic is unchanged.
build_extra() {
	local dir=$1 module=$2
	shift 2
	"${kmake[@]}" M="$ROOT/y900/$dir" MO="$work/$dir" "$@" modules
	install -Dm644 "$work/$dir/$module.ko" "$lib/extra/$module.ko"
}

build_extra gaze tb522fu_gaze
build_extra aon-cam tb522fu_aon_cam
# Rear main OV13B10 sensor. Its DT graph is static in the board DTB, so the
# module only needs to bind before qcom_camss is asked to build the media graph.
# Keep CONFIG_VIDEO_OV13B10 disabled: the in-tree driver is ACPI-only and uses
# the same i2c driver name, while this board needs the TXD module below.
build_extra camera/rear-main tb522fu_rear_capture

# Optional TB522FU stock audio modules. Read the calibration blobs directly
# from the input directory without copying them into the source tree.
AUDIO_INPUTS=${Y900_AUDIO_INPUTS:-$ROOT/y900/audio/private}
if [[ -f "$AUDIO_INPUTS/sp-bank.bin" && -f "$AUDIO_INPUTS/sp-re.bin" ]]; then
	# Keep arbitrary input paths out of Kbuild's whitespace-separated lists.
	ln -sr -- "$AUDIO_INPUTS" "$work/audio-inputs"
	"${kmake[@]}" M="$ROOT/y900/audio/q6apm" MO="$work/q6apm" \
		SP_INPUTS="$work/audio-inputs" modules
	install -Dm644 -t "$lib/kernel/sound/soc/qcom/qdsp6" \
		"$work/q6apm/snd-q6apm.ko" "$work/q6apm/q6apm-dai.ko"
	echo "Y900 audio: installed q6apm modules (VI feedback is static in DTB)"
else
	echo "Y900 audio: private sp-bank.bin/sp-re.bin missing at $AUDIO_INPUTS; keeping in-tree q6apm"
fi

# Y900 IPE downstream camera driver (rebuilt with the kernel release so the
# module vermagic always matches uname -r).  Route D Phase 1 uses the static DT
# include sm8750-lenovo-y900-camera-ipe.dtsi; cam_ovl is retired.
mkdir -p "$work/ipe"
cat > "$work/ipe/cam_generated_h" <<EOF
#define CAMERA_COMPILE_TIME "$(date -u +%FT%TZ)"
#define CAMERA_COMPILE_HOST "y900"
#define CAMERA_CC_VERSION "clang"
EOF
build_extra ipe camera_qcs9100 CAMERA_KERNEL_ROOT="$ROOT/y900/ipe" CAMERA_ARCH=qcs9100 \
	KCFLAGS="-iquote $work/ipe -Wno-error=format-truncation"

# Fail the build if any out-of-tree module has a mismatched struct module size.
ref_mod="$lib/kernel/drivers/media/platform/qcom/jpeg/qcom-jenc.ko"
readelf_bin=$(command -v llvm-readelf || command -v readelf)
ref_sz=$("$readelf_bin" -SW "$ref_mod" | awk '{for(i=1;i<=NF;i++) if($i==".gnu.linkonce.this_module" && !s) s=$(i+4)} END{print s}')
[[ -n "$ref_sz" ]] || { echo "ERROR: cannot read this_module size from $ref_mod" >&2; exit 1; }
echo "Verifying .gnu.linkonce.this_module == 0x$ref_sz across all extra/out-of-tree modules..."
for ko in "$lib"/extra/*.ko "$lib/kernel/sound/soc/qcom/qdsp6/snd-q6apm.ko" "$lib/kernel/sound/soc/qcom/qdsp6/q6apm-dai.ko"; do
	[[ -f "$ko" ]] || continue
	sz=$("$readelf_bin" -SW "$ko" | awk '{for(i=1;i<=NF;i++) if($i==".gnu.linkonce.this_module" && !s) s=$(i+4)} END{print s}')
	if [[ "$sz" != "$ref_sz" ]]; then
		echo "ABI MISMATCH: $ko has this_module=0x${sz:-none} != kernel 0x$ref_sz" >&2
		exit 1
	fi
done

if command -v depmod >/dev/null; then
	depmod -b "$stage" -ae -F "$BUILD_DIR/System.map" "$REL"
fi

# Generate the initramfs with matching modules.
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 \
	-C "$stage" -cf - usr/lib/modules | gzip -n > "$artifacts/modules.tar.gz"
if [[ ${1:-} == --prepare ]]; then
	mv -T "$artifacts/modules.tar.gz" "$modules"
	exit 0
fi

finalize
