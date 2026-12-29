#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Build the kernel, DTB and ABI-matched modules.
set -euo pipefail

if (( $# )); then
	echo "Usage: $0" >&2
	exit 2
fi

source "$(dirname "$0")/common.sh"
command -v depmod >/dev/null || { echo "Missing required tool: depmod" >&2; exit 1; }
stage="$work/stage"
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

"${kmake[@]}" qcom/sm8750-lenovo-y900-acm.dtb vmlinux modules
read -r REL < "$BUILD_DIR/include/config/kernel.release"

# Install all modules before checking dependencies.
"${kmake[@]}" INSTALL_MOD_PATH="$stage/usr" INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
lib="$stage/usr/lib/modules/$REL"
[ -L "$lib/build" ] && unlink "$lib/build"

# Use an in-tree module before any optional replacements are installed.
readelf_bin=$(command -v llvm-readelf || command -v readelf)
module_size() {
	"$readelf_bin" -SW "$1" | awk '{
		for (i = 1; i <= NF; i++)
			if ($i == ".gnu.linkonce.this_module") print $(i + 4)
	}'
}
read -r ref_mod < "$lib/modules.order"
ref_sz=$(module_size "$lib/$ref_mod")
[[ -n $ref_sz ]] || { echo "Cannot read this_module size from $ref_mod" >&2; exit 1; }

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
for ko in "$lib"/extra/*.ko "$lib/kernel/sound/soc/qcom/qdsp6"/{snd-q6apm,q6apm-dai}.ko; do
	[[ -f "$ko" ]] || continue
	sz=$(module_size "$ko")
	if [[ "$sz" != "$ref_sz" ]]; then
		echo "ABI MISMATCH: $ko has this_module=0x${sz:-none} != kernel 0x$ref_sz" >&2
		exit 1
	fi
done

# The target kmod hook owns generated indexes.
depmod -n -b "$stage/usr" -ae -F "$BUILD_DIR/System.map" "$REL" > /dev/null

# CI compresses the entire build directory for the final packaging job.
tar -C "$stage" -cf "$work/modules.tar" "usr/lib/modules/$REL"
mv -T "$work/modules.tar" "$modules"
mv -T "$work/y900-commit" "$BUILD_DIR/y900-commit"
