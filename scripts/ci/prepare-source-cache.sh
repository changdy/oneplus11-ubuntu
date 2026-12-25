#!/usr/bin/env bash
# Prepare bare Git repositories matching the pinned upstream commits in scripts/build.sh
# so SALAMI_SOURCE_CACHE can satisfy build.sh fetches without repeating large downloads.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: $0 CACHE_DIR [--with-audio]" >&2
    exit 2
fi

with_audio=0
if [[ ${2:-} == --with-audio ]]; then
    with_audio=1
elif [[ -n ${2:-} ]]; then
    echo "Unknown option: $2" >&2
    exit 2
fi

project=$(cd -- "$(dirname -- "$0")/../.." && pwd)
build_sh=$project/scripts/build.sh
cache_dir=$(realpath -m -- "$1")
mkdir -p -- "$cache_dir"

read_pin() {
    local key=$1 value
    value=$(sed -nE "s/^${key}=([0-9a-f]{40})$/\\1/p" "$build_sh")
    if [[ ! $value =~ ^[0-9a-f]{40}$ ]]; then
        echo "Failed to parse ${key} from ${build_sh}" >&2
        exit 1
    fi
    printf '%s\n' "$value"
}

fetch_bare() {
    local name=$1 url=$2 commit=$3
    local repo=$cache_dir/${name}.git
    if [[ -d $repo ]] && git -C "$repo" cat-file -e "${commit}^{commit}" 2>/dev/null; then
        echo "Cache hit: ${name} (${commit:0:12})"
        return 0
    fi
    echo "Fetching bare cache: ${name} (${commit:0:12}) from ${url}"
    rm -rf -- "$repo"
    git init -q --bare "$repo"
    git -C "$repo" config uploadpack.allowAnySHA1InWant true
    git -C "$repo" config uploadpack.allowReachableSHA1InWant true
    local attempt
    for attempt in 1 2 3; do
        if git -C "$repo" fetch --depth=1 --no-tags "$url" "$commit"; then
            break
        fi
        if [[ $attempt == 3 ]]; then
            echo "Failed to fetch ${name} (${commit}) after 3 attempts" >&2
            exit 1
        fi
        sleep $((attempt * 5))
    done
    git -C "$repo" update-ref refs/heads/pinned FETCH_HEAD
    git -C "$repo" cat-file -e "${commit}^{commit}"
}

kernel_commit=$(read_pin kernel_commit)
mkbootimg_commit=$(read_pin mkbootimg_commit)
avb_commit=$(read_pin avb_commit)

fetch_bare kernel https://github.com/denialwm/linux-perpetua.git "$kernel_commit"
fetch_bare mkbootimg https://android.googlesource.com/platform/system/tools/mkbootimg "$mkbootimg_commit"
fetch_bare avb https://android.googlesource.com/platform/external/avb "$avb_commit"

if [[ $with_audio == 1 ]]; then
    audio_commit=$(read_pin audio_commit)
    fetch_bare audioreach-topology https://github.com/linux-msm/audioreach-topology.git "$audio_commit"
fi

echo "Source cache ready at ${cache_dir}"
