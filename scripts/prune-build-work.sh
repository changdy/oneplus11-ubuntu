#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob

apply=0
if [[ ${1:-} == --apply ]]; then
    apply=1
    shift
fi
if [[ $# != 1 ]]; then
    echo 'Usage: bash scripts/prune-build-work.sh [--apply] RETIRED_BUILD_DIRECTORY' >&2
    exit 2
fi

build=$(realpath -e -- "$1")
artifacts=$build/artifacts
manifest=$artifacts/SHA256SUMS
if [[ $build == / || $build == *[!a-zA-Z0-9_./+-]* ||
      -L $artifacts || -L $manifest || ! -s $manifest ]]; then
    echo 'Expected a completed build with a local artifacts/SHA256SUMS.' >&2
    exit 1
fi

required=(build-id.txt SOURCES.txt kernel.config)
if [[ -f $artifacts/boot-phosh-usb.img ]]; then
    packages=("$artifacts"/linux-image-*.deb)
    [[ ${#packages[@]} == 1 ]] || { echo 'Expected one matching Phosh kernel package.' >&2; exit 1; }
    required+=(boot-phosh-usb.img rootfs.tar.xz packages.tsv "${packages[0]##*/}")
else
    required+=(boot-ramprobe.img)
fi
for name in "${required[@]}"; do
    if [[ ! -f $artifacts/$name || -L $artifacts/$name ]] ||
       ! awk -v name="$name" 'substr($0, 67) == name { found=1 } END { exit !found }' "$manifest"; then
        printf 'Missing artifact or checksum entry: %s\n' "$name" >&2
        exit 1
    fi
done

mounts=$(findmnt -rn -o TARGET)
targets=()
for target in "$build/work/kernel-build" "$build/work/rootfs"; do
    if [[ -L $target ]] || { [[ -e $target ]] && [[ ! -d $target || $(realpath -e -- "$target") != "$target" ]]; }; then
        printf 'Unexpected cleanup path: %s\n' "$target" >&2
        exit 1
    fi
    [[ -d $target ]] || continue
    if awk -v path="$target" '$0 == path || index($0, path "/") == 1 { found=1 } END { exit !found }' <<< "$mounts"; then
        printf 'Unmount the filesystem under %s before cleanup.\n' "$target" >&2
        exit 1
    fi
    targets+=("$target")
done
if (( ${#targets[@]} == 0 )); then
    echo 'No expanded rootfs or kernel build objects found.'
    exit 0
fi

du -xsh -- "${targets[@]}"
if (( ! apply )); then
    echo 'Preview only. Use --apply after retiring this build and stopping its tests.'
    exit 0
fi

(cd -- "$artifacts" && sha256sum --check --strict --quiet SHA256SUMS)
rm -rf --one-file-system --preserve-root=all -- "${targets[@]}"
printf 'Retained checked artifacts in %s\n' "$artifacts"
