#!/usr/bin/env bash
set -euo pipefail
umask 077
if [[ $# != 4 && $# != 5 ]]; then
    echo "usage: bash start-window.sh BASE_TGZ BIONIC_PAYLOAD NEW_RESULTS CLIENT_HOOK [--prepare-only]" >&2
    exit 2
fi
[[ $# == 4 || $5 == --prepare-only ]]
[[ $# == 5 || $EUID == 0 ]]
source_dir=$(dirname "$(realpath -e -- "$0")")
base=$(realpath -e -- "$1")
service=$(realpath -e -- "$2")
results=$(realpath -m -- "$3")
hook=$(realpath -e -- "$4")
[[ $results != *,* && $service != *,* && -f $hook ]]
printf '%s  %s\n' 23e973878e0525b47bebcc0b72c07e894e9b8bc0ece5e758e738b87a3fdc239a "$base" |
    sha256sum -c --strict
(cd "$service" && sha256sum -c --strict --quiet SHA256SUMS)
mkdir -- "$results"
work=$(mktemp -d "${TMPDIR:-/var/tmp}/salami-immich-service.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 1' HUP INT TERM
tar -xzf "$base" -C "$work"
cd "$work"
sha256sum -c --strict --quiet SHA256SUMS
install -m 755 "$source_dir/run-in-window.sh" run-in-window.sh
grep -Fxq 'bash ./run-android-probe.sh live "$payload"' run-rootpd-and-htp.sh
sed 's|bash ./run-android-probe.sh live|bash ./run-in-window.sh live|' run-rootpd-and-htp.sh > run-rootpd-and-service.sh
grep -Fxq '    bash ./run-rootpd-and-htp.sh payload' android-live-window.sh
sed 's|bash ./run-rootpd-and-htp.sh payload|bash ./run-rootpd-and-service.sh payload|' android-live-window.sh > service-window.sh
for script in run-in-window.sh run-rootpd-and-service.sh service-window.sh; do
    bash -n "$script"
done
if [[ $# == 5 ]]; then
    echo "Root PD and Bionic service manifests verified" | tee "$results/staging.log"
    exit
fi
export SALAMI_IMMICH_RESULTS=$results SALAMI_IMMICH_BIONIC=$service SALAMI_IMMICH_CLIENT_HOOK=$hook
bash ./service-window.sh 2>&1 | tee "$results/window.log"
