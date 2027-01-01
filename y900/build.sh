#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Build and package the kernel and modules with a prebuilt initramfs.
set -euo pipefail
if (( $# > 1 )); then
	echo "Usage: $0 [INITRAMFS]" >&2
	exit 2
fi

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$ROOT"
BUILD_DIR=$(realpath -m -- "${BUILD_DIR:-$ROOT/.build/loom10}")
if [[ $BUILD_DIR == "$ROOT" ]]; then
	echo "Build directory must differ from the source root" >&2
	exit 1
fi

initramfs=$(realpath -e -- "${1:-$ROOT/.build/initramfs.cpio.gz}")
gzip -t -- "$initramfs"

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

OUT=$(realpath -m -- "${OUT:-$ROOT/artifacts}")
if [[ $OUT == "$ROOT" || $OUT == "$BUILD_DIR" ]]; then
	echo "Artifact directory must differ from the source and build directories" >&2
	exit 1
fi
mkdir -p "$OUT"
exec 9<"$OUT"
flock -n 9 || { echo "Artifact directory already in use: $OUT" >&2; exit 1; }

command -v depmod >/dev/null || { echo "Missing required tool: depmod" >&2; exit 1; }
stage="$work/stage"
artifacts="$work/artifacts"
mkdir -p "$artifacts"

configure_kernel() {
	if [[ ! $initramfs -ef $INIT ]]; then
		cp -- "$initramfs" "$work/initramfs.cpio.gz"
		mv -T "$work/initramfs.cpio.gz" "$INIT"
	fi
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
}

build_kernel() {
	local hash
	"${kmake[@]}" Image modules
	cmp "$INIT" "$BUILD_DIR/usr/initramfs_inc_data"
	printf '%s\n' "$commit_info" > "$BUILD_DIR/y900-commit"

	llvm-objcopy -O binary --only-section=.BTF "$BUILD_DIR/vmlinux" "$work/vmlinux.btf"
	test -s "$work/vmlinux.btf"
	hash=$(sha256sum "$work/vmlinux.btf")
	echo "vmlinux .BTF SHA256: ${hash%% *}"
}

module_size() {
	"$readelf_bin" -SW "$1" | awk '{
		for (i = 1; i <= NF; i++)
			if ($i == ".gnu.linkonce.this_module") print $(i + 4)
	}'
}

# A fresh MO= per module prevents reuse of objects from an incompatible
# configuration even when vermagic is unchanged.
build_extra() {
	local dir=$1 module=$2
	shift 2
	"${kmake[@]}" M="$ROOT/y900/$dir" MO="$work/$dir" "$@" modules
	install -Dm644 "$work/$dir/$module.ko" "$lib/extra/$module.ko"
}

build_external_modules() {
	build_extra gaze tb522fu_gaze
	build_extra aon-cam tb522fu_aon_cam
	# Rear main OV13B10 sensor. Its DT graph is static in the board DTB, so the
	# module only needs to bind before qcom_camss is asked to build the media graph.
	# Keep CONFIG_VIDEO_OV13B10 disabled: the in-tree driver is ACPI-only and uses
	# the same i2c driver name, while this board needs the TXD module below.
	build_extra camera/rear-main tb522fu_rear_capture

	# Optional TB522FU stock audio modules. Read the calibration blobs directly
	# from the input directory without copying them into the source tree.
	local AUDIO_INPUTS=${Y900_AUDIO_INPUTS:-$ROOT/y900/audio/private}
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
	cat > "$work/ipe/cam_generated_h" <<-EOF
	#define CAMERA_COMPILE_TIME "$(date -u +%FT%TZ)"
	#define CAMERA_COMPILE_HOST "y900"
	#define CAMERA_CC_VERSION "clang"
	EOF
	build_extra ipe camera_qcs9100 CAMERA_KERNEL_ROOT="$ROOT/y900/ipe" CAMERA_ARCH=qcs9100 \
		KCFLAGS="-iquote $work/ipe -Wno-error=format-truncation"
}

install_modules() {
	# Install all modules before checking dependencies.
	"${kmake[@]}" INSTALL_MOD_PATH="$stage/usr" INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
	[ -L "$lib/build" ] && unlink "$lib/build"

	# Use an in-tree module before any optional replacements are installed.
	local ref_mod ref_sz ko sz
	read -r ref_mod < "$lib/modules.order"
	ref_sz=$(module_size "$lib/$ref_mod")
	[[ -n $ref_sz ]] || { echo "Cannot read this_module size from $ref_mod" >&2; exit 1; }

	build_external_modules

	# Fail the build if any out-of-tree module has a mismatched struct module size.
	for ko in "$lib"/extra/*.ko "$lib/kernel/sound/soc/qcom/qdsp6"/{snd-q6apm,q6apm-dai}.ko; do
		[[ -f "$ko" ]] || continue
		sz=$(module_size "$ko")
		if [[ "$sz" != "$ref_sz" ]]; then
			echo "ABI MISMATCH: $ko has this_module=0x${sz:-none} != kernel 0x$ref_sz" >&2
			exit 1
		fi
	done

	# The target kmod hook owns generated indexes.
	depmod -n -b "$stage/usr" -ae -F "$BUILD_DIR/System.map" "$release" > /dev/null
}

package_kernel() {
	# Older makepkg releases override CARCH from the environment.
	printf '%s\n' 'source /etc/makepkg.conf' 'CARCH=aarch64' 'PKGEXT=.pkg.tar.zst' \
		> "$work/makepkg.conf"
	(
		cd "$ROOT/y900/packaging/linux-y900"
		# Runtime dependencies belong on the target.
		MODULES_STAGE="$stage" BUILD_DIR="$BUILD_DIR" PKGDEST="$artifacts" BUILDDIR="$work" \
			CARCH=aarch64 PKGEXT=.pkg.tar.zst makepkg --config "$work/makepkg.conf" \
			--nodeps --nocheck --nosign
	)
}

publish_artifacts() {
	local boot fw_stage fw_path file
	local -a files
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
		files+=(linux-y900-*-aarch64.pkg.tar.zst)
		sha256sum "${files[@]}" > SHA256SUMS
		sha256sum -c SHA256SUMS
		for file in "${files[@]}" SHA256SUMS; do
			mv -fT -- "$file" "$OUT/$file"
		done
	)
}

configure_kernel
build_kernel
read -r release < "$BUILD_DIR/include/config/kernel.release"
lib="$stage/usr/lib/modules/$release"
readelf_bin=$(command -v llvm-readelf || command -v readelf)
install_modules
package_kernel
publish_artifacts
