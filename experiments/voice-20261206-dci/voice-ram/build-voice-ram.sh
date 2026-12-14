#!/usr/bin/env bash
set -euo pipefail
umask 077
if [[ ${1:-} != --private-mounts ]]; then
    exec unshare --mount --propagation private bash "$0" --private-mounts
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
records=${here%/voice-ram}
project=${records%/build/voice-20261206-dci}
voice=$(tr -d '\r' < "$records/phosh-voice-build-dir.txt")
radio=$(tr -d '\r' < "$records/voice-radio-trial-wsl-dir.txt")
[[ $voice == /opt/salami-build/phosh-adsp-voice-* && $radio == /opt/salami-build/salami-voice-radio-trial.* ]]
published=${SALAMI_VOICE_RAM_PUBLISHED:-0}
case $published in
    0) base_digest=4c5c41bc4c364fee658ae44ee9f693e2db2d5e342aeeb1503b25c4dc58074bfd ;;
    1)
        verification=$records/normal-duplex-20261206
        voice=$(<"$verification/build-directory.txt")
        [[ $voice =~ ^/opt/salami-build/phosh-adsp-voice-[0-9]{8}T[0-9]{6}Z$ ]]
        radio=$voice
        cmp "$verification/SHA256SUMS" "$voice/artifacts/SHA256SUMS"
        cmp "$verification/SOURCES.txt" "$voice/artifacts/SOURCES.txt"
        base_digest=$(awk '$2=="boot-phosh-usb.img" {print $1}' "$verification/SHA256SUMS")
        [[ $base_digest =~ ^[a-f0-9]{64}$ ]]
        ;;
    *) exit 2 ;;
esac
work=$voice/work
obj=$work/kernel-build
src=$work/kernel
base_cpio=$work/initramfs/firstboot.cpio
root=$radio/work/rootfs
records_stock=$project/build/device-backups/PHB110-boot-gpt-20261203T013611Z
release=$(<"$obj/include/config/kernel.release")
[[ $release == 7.3.5-salami-phosh-adsp-voice ]]
base_boot=$radio/artifacts/boot-phosh-usb.img
printf '%s  %s\n' "$base_digest" "$base_boot" | sha256sum --check --strict
(cd "$radio/artifacts" && sha256sum --quiet --check --strict SHA256SUMS)
grep -Fx 'CONFIG_INITRAMFS_FORCE=y' "$obj/.config"

scratch=$(mktemp -d /dev/shm/salami-voice-ram.XXXXXXXX)
build=phb110-voice-ram-$(date -u +%Y%m%dT%H%M%SZ)
if [[ ${SALAMI_VOICE_RAM_STORE:-memory} == workspace ]]; then
    out=$here/$build
    mkdir -m 700 -- "$out"
else
    out=$(mktemp -d "/dev/shm/$build.XXXXXXXX")
fi
observe=${SALAMI_VOICE_RAM_OBSERVE:-0}
wait_lte=${SALAMI_VOICE_RAM_WAIT_LTE:-0}
retry_ims=${SALAMI_VOICE_RAM_RETRY_IMS:-0}
carrier_call=${SALAMI_VOICE_RAM_CARRIER_CALL:-0}
tx_logging_fix=${SALAMI_VOICE_RAM_TX_LOGGING_FIX:-0}
[[ $tx_logging_fix == 0 || ( $tx_logging_fix == 1 && $carrier_call == selected ) ]]
[[ $published == 0 || ( $tx_logging_fix == 0 && $carrier_call == selected ) ]]
[[ $carrier_call == 0 || $carrier_call == 1 || $carrier_call == selected ]]
[[ $wait_lte == 0 || $observe == 1 ]]
[[ $retry_ims == 0 || ( $observe == 1 && $wait_lte == 0 ) ]]
[[ $carrier_call == 0 || $retry_ims == 1 ]]
output_record=$here/voice-ram-output-path.txt
if [[ $observe == 1 ]]; then
    output_record=$here/voice-ram-observe-output-path.txt
