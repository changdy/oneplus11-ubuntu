#!/bin/sh
set -eu

stage=prepare
finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        printf 'SALAMI_IMX890_SCENE_QEMU_PASS\n'
    else
        printf 'SALAMI_IMX890_SCENE_QEMU_FAIL stage=%s status=%s\n' "$stage" "$status"
    fi
    poweroff -f
    sleep 30
}
trap finish EXIT

stage=tools
/camera/media-ctl --version
/camera/v4l2-ctl --version
/camera/v4l2-ctl --help-streaming | grep -q -- '--stream-skip'

stage=module-abi
loaded=
while read -r file module; do
    insmod "/camera/$file"
    test -d "/sys/module/$module"
    loaded="$module $loaded"
done < /camera/stream-modules
for module in $loaded; do
    rmmod "$module"
    test ! -d "/sys/module/$module"
done

stage=frame-check
. /camera/imx890-capture-frame.sh
pattern_file=/run/imx890-test-pattern
printf '0\n' > "$pattern_file"
stride=5120
size=$((stride * 3072))
camera_media() {
    case $3 in
        -e)
            case $4 in
                'imx890 1-001a') printf '/dev/v4l-subdev1\n' ;;
                msm_vfe0_video0) printf '/dev/video0\n' ;;
                *) return 1 ;;
            esac
            ;;
        -l|-V) printf '%s\n' "$4" >> /run/imx890-test-links ;;
        *) return 1 ;;
    esac
}
camera_v4l2() {
    case $3 in
        --set-ctrl=test_pattern=*)
            printf '%s\n' "${3##*=}" > "$pattern_file"
            [ "$scenario:${3##*=}" != pattern-write-fails:2 ]
            ;;
        --set-fmt-video=width=4096,height=3072,pixelformat=pBAA)
            fmt=pBAA
            [ "$scenario" != wrong-format ] || fmt=BG10
            printf 'Width/Height : 4096/3072\nPixel Format : '\''%s'\''\n' "$fmt"
            printf 'Bytes per Line : %s\nSize Image : %s\n' "$stride" "$size"
            ;;
        *) return 1 ;;
    esac
}
write_pattern_rows() {
    dest=$1
    shift
    for row in "$@"; do
        awk 'BEGIN { for (i = 0; i < 5120; ++i) printf "%c", (i < 2560 ? 32 : 224) }' |
            dd of="$dest" bs="$stride" seek="$row" conv=notrunc 2>/dev/null || return 1
    done
}

camera_read_frame() {
    if [ "$(cat "$pattern_file")" = 0 ]; then
        [ "$scenario" != scene-timeout ] || return 124
        truncate -s "$size" "$2" || return 1
        if [ "$scenario" = stale-pattern ]; then
            write_pattern_rows "$2" 768 1536 2304 || return 1
        fi
        return 0
    fi
    test "$(cat "$pattern_file")" = 2 || return 1
    case $scenario in
        capture-timeout) return 124 ;;
        truncated) truncate -s "$((size - 1))" "$2" ;;
        flat) truncate -s "$size" "$2" ;;
        centre-only)
            truncate -s "$size" "$2" || return 1
            write_pattern_rows "$2" 1536
            ;;
        only-padding)
            truncate -s "$size" "$2" || return 1
            for row in 768 1536 2304; do
                awk 'BEGIN { for (i = 0; i < 256; ++i) printf "%c", 224 }' |
                    dd of="$2" bs=1 seek="$((stride * row + 5120))" conv=notrunc 2>/dev/null || return 1
            done
            ;;
        colour-bars|padded-bars|stale-pattern|scene-timeout)
            truncate -s "$size" "$2" || return 1
            write_pattern_rows "$2" 768 1536 2304
            ;;
        *) return 1 ;;
    esac
}
check_clean() {
    test "$(cat "$pattern_file")" = 0
    set -- /run/imx890-raw.*
    test ! -e "$1"
}

for scenario in wrong-format pattern-write-fails capture-timeout truncated flat centre-only stale-pattern scene-timeout only-padding; do
    if [ "$scenario" = only-padding ]; then
        stride=5376
        size=$((stride * 3072))
    fi
    if imx890_capture_frame /dev/media0 'imx890 1-001a'; then
        printf 'Unexpected acceptance of %s\n' "$scenario"
        exit 1
    fi
    check_clean
    printf 'Rejected %s and cleared temporary frame and test pattern\n' "$scenario"
done
for stride in 5120 5376; do
    size=$((stride * 3072))
    scenario=colour-bars
    imx890_capture_frame /dev/media0 'imx890 1-001a'
    check_clean
done
grep -Fx '"msm_csiphy2":1->"msm_csid0":0[1]' /run/imx890-test-links >/dev/null
grep -Fx '"msm_csid0":1->"msm_vfe0_rdi0":0[1]' /run/imx890-test-links >/dev/null
