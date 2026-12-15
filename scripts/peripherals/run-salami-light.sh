#!/usr/bin/env bash
# Start the listener only on explicit request. Subscribe to one source at a time.
set -euo pipefail
umask 077
export LC_ALL=C
cd "$(dirname "$0")/.."
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

has_ssc() {
    qrtr-lookup 400 | awk '$1 == 400 && $4 == 5 {found = 1} END {exit !found}'
}

measure() {
    LD_LIBRARY_PATH="$PWD/bin" python3 -IB bin/check-salami-light.py \
        --ssccli "$PWD/bin/ssccli" --seconds "$seconds"
}

mode=${1:-sample}
seconds=${2:-120}
if [[ $mode == survey ]]; then seconds=${2:-10}; fi
if (( $# > 2 )) || [[ ! $mode =~ ^(attach|sample|stage|direct|survey)$ || ! $seconds =~ ^[1-9][0-9]{0,3}$ ]] ||
    (( seconds < 2 || seconds > 3600 )) || { [[ $mode == survey ]] && (( seconds > 60 )); }; then
    echo "Usage: $0 [sample|stage|attach|direct] [2..3600 seconds] or survey [2..60 seconds per source]" >&2
    exit 2
fi
if [[ $EUID != 0 || $(pwd -P) != /run/salami-als.* || $(stat -c %u:%a .) != 0:700 ||
      $(findmnt -no FSTYPE -T .) != tmpfs ]] || ! grep -azxq oneplus,salami /proc/device-tree/compatible; then
    echo "Expected a private PHB110 /run/salami-als.* trial directory" >&2
    exit 2
fi
sha256sum --quiet -c SHA256SUMS
evidence=()
if [[ $mode == survey && ${SALAMI_SSC_EARLY:-} == 1 ]]; then
    evidence=(--boot-evidence)
fi
if [[ $mode == sample ]] || has_ssc; then
    if [[ $mode == survey ]]; then
        LD_LIBRARY_PATH="$PWD/bin" python3 -IB bin/check-salami-light.py \
            --ssccli "$PWD/bin/ssccli" --seconds "$seconds" --survey "${evidence[@]}"
        exit
    fi
    measure
    exit
fi

# Restrict attachment to known PHB110 kernels and their matching DTs.
notes=$(sha256sum /sys/kernel/notes)
check_pair() {
    # The embedded DT was populated after linking this kernel.
    printf '%s %s\0' "${notes%% *}" "$1" |
        cmp -s - /sys/firmware/devicetree/base/oneplus,salami-voice-pair || {
            echo "PHB110 USB/voice DT mismatch. Refusing FastRPC attachment." >&2
            exit 2
        }
    echo "Detected PHB110 USB/voice kernel and matching DT" >&2
}
case ${notes%% *} in
    27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395) ;;
    6f022bc0f701d6b11bcf9d39a787663391acbc2948f9fc9af8c22cd68f161c7e)
        check_pair 8d56e838df8654df6847afb37fd57009b7341c4e5c673773ed9f52d02e125976 ;;
    4c3546952b7600e4aa5916a49f773c1f0d777fe22097da469f132b8b4bb78a44)
        check_pair 72d1dc9a052787a73ab272818f5d4bd08ec84e8ea037f718a1080a969ce370d8 ;;
    ec2df0bb5eb94f2c22ba97e3507a28ccc9df3f3a4155fbcced757c8f11e5e4b0)
        grep -azxq sleepstate /proc/device-tree/smp2p-adsp/sleepstate/qcom,entry-name
        echo "Detected PHB110 SSC trial kernel and sleepstate entry" >&2
        ;;
    *) echo "Unknown kernel. Refusing FastRPC attachment." >&2; exit 2 ;;
esac
sha256sum --quiet -c - <<'SHA'
e8087043291a00b847b0eb681c759df7e9965494540e1b1440aff01ced209509  /lib/firmware/qcom/sm8550/oneplus/salami/adsp.mdt
SHA
if [[ $mode == stage ]]; then
    python3 -IB bin/stage-salami-ssc-live.py
    exit
fi
exec 9>/run/salami-als.lock
flock -n 9
if [[ ! -c /dev/fastrpc-adsp ]] || fuser -s /dev/fastrpc-adsp; then
    echo "ADSP FastRPC is missing or already in use. Leaving existing clients alone." >&2
    exit 2
fi
unit=${PWD##*/}-sensors
if [[ $mode == direct || $mode == survey ]]; then
    flags=()
    budget=$((seconds + 150))
    if [[ $mode == survey ]]; then
        flags+=(--survey "${evidence[@]}")
        budget=$((seconds * 7 + 60))
    fi
    launch=()
    if [[ $mode == survey && ${SALAMI_SSC_EARLY:-} == 1 ]]; then
        # SHA256SUMS in the one-boot package also covers the local snapshot.
        grep -q '  live/sensors/persist/registry/sns_irq$' SHA256SUMS
        grep -q '  live/dsp/adsp/libsns_direct_channel_skel.so$' SHA256SUMS
        read -r elapsed _ </proc/uptime
        echo "SSC staged at uptime $elapsed s"
        if (( ${elapsed%%.*} >= 28 )) || fuser -s /dev/fastrpc-adsp; then
            echo "Missed the early SSC window or ADSP became busy. Skipping." >&2
            exit 2
        fi
        # A transient service otherwise waits for basic.target. Do not
        # make any boot target or other consumer wait for this experiment.
        launch+=(-p DefaultDependencies=no -p Conflicts=shutdown.target -p Before=shutdown.target)
    else
        python3 -IB bin/stage-salami-ssc-live.py --direct
    fi
    exec systemd-run --quiet --collect --wait --pipe --unit="$unit" \
        "${launch[@]}" \
        -p ProtectSystem=strict -p ProtectHome=yes -p "ReadWritePaths=$PWD/live/sensors/persist" \
        -p NoNewPrivileges=yes -p CapabilityBoundingSet= -p UMask=0077 \
        -p RuntimeMaxSec="${budget}s" -p MemoryMax=96M -p LimitFSIZE=12582912 \
        /usr/bin/python3 -IB "$PWD/bin/check-salami-light.py" --seconds "$seconds" --direct-root "$PWD/live" "${flags[@]}"
fi
python3 -IB bin/stage-salami-ssc-live.py
log=$PWD/rpc.log
systemd-run --quiet --collect --unit="$unit" \
    -p ProtectSystem=strict -p ProtectHome=yes -p "ReadWritePaths=$PWD/live/sensors/persist" \
    -p NoNewPrivileges=yes -p CapabilityBoundingSet= -p UMask=0077 \
    -p RuntimeMaxSec="$((seconds + 160))s" -p MemoryMax=96M -p LimitFSIZE=12582912 \
    -p "StandardOutput=file:$log" -p StandardError=inherit \
    "$PWD/bin/hexagonrpcd" -f /dev/fastrpc-adsp -d adsp -s -R "$PWD/live"
trap 'systemctl stop "$unit" 2>/dev/null || true' EXIT
trap 'exit 2' INT TERM HUP
for ((i=0; i<120; ++i)); do
    if has_ssc; then
        measure
        exit
    fi
    systemctl is-active --quiet "$unit" || break
    sleep 1
done
echo "ADSP did not publish SSC service 400. See $log" >&2
exit 2
