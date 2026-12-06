#!/bin/sh

# Read the same Bayer phase on three even-numbered rows. Each active group is
# four high bytes and one low-bits byte. Skip the row's DMA padding.
imx890_raw10_blocks() {
    for row in 768 1536 2304; do
        dd if="$1" bs="$2" skip="$row" count=1 2>/dev/null | head -c 5120 | od -An -v -tu1 |
            awk -v row="$row" '
                {
                    for (i = 1; i <= NF; ++i) {
                        if (++byte % 5 != 1) continue
                        sum += $i
                        if (++samples % 64 != 0) continue
                        print row, samples / 64, sum / 64
                        sum = 0
                    }
                }
                END { exit !(byte == 5120 && samples == 1024) }' || return 1
    done
}

# The caller owns this fresh CAMSS graph and provides the packaged tools.
imx890_capture_frame() (
    media=$1
    sensor_entity=$2
    sensor=$(camera_media -d "$media" -e "$sensor_entity") || exit 1
    video=$(camera_media -d "$media" -e msm_vfe0_video0) || exit 1
    case $sensor in /dev/v4l-subdev[0-9]*) ;; *) exit 1 ;; esac
    case $video in /dev/video[0-9]*) ;; *) exit 1 ;; esac

    capture_dir=$(mktemp -d /run/imx890-raw.XXXXXXXX) || exit 1
    frame=$capture_dir/frame
    bars=$capture_dir/bars
    scene=$capture_dir/scene
    pattern=0
    cleanup() {
        result=$?
        trap - EXIT
        if [ "$pattern" -eq 1 ] && ! camera_v4l2 -d "$sensor" --set-ctrl=test_pattern=0; then
            printf 'IMX890 could not clear its test pattern\n'
            result=1
        fi
        rm -f -- "$frame" "$bars" "$scene" || result=1
        rmdir -- "$capture_dir" || result=1
        exit "$result"
    }
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    camera_media -d "$media" -l '"msm_csiphy2":1->"msm_csid0":0[1]' || exit 1
    camera_media -d "$media" -l '"msm_csid0":1->"msm_vfe0_rdi0":0[1]' || exit 1
    for entity in "$sensor_entity" msm_csiphy2 msm_csid0 msm_vfe0_rdi0; do
        camera_media -d "$media" -V "\"$entity\":0[fmt:SBGGR10_1X10/4096x3072]" || exit 1
    done

    formats=$(camera_v4l2 -d "$video" --set-fmt-video=width=4096,height=3072,pixelformat=pBAA --get-fmt-video) || exit 1
    printf '%s\n' "$formats"
    printf '%s\n' "$formats" | grep -Eq 'Width/Height[[:space:]]*:[[:space:]]*4096/3072$' || exit 1
    printf '%s\n' "$formats" | grep -Eq "Pixel Format[[:space:]]*:[[:space:]]*'pBAA'" || exit 1
    stride=$(printf '%s\n' "$formats" | awk '/Bytes per Line/ { print $NF; exit }')
    size=$(printf '%s\n' "$formats" | awk '/Size Image/ { print $NF; exit }')
    case $stride in ''|*[!0-9]*) exit 1 ;; esac
    case $size in ''|*[!0-9]*) exit 1 ;; esac
    if [ "$stride" -lt 5120 ] || [ "$stride" -gt 8192 ] || [ "$size" -ne "$((stride * 3072))" ]; then
        printf 'IMX890 driver returned an unexpected buffer layout\n'
        exit 1
    fi

    capture_blocks() {
        : > "$frame" || return 1
        camera_read_frame "$video" "$frame" || return 1
        bytes=$(stat -c %s "$frame") || return 1
        if [ "$bytes" -ne "$size" ]; then
            printf 'IMX890 frame payload %s bytes, expected %s\n' "$bytes" "$size"
            return 1
        fi
        imx890_raw10_blocks "$frame" "$stride" > "$1"
    }

    # Check the sensor's internal pattern before testing the scene path.
    pattern=1
    camera_v4l2 -d "$sensor" --set-ctrl=test_pattern=2 || exit 1
    capture_blocks "$bars" || exit 1
    awk '
        $2 == 1 { min = max = $3 }
        $3 < min { min = $3 }
        $3 > max { max = $3 }
        $2 == 16 {
            printf "IMX890 pattern row %s contrast %.1f\n", $1, max - min
            if (max - min < 32) failed = 1
        }
        END { exit failed }' "$bars" || {
        printf 'IMX890 test-pattern frame lacked colour-bar variation across three rows\n'
        exit 1
    }
    printf 'IMX890 first RAW10 test-pattern frame verified (%s bytes, stride %s)\n' "$bytes" "$stride"

    camera_v4l2 -d "$sensor" --set-ctrl=test_pattern=0 || exit 1
    pattern=0
    capture_blocks "$scene" || exit 1
    awk '
        NR == FNR { bars[$1, $2] = $3; next }
        $2 == 1 { largest = 0 }
        {
            change = $3 - bars[$1, $2]
            if (change < 0) change = -change
            if (change > largest) largest = change
        }
        $2 == 16 {
            printf "IMX890 scene row %s change from pattern %.1f\n", $1, largest
            if (largest < 16) failed = 1
        }
        END { exit failed }' "$bars" "$scene" || {
        printf 'IMX890 frame did not change across three rows after clearing the test pattern\n'
        exit 1
    }
    printf 'IMX890 RAW10 scene frame changed after clearing the pattern\n'
)