fi
if [[ $carrier_call == 1 ]]; then
    output_record=$here/voice-ram-carrier-output-path.txt
elif [[ $carrier_call == selected ]]; then
    output_record=$here/voice-ram-selected-output-path.txt
fi
cleanup() {
    if mountpoint -q "$base_cpio"; then umount "$base_cpio"; fi
    if mountpoint -q "$obj"; then umount "$obj"; fi
    if mountpoint -q "$scratch/lower"; then umount "$scratch/lower"; fi
    if mountpoint -q "$scratch"; then umount "$scratch"; fi
    rmdir -- "$scratch"
}
trap cleanup EXIT
mount -t tmpfs -o mode=0700,size=2500m tmpfs "$scratch"
mkdir "$scratch"/{lower,upper,work,files}
sha256sum "$base_cpio" "$obj/.config" "$obj/arch/arm64/boot/Image" "$base_boot" > "$scratch/base.sha256"
printf '%s\n' "$build" > "$out/build-id.txt"
printf '%s\n' phb110-ubuntu-userdata-20261205T050700Z > "$scratch/files/voice-base-build"
python3 "$project/scripts/make-ufs-trial-layout.py" "$records_stock" > "$out/ufs-layout"
[[ $(wc -l < "$out/ufs-layout") -eq 6 ]]

payload=$scratch/files/payload
install -d "$payload/usr/lib/modules" "$payload/usr/lib/salami" \
    "$payload/etc/systemd/system/timers.target.wants" "$payload/etc/udev/rules.d"
cp -a -- "$root/usr/lib/modules/$release" "$payload/usr/lib/modules/"
test -s "$payload/usr/lib/modules/$release/modules.dep"
for module in fs/overlayfs/overlay drivers/phy/qualcomm/phy-qcom-qmp-ufs; do
    module=$payload/usr/lib/modules/$release/kernel/$module.ko
    [[ $(modinfo -F vermagic "$module") == "$release "* && -z $(modinfo -F depends "$module") ]]
done
firmware=usr/lib/firmware/qcom/sm8550
for file in salamisnd-tplg.bin salami/vcpm-cal-400c.bin salami/vcpm-cal-400d.bin; do
    install -D -m 644 "$root/$firmware/$file" "$payload/$firmware/$file"
done
(cd "$payload/$firmware"; sha256sum --check --strict "$radio/artifacts/VOICE-FIRMWARE-SHA256SUMS")
if [[ $published == 1 ]]; then
    ims_program=$root/usr/lib/salami/check-ims
    audio_program=$root/usr/lib/salami/voice-audio
else
    ims_program=$project/scripts/check-salami-ims.py
    audio_program=$project/scripts/salami-voice-audio.py
fi
install -m 755 "$ims_program" "$payload/usr/lib/salami/check-ims"
install -m 755 "$audio_program" "$payload/usr/lib/salami/voice-audio"
install -D -m 755 "$root/usr/bin/amixer" "$payload/usr/bin/amixer"
install -D -m 755 "$root/usr/sbin/alsactl" "$payload/usr/sbin/alsactl"
if [[ $tx_logging_fix == 1 ]]; then
    kd=sound/soc/qcom/qdsp6
    mkdir -p "$scratch/module-src/sound/soc/qcom"
    cp -a "$src/$kd" "$scratch/module-src/sound/soc/qcom/"
    cp "$src/sound/soc/qcom/common.h" "$scratch/module-src/sound/soc/qcom/"
    patch --batch --fuzz=0 --directory="$scratch/module-src" -p1 < "$project/patches/salami-voice-tx-logging.patch"
    make -s -C "$obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$scratch/module-src/$kd" -j6 snd-q6apm.ko
    replacement=$scratch/module-src/$kd/snd-q6apm.ko
    target=$payload/usr/lib/modules/$release/kernel/$kd/snd-q6apm.ko
    [[ $(modinfo -F vermagic "$replacement") == "$(modinfo -F vermagic "$target")" ]]
    [[ $(modinfo -F depends "$replacement") == "$(modinfo -F depends "$target")" ]]
    if grep -Eq 'snd[-_]q6apm\.ko' "$work/initramfs/rootfs.list"; then
        echo 'The early initramfs also contains the audio module' >&2
        exit 1
    fi
    aarch64-linux-gnu-strip --strip-debug -o "$target" "$replacement"
