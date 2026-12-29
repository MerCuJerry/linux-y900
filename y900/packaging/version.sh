# SPDX-License-Identifier: GPL-2.0-only
_build_dir=${BUILD_DIR:-.build/loom10}
[[ $_build_dir = /* ]] || _build_dir="$startdir/../../../$_build_dir"
read -r _kernel_release < "$_build_dir/include/config/kernel.release" || return 1
if [[ ! $_kernel_release =~ ^[[:alnum:]_.+-]+$ ]]; then
    printf 'Invalid kernel release: %s\n' "$_kernel_release" >&2
    return 1
fi
# Sort packages by UTC commit time.
read -r _timestamp _commit < "$_build_dir/y900-commit" || return 1
_stamp=$(date -u -d "@$_timestamp" +%Y%m%d%H%M%S) || return 1
_base=${_kernel_release%%-tb522fu*}
pkgver=${_base/-rc/rc}.r${_stamp}.g${_commit:0:12}
