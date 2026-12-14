#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
scratch=$1
root=$scratch/root
[[ "$scratch" = /opt/salami-build/iris-udev-20261212.* && -d "$root" ]]
mount -t proc -o nosuid,nodev,noexec proc "$root/proc"
mount --bind "$scratch/osrelease" "$root/proc/sys/kernel/osrelease"
mount --bind "$scratch/boot-id" "$root/proc/sys/kernel/random/boot_id"
chroot "$root" /usr/bin/udevadm verify /run/udev/rules.d/60-persistent-v4l.rules
chroot "$root" /bin/sh -n /run/salami-iris-udev/identify

base=/sys/devices/platform/soc@0
decoder=$base/aa00000.video-codec/video4linux/video14
encoder=$base/aa00000.video-codec/video4linux/video28
camera=$base/bb00000.camera/video4linux/video30
unknown=$base/aa00000.video-codec/video4linux/video29

for index in 0 1; do
    case "$index" in
        0) path=$decoder; kind=decoder ;;
        1) path=$encoder; kind=encoder ;;
    esac
    chroot "$root" /run/salami-iris-udev/identify "qcom-iris-$kind" "$index" \
        > "$scratch/helper-$index.arm64"
    cmp "$scratch/querycap-$index.arm64" "$scratch/helper-$index.arm64"
    log=$scratch/udev259-$kind.log
    QEMU_SET_ENV=LD_PRELOAD=/fixtures/sysfs-fixture.so,SYSTEMD_COLORS=0 \
        chroot "$root" /usr/bin/udevadm test --action=add "$path" > "$log" 2>&1
    grep -F "skipping execution of '/run/salami-iris-udev/identify qcom-iris-$kind $index'" "$log"
    grep -F "ID_PATH=platform-aa00000.video-codec" "$log"
    grep -F "DEVLINKS=/dev/v4l/by-path/platform-aa00000.video-codec-video-index$index" "$log"
    if grep -Fq 'v4l_id /dev/video' "$log"; then exit 1; fi
done
printf 'ARM64 259 dry-run matches both events; direct helper output agrees with v4l_id.\n'

native_test()
{
    local name=$1 action=$2 path=$3
    log=$scratch/native-$name.log
    if ! chroot "$root" /usr/bin/sh -c '
        LD_PRELOAD=/fixtures/native-sysfs-fixture.so SYSTEMD_COLORS=0 \
            exec /usr/local/bin/udevadm test --action="$1" "$2"
    ' sh "$action" "$path" > "$log" 2>&1; then
        tail -n 35 "$log" >&2
        exit 1
    fi
}

expect()
{
    if ! grep -Eq "$1" "$log"; then
        printf '%s: missing %s\n' "$log" "$1" >&2
        tail -n 35 "$log" >&2
        exit 1
    fi
}

reject()
{
    if grep -Eq "$1" "$log"; then
        printf '%s: unexpected %s\n' "$log" "$1" >&2
        grep -E "$1" "$log" >&2
        exit 1
    fi
}

native_fallback()
{
    local name=$1 action=$2 path=$3 started=$4
    native_test "$name" "$action" "$path"
    expect "Starting '([^']*/)?v4l_id /dev/$(basename "$path")'"
    reject '^ID_V4L_|^SALAMI_IRIS_IDENTIFIED='
    if [[ "$started" = yes ]]; then
        expect "Starting '/run/salami-iris-udev/identify "
        expect "Process '/run/salami-iris-udev/identify .*failed with exit code 1"
    else
        reject "Starting '/run/salami-iris-udev/identify "
    fi
    printf 'PASS fallback %s, vendor v4l_id ran\n' "$name"
}