fi
if [[ $published == 1 ]]; then
    kd=sound/soc/qcom/qdsp6
    (cd "$root"; sha256sum -c --strict "$verification/published-voice.sha256")
    git -C "$src" apply --reverse --check "$project/patches/salami-voice-tx-logging.patch"
fi
if [[ $tx_logging_fix == 1 || $published == 1 ]]; then
    (cd "$payload"; sha256sum "usr/lib/modules/$release/kernel/$kd/snd-q6apm.ko" usr/lib/salami/voice-audio) > "$out/voice-tx-module.sha256"
    for utility in aplay arecord; do
        install -D -m 755 "$root/usr/bin/$utility" "$payload/usr/bin/$utility"
    done
fi
install -m 644 "$here/"salami-voice-ram-return.{timer,service} "$payload/etc/systemd/system/"
ln -s ../salami-voice-ram-return.timer "$payload/etc/systemd/system/timers.target.wants/"
if [[ $observe == 1 ]]; then
    dcm_source=$project/build/voice-20261205/dcm-qrtr-trace.c
    aarch64-linux-gnu-gcc -O2 -Wall -Wextra -Werror -fPIC -shared -Wl,-z,relro,-z,now \
        -o "$payload/usr/lib/salami/dcm-qrtr-observe.so" "$dcm_source" -ldl
    install -m 755 "$here/observe-ims-boot.sh" "$payload/usr/lib/salami/observe-ims-boot"
    install -m 644 "$here/salami-ims-boot-observe.service" "$payload/etc/systemd/system/"
    install -D -m 644 "$here/salami-81voltd-observe.conf" \
        "$payload/etc/systemd/system/81voltd.service.d/90-salami-ims-observe.conf"
    mkdir -p "$payload/etc/systemd/system/ModemManager.service.wants"
    ln -s ../salami-ims-boot-observe.service \
        "$payload/etc/systemd/system/ModemManager.service.wants/salami-ims-boot-observe.service"
    sh -n "$here/observe-ims-boot.sh"
fi
if [[ $wait_lte == 1 ]]; then
    sh -n "$here/wait-for-registered-qrtr.sh"
    install -m 755 "$here/wait-for-registered-qrtr.sh" "$payload/usr/lib/salami/wait-for-registered-qrtr"
    install -m 644 "$here/salami-81voltd-wait-lte.conf" \
        "$payload/etc/systemd/system/81voltd.service.d/91-salami-wait-lte.conf"
fi
if [[ $retry_ims == 1 ]]; then
    units=$payload/etc/systemd/system
    for program in field-return.sh field-retake-collect.sh retry-cancelled-ims.py; do
        sed "s/phb110-voice-ram-20261206T035440Z/$build/g" "$here/$program" \
            > "$payload/usr/lib/salami/$program"
        chmod 755 "$payload/usr/lib/salami/$program"
    done
    install -d "$units/salami-voice-ram-return.service.d" "$units/multi-user.target.wants"
    cat > "$units/salami-voice-ram-return.service.d/80-guarded-reset.conf" <<'UNIT'
[Service]
ExecStart=
ExecStart=/usr/lib/salami/field-return.sh run
UNIT
    install -m 644 "$here/salami-ims-retry-field.service" "$units/"
    ln -s ../salami-ims-retry-field.service "$units/multi-user.target.wants/"
