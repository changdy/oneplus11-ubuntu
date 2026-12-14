#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# != 3 && $# != 4 ]]; then
    echo 'usage: bash start-window.sh BASE_WINDOW_TGZ ORIGINAL_MODEL_TGZ NEW_RESULTS_DIR [--prepare-only]' >&2
    exit 2
fi
[[ $# == 3 || $4 == --prepare-only ]]
[[ $# == 4 || $EUID == 0 ]]
source "$(dirname "$(realpath -e -- "$0")")/selection.sh"
base=$(realpath -e -- "$1")
original=$(realpath -e -- "$2")
results=$(realpath -m -- "$3")
bundle=$(dirname "$(realpath -e -- "$0")")
[[ $results != *,* && $bundle != *,* ]]
printf '%s  %s\n' 23e973878e0525b47bebcc0b72c07e894e9b8bc0ece5e758e738b87a3fdc239a "$base" |
    sha256sum -c --strict
printf '%s  %s\n' d10d56ddebc31a5a67ee75bc073d7790f0a6e64bc23dca6ec9b0f3c9cce88e4c "$original" |
    sha256sum -c --strict
(cd "$bundle" && sha256sum -c --strict --quiet SHA256SUMS)
mkdir -- "$results"
work=$(mktemp -d "${TMPDIR:-/var/tmp}/salami-immich-htp.XXXXXXXX")
cleanup() {
    local status=$?
    trap - EXIT
    rm -rf -- "$work" || status=1
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tar -xzf "$base" -C "$work"
cd "$work"
sha256sum -c --strict --quiet SHA256SUMS
tar -xzf "$original"
legacy="$work/buffalo-l-v2-bionic-probe"
(cd "$legacy" && sha256sum -c --strict --quiet SHA256SUMS)
mkdir payload/immich
cp -- "$bundle/payload/buffalo-ort" "$legacy/payload/detection.u8" "$legacy/payload/recognition.u8" payload/immich/
mv -- "$legacy/payload/lib" "$legacy/payload/models" payload/immich/
cp -a -- "$bundle/payload/models/." payload/immich/models/
cp -a -- "$bundle/payload/inputs" payload/immich/
install -m 755 -- "$bundle/run-models-in-window.sh" run-models-in-window.sh
install -m 644 -- "$bundle/selection.sh" selection.sh
grep -Fxq 'bash ./run-android-probe.sh live "$payload"' run-rootpd-and-htp.sh
sed 's|bash ./run-android-probe.sh live|bash ./run-models-in-window.sh live|' \
    run-rootpd-and-htp.sh > run-rootpd-and-buffalo.sh
grep -Fxq '    bash ./run-rootpd-and-htp.sh payload' android-live-window.sh
sed 's|bash ./run-rootpd-and-htp.sh payload|bash ./run-rootpd-and-buffalo.sh payload|' \
    android-live-window.sh > buffalo-live-window.sh
bash -n run-rootpd-and-buffalo.sh
bash -n buffalo-live-window.sh
bash -n run-models-in-window.sh
if [[ $# == 4 ]]; then
    echo "Window staging and three manifests verified at $(date -Iseconds)" | tee "$results/staging.log"
    exit
fi

export SALAMI_BUFFALO_RESULTS=$results
export SALAMI_BUFFALO_TASK="$task_selection" SALAMI_BUFFALO_VARIANT="$variant" SALAMI_BUFFALO_PROFILE="$profile"
export SALAMI_BUFFALO_CONFIG="$config" SALAMI_BUFFALO_MODE="$mode" SALAMI_BUFFALO_DUMP="$dump"
printf 'mode=%s task=%s variant=%s config=%s profile=%s dump=%s\n' \
    "$mode" "$task_selection" "$variant" "$config" "$profile" "$dump" >"$results/selection"
printf 'BUFFALO_WINDOW_START=%s\n' "$(date -Iseconds)" | tee "$results/window.log"
set +e
bash ./buffalo-live-window.sh 2>&1 | tee -a "$results/window.log"
statuses=("${PIPESTATUS[@]}")
set -e
printf 'BUFFALO_WINDOW_END=%s WINDOW_EXIT=%s LOG_EXIT=%s\n' \
    "$(date -Iseconds)" "${statuses[0]}" "${statuses[1]}" | tee -a "$results/window.log"
(( statuses[0] == 0 && statuses[1] == 0 ))
