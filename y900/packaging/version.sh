# SPDX-License-Identifier: GPL-2.0-only
_build_dir=${BUILD_DIR:-.build/loom10}
[[ $_build_dir = /* ]] || _build_dir="$startdir/../../../$_build_dir"
read -r _kernel_release < "$_build_dir/include/config/kernel.release" || return 1
if [[ ! $_kernel_release =~ ^[[:alnum:]_.+-]+$ ]]; then
    printf 'Invalid kernel release: %s\n' "$_kernel_release" >&2
    return 1
fi
pkgver=$(sed -E 's/-rc([0-9]+)/rc\1/; s/-/_/g' <<< "$_kernel_release")