fi
if [[ $carrier_call != 0 ]]; then
    if [[ $carrier_call == selected ]]; then
        dial=$records/mm-ims-dial-selected-20261206
        call_observer=$project/scripts/observe-salami-outgoing-call.py
        dial_digest=d43f6e75c85543ad0eebbdbaf3374e3b7c0d576920e061f31a819a9484dc778d
        dial_config=salami-selected.conf
        install -D -m 644 "$dial/salami-voice-number.tmpfiles" "$payload/usr/lib/tmpfiles.d/salami-voice-number.conf"
    else
        dial=$records/mm-ims-dial-10000-20261206
        call_observer=$dial/observe-carrier-call.py
        dial_digest=22ba6fe9c649ac881822108d3cccd3953bd35e1a2d321f0139a1b6b12d89c3ed
        dial_config=salami-10000.conf
    fi
    (cd "$dial"; sha256sum --check --strict SHA256SUMS)
    if [[ $published == 1 ]]; then
        (cd "$root"; sha256sum -c --strict "$verification/published-modem.sha256")
        install -D -m 755 "$root/usr/sbin/ModemManager" "$payload/usr/sbin/ModemManager"
    else
        printf '%s  %s\n' "$dial_digest" "$dial/ModemManager" | sha256sum --check --strict
        install -D -m 755 "$dial/ModemManager" "$payload/usr/sbin/ModemManager"
        install -D -m 644 "$dial/$dial_config" "$units/ModemManager.service.d/95-$dial_config"
    fi
    install -m 755 "$call_observer" "$payload/usr/lib/salami/observe-carrier-call"
    install -m 644 "$dial/salami-carrier-observe.service" "$units/"
    ln -s ../salami-carrier-observe.service "$units/multi-user.target.wants/"
fi
cat > "$payload/etc/udev/rules.d/60-salami-ufs-read-only.rules" <<'RULE'
ACTION=="add", SUBSYSTEM=="block", KERNELS=="1d84000.ufshc", ATTR{ro}=="0", RUN+="/usr/sbin/blockdev --setro %N"
RULE
tar --numeric-owner --owner=0 --group=0 --sort=name -cpf "$scratch/files/upper.tar" -C "$payload" .
(cd "$scratch/files" && sha256sum upper.tar) > "$scratch/files/SHA256SUMS"
cp "$scratch/files/SHA256SUMS" "$out/upper-manifest.txt"

fastboot_reboot=$scratch/files/salami-fastboot
aarch64-linux-gnu-gcc -static -Os -s "$project/scripts/initramfs/reboot-fastboot.c" -o "$fastboot_reboot"
awk -v init="$project/scripts/initramfs/ufs-trial-init.sh" -v id="$out/build-id.txt" '
    $2=="/init" {$3=init; ++i}
    $2=="/etc/build-id" {$3=id; ++b}
    $2!="/etc/root-partlabel" {print}
    END {if (i!=1 || b!=1) exit 1}
' "$work/initramfs/rootfs.list" > "$scratch/files/ramfs.list"
moddir=$payload/usr/lib/modules/$release/kernel
cat >> "$scratch/files/ramfs.list" <<EOF
file /etc/ufs-layout $out/ufs-layout 0400 0 0
file /etc/voice-base-build $scratch/files/voice-base-build 0400 0 0
file /bin/overlay.ko $moddir/fs/overlayfs/overlay.ko 0400 0 0
file /bin/phy-qcom-qmp-ufs.ko $moddir/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko 0400 0 0
file /bin/salami-fastboot $fastboot_reboot 0755 0 0
file /bin/userdata-root $here/userdata-voice-root.sh 0400 0 0
dir /voice-payload 0700 0 0
file /voice-payload/upper.tar $scratch/files/upper.tar 0400 0 0
file /voice-payload/SHA256SUMS $scratch/files/SHA256SUMS 0400 0 0
EOF
sh -n "$project/scripts/initramfs/ufs-trial-init.sh"
sh -n "$here/userdata-voice-root.sh"
"$work/initramfs/gen_init_cpio" -t 0 "$scratch/files/ramfs.list" > "$scratch/files/voice.cpio"

