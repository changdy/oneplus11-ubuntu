#!/bin/sh
# Collect SSC evidence in a temporary Salami RAM boot.
set -eu
export LC_ALL=C
umask 077
evidence=/run/evidence/ssc.txt
payload=/opt/salami-ssc
runtime=/run/salami-ssc
daemon=
light_client=
led=
torch_owned=0
. /bin/salami-ssc-sampling

record() {
    read -r uptime _ < /proc/uptime
    printf '[%ss] %s\n' "$uptime" "$*" >> "$evidence"
    printf 'salami: SSC %s\n' "$*" > /dev/kmsg
}

finish() {
    status=$?
    trap - EXIT
    torch_off || status=1
    for pid in "$light_client" "$daemon"; do
        [ -n "$pid" ] || continue
        kill -TERM "$pid" 2>/dev/null || :
        for attempt in 1 2; do
            kill -0 "$pid" 2>/dev/null || break
            sleep 1
        done
        kill -KILL "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
    done
    record "capture status $status"
    touch /run/evidence/ssc-complete
    exit "$status"
}

trap finish EXIT
trap 'exit 1' HUP INT TERM

if ! tr '\000' '\n' < /proc/device-tree/compatible | grep -Fxq oneplus,salami; then
    record 'capture skipped on non-Salami hardware'
    exit 0
fi

adsp_running() {
    [ -c /dev/fastrpc-adsp ] || return 1
    for device in /sys/class/remoteproc/*; do
        [ -r "$device/name" ] || continue
        [ "$(cat "$device/name")" = adsp ] && [ "$(cat "$device/state")" = running ] && return 0
    done
    return 1
}

stage_sensor_platform() (
    socinfo=$runtime/socinfo
    debug=$runtime/soc-debug
    mkdir "$socinfo" "$debug" || exit 1
    if [ "$(cat /sys/devices/soc0/soc_id 2>/dev/null)" != 519 ] ||
       [ ! -r /sys/devices/soc0/revision ]; then
        record 'SM8550 SoC ID or revision was unavailable'
        exit 1
    fi
    if ! /bin/busybox mount -t debugfs -o ro,nodev,nosuid,noexec debugfs "$debug"; then
        record 'could not mount the read-only SoC information source'
        exit 1
    fi
    trap '/bin/busybox umount "$debug"' EXIT
    info=$debug/qcom_socinfo
    if ! platform_id=$(cat "$info/hardware_platform" 2>/dev/null) ||
       ! subtype_id=$(cat "$info/hardware_platform_subtype" 2>/dev/null) ||
       ! version=$(cat "$info/platform_version" 2>/dev/null); then
        record 'hardware platform, subtype, or version was unavailable'
        exit 1
    fi
    case $version in
        ''|*[!0-9]*) record 'invalid hardware platform version'; exit 1 ;;
    esac

    # Translate the SoC numbers to the Android soc0 names used by the
    # registry selectors. Version and subtype ID stay in decimal form.
    case $platform_id in
        8) platform=MTP ;;
        11) platform=QRD ;;
        *) record "unrecognized hardware platform ID $platform_id"; exit 1 ;;
    esac
    case $platform:$subtype_id in
        MTP:0) subtype=Unknown ;;
        MTP:1) subtype=charm ;;
        MTP:2) subtype=strange ;;
        MTP:3) subtype=strange_2a ;;
        QRD:0) subtype=QRD ;;
        QRD:1) subtype=SKUAA ;;
        QRD:2) subtype=SKUF ;;
        QRD:3) subtype=SKUAB ;;
        QRD:5) subtype=SKUG ;;
        *) record "unrecognized $platform subtype ID $subtype_id"; exit 1 ;;
    esac
    /bin/busybox umount "$debug" || exit 1
    trap - EXIT
    if ! cp /sys/devices/soc0/soc_id /sys/devices/soc0/revision "$socinfo" ||
       ! printf '%s\n' "$platform" > "$socinfo/hw_platform" ||
       ! printf '%s\n' "$subtype" > "$socinfo/platform_subtype" ||
       ! printf '%s\n' "$subtype_id" > "$socinfo/platform_subtype_id" ||
       ! printf '%s\n' "$version" > "$socinfo/platform_version"; then
        record 'could not stage SSC platform fields'
        exit 1
    fi
    record "SSC platform $platform, subtype $subtype ($subtype_id), version $version"
)

until adsp_running; do
    read -r uptime _ < /proc/uptime
    if [ "${uptime%.*}" -ge 40 ]; then
        record 'ADSP FastRPC did not become ready'
        exit 1
    fi
    sleep 1
done

mkdir "$runtime"
cp -a "$payload/config/." "$runtime"
if [ ! -s "$runtime/sensors/config/json.lst" ]; then
    record 'stock sensor configuration list missing from RAM payload'
    exit 1
fi
manifest_checksum=$(/bin/busybox sha256sum "$runtime/sensors/config/json.lst")
record "stock sensor configuration list SHA-256 ${manifest_checksum%% *}"
stage_sensor_platform

record 'ADSP running, attaching sensor file service'
"$payload/bin/hexagonrpcd" -f /dev/fastrpc-adsp -d adsp -s -R "$runtime" \
    > "$runtime/hexagonrpc.log" 2>&1 &
daemon=$!

while :; do
    if ! kill -0 "$daemon" 2>/dev/null; then
        record 'sensor file service exited before discovery'
        exit 1
    fi
    /bin/busybox timeout -k 1 3 "$payload/bin/ld.so" --library-path "$payload/lib" \
        "$payload/bin/qrtr-lookup" 400 > "$runtime/lookup.txt" 2>/dev/null || :
    if grep -Eq '^[[:space:]]*400[[:space:]]' "$runtime/lookup.txt"; then
        record 'QRTR service 400 registered'
        grep -E '^[[:space:]]*400[[:space:]]' "$runtime/lookup.txt" >> "$evidence"
        break
    fi
    read -r uptime _ < /proc/uptime
    if [ "${uptime%.*}" -ge 100 ]; then
        record 'QRTR service 400 did not register'
        awk '/[Ff]ail|[Ee]rror|[Dd]enied/ { ++errors }
             /for writing/ { ++writes }
             END { printf "file service log: %d error lines, %d write requests\n", errors, writes }' \
            "$runtime/hexagonrpc.log" >> "$evidence"
        exit 1
    fi
    sleep 1
done

exec_ssc_cli() {
    exec /bin/busybox timeout -k 1 "$3" "$payload/bin/ld.so" --library-path "$payload/lib" \
        "$payload/bin/ssccli" --sensor="$1" --timeout="$2"
}

result=0
measure_acceleration || result=1
measure_light || result=1
exit "$result"