printf 'Import execution and failure matrix with native udev '
chroot "$root" /usr/local/bin/udevadm --version
for index in 0 1; do
    case "$index" in
        0) path=$decoder; card=Decoder ;;
        1) path=$encoder; card=Encoder ;;
    esac
    for operation in add change; do
    native_test "$card-$operation" "$operation" "$path"
    expect "^SALAMI_IRIS_IDENTIFIED=$operation$"
    expect "Process '/run/salami-iris-udev/identify .* succeeded"
    reject "Starting '([^']*/)?v4l_id "
    grep '^ID_V4L_' "$log" > "$scratch/event-$index.properties"
    cmp "$scratch/querycap-$index.arm64" "$scratch/event-$index.properties"
    expect '^ID_PATH=platform-aa00000\.video-codec$'
    expect '^ID_PATH_TAG=platform-aa00000_video-codec$'
    expect "^DEVLINKS=/dev/v4l/by-path/platform-aa00000\.video-codec-video-index$index$"
    if [[ $operation = add ]]; then expect 'GROUP 44'; else reject 'GROUP 44'; fi
    expect '^(CURRENT_)?TAGS=.*:uaccess:'
    expect '^(CURRENT_)?TAGS=.*:seat:'
    expect '^COLORD_DEVICE=1$'
    expect '^COLORD_KIND=camera$'
    printf 'PASS %s %s, static properties, by-path, vendor group behavior, tags and colord\n' "$card" "$operation"
    done
done

native_fallback wrong-parent add "$camera" no
expect '^DEVLINKS=/dev/v4l/by-path/platform-bb00000\.camera-video-index0$'
native_fallback wrong-name add "$unknown" no
native_fallback other-camera-change change "$camera" no
native_fallback bind-event bind "$decoder" no
native_test remove-event remove "$decoder"
reject "Starting '([^']*/)?(v4l_id|identify) "
printf 'PASS original remove path skips both imports\n'

arm=$root/run/salami-iris-udev/boot-id
mv "$arm" "$arm.saved"
native_fallback unarmed add "$decoder" no
printf 'different-boot\n' > "$arm"
native_fallback stale-boot add "$decoder" yes
native_fallback stale-boot-change change "$encoder" yes
mv "$arm.saved" "$arm"

perturb()
{
    local name=$1 path=$2 value=$3 should_start=$4
    cp "$path" "$scratch/guard.saved"
    printf '%b' "$value" > "$path"
    native_fallback "$name" add "$decoder" "$should_start"
    # Preserve the inode of files mounted into the test proc.
    cat "$scratch/guard.saved" > "$path"
}

perturb wrong-index "$root$decoder/index" '7\n' yes
perturb wrong-modalias "$root$base/aa00000.video-codec/modalias" \
    'of:Nvideo-codecT(null)Cqcom,sm8650-iris\n' no
perturb wrong-build-id "$root/sys/module/qcom_iris/notes/.note.gnu.build-id" 'bad' yes
perturb wrong-kernel "$scratch/osrelease" 'different-kernel\n' yes
perturb wrong-project "$root/sys/firmware/devicetree/base/chosen/fdt-handoff/stock-bootargs" \
    'oplusboot.prjname=22812\000' yes

vendor=$root/usr/lib/udev/rules.d/60-persistent-v4l.rules
cp "$vendor" "$scratch/vendor.saved"
printf '\n# changed\n' >> "$vendor"
native_fallback changed-vendor-rules add "$decoder" yes
cat "$scratch/vendor.saved" > "$vendor"
vendor_helper=$root/usr/lib/udev/v4l_id
cp "$vendor_helper" "$scratch/vendor-helper.saved"
printf '\n' >> "$vendor_helper"
native_fallback changed-vendor-helper add "$decoder" yes
cat "$scratch/vendor-helper.saved" > "$vendor_helper"

mv "$root/run/udev/rules.d/60-persistent-v4l.rules" "$scratch/withdrawn.rules"
native_fallback overlay-removed add "$decoder" no
expect '^DEVLINKS=/dev/v4l/by-path/platform-aa00000\.video-codec-video-index0$'
printf 'PASS all fixture cases\n'