mount --bind "$obj" "$scratch/lower"
mount -o remount,bind,ro "$scratch/lower"
mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/work" "$obj"
mount --bind "$scratch/files/voice.cpio" "$base_cpio"
make -s -C "$src" O="$obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= -j4 Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$scratch/files/voice.cpio"
cmp "$obj/.config" "$scratch/lower/.config"
cmp "$obj/Module.symvers" "$scratch/lower/Module.symvers"
image=$obj/arch/arm64/boot/Image
dtb=$scratch/lower/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
[[ $(<"$obj/include/config/kernel.release") == "$release" ]]
cat "$image" "$dtb" > "$scratch/files/Image-dtb"
boot=$out/boot-voice-ram.img
python3 "$work/mkbootimg/mkbootimg.py" --header_version 4 --kernel "$scratch/files/Image-dtb" \
    --os_version 13.0.0 --os_patch_level 2026-04 --output "$boot"
python3 "$work/avb/avbtool.py" add_hash_footer --image "$boot" --partition_name boot \
    --partition_size 201326592 --algorithm NONE --salt d95f0c937d2fdf92096f4a6e9f813258 \
    --prop com.android.build.boot.os_version:13 \
    --prop 'com.android.build.boot.fingerprint:qti/kalama/kalama:13/TP1A.220905.001/1775634070652:user/release-keys' \
    --prop com.android.build.boot.security_patch:2026-04-01
ln -s boot-voice-ram.img "$out/boot.img"
python3 "$work/avb/avbtool.py" verify_image --image "$out/boot.img" | tee "$out/avb.txt"
rm -- "$out/boot.img"
cp "$image" "$out/Image-voice-ram"
cp "$obj/.config" "$out/kernel.config"
cp "$radio/artifacts/SOURCES.txt" "$out/SOURCES.txt"
printf 'voice-ram-base-boot-sha256=%s\n' "$base_digest" >> "$out/SOURCES.txt"
if [[ $tx_logging_fix == 1 ]]; then
    sha256sum "$project/patches/salami-voice-tx-logging.patch" "$src/$kd/audioreach.c" "$obj/Module.symvers" >> "$out/SOURCES.txt"
fi
sha256sum "$here/"{build-voice-ram.sh,userdata-voice-root.sh,salami-voice-ram-return.timer,salami-voice-ram-return.service} \
    "$project/scripts/initramfs/ufs-trial-init.sh" >> "$out/SOURCES.txt"
if [[ $observe == 1 ]]; then
    sha256sum "$dcm_source" "$here/"{observe-ims-boot.sh,salami-ims-boot-observe.service,salami-81voltd-observe.conf} \
        "$ims_program" >> "$out/SOURCES.txt"
fi
if [[ $wait_lte == 1 ]]; then
    sha256sum "$here/"{wait-for-registered-qrtr.sh,salami-81voltd-wait-lte.conf} >> "$out/SOURCES.txt"
fi
if [[ $retry_ims == 1 ]]; then
    sha256sum "$here/"{field-return.sh,field-retake-collect.sh,retry-cancelled-ims.py,salami-ims-retry-field.service} >> "$out/SOURCES.txt"
fi
if [[ $carrier_call != 0 ]]; then
    if [[ $published == 1 ]]; then
        cat "$verification/published-modem.sha256" >> "$out/SOURCES.txt"
    else
        sha256sum "$dial/"{ModemManager,modemmanager-salami-ims-dial.patch} "$dial/$dial_config" >> "$out/SOURCES.txt"
    fi
    sha256sum "$dial/salami-carrier-observe.service" "$call_observer" "$audio_program" >> "$out/SOURCES.txt"
    if [[ $carrier_call == selected ]]; then
        sha256sum "$dial/salami-voice-number.tmpfiles" >> "$out/SOURCES.txt"
    fi
fi
umount "$base_cpio"
umount "$obj"
sha256sum --check --strict "$scratch/base.sha256"
(cd "$out" && sha256sum -- * > "$scratch/checks" && mv "$scratch/checks" SHA256SUMS && sha256sum --check --strict SHA256SUMS)
printf '%s\n' "$out" > "$output_record"
printf 'RAM voice boot artifacts: %s\n' "$out"
