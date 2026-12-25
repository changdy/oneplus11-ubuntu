#!/usr/bin/env bash
set -euo pipefail

case ${1:-} in
    phb110)
        shift
        cd "$(dirname "$0")/.."
        exec bash scripts/peripherals/build-phb110-mobile.sh "$@"
        ;;
    camera)
        shift
        cd "$(dirname "$0")/.."
        exec bash scripts/peripherals/build-phb110-camera.sh "$@"
        ;;
    modemmanager)
        shift
        cd "$(dirname "$0")/.."
        exec bash scripts/build-salami-modemmanager-reconnect.sh "$@"
        ;;
    voice)
        shift
        cd "$(dirname "$0")/.."
        exec bash scripts/peripherals/build-phb110-voice-modules.sh "$@"
        ;;
    peripherals)
        shift
        cd "$(dirname "$0")/.."
        exec bash scripts/peripherals/build-peripheral-modules.sh "$@"
        ;;
esac

if [[ $# != 2 || ( $1 != probe && $1 != phosh ) ]]; then
    echo 'Usage: bash scripts/build.sh {probe|phosh} NEW_OUTPUT_DIRECTORY' >&2
    echo '       bash scripts/build.sh phb110 BASE GUARD MODULES SPLIT1 K2 PHOSH_WORK HEXAGONRPC DEPS GLIB NEW_OUTPUT' >&2
    echo '       bash scripts/build.sh phb110 --rebuild BASE GUARD USB VOICE INSTALLED K2 PHOSH_WORK HEXAGONRPC DEPS GLIB NEW_OUTPUT' >&2
    echo '       bash scripts/build.sh camera BASE1 STABLE_DIR NEW_LINUX_OUTPUT [--ram|--ram-salami|--ram-rx|--ram-rdi|--ram-lite|--ram-rup|--ram-refill|--ram-stream|--ram-stop|--ram-aux|--ram-perf|--ram-latency|--ram-fast|--ram-still]' >&2
    echo '       bash scripts/build.sh modemmanager UBUNTU_SOURCE_DIR STOCK_ARM64_DEB MESON_ARM64_CROSS_FILE NEW_OUTPUT' >&2
    echo '       bash scripts/build.sh voice BASE REPAIRED_BUILD NEW_OUTPUT' >&2
    echo '       bash scripts/build.sh peripherals PHOSH_BUILD_DIRECTORY NEW_MODULE_DIRECTORY [--hall-runtime]' >&2
    exit 2
fi
profile=$1
export SALAMI_SERVER=${SALAMI_SERVER:-0}
if [[ $SALAMI_SERVER != 0 && ( $SALAMI_SERVER != 1 || $profile != phosh ) ]]; then
    echo 'SALAMI_SERVER=1 requires the phosh profile.' >&2
    exit 2
fi
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
reference=${SALAMI_REFERENCE:-$project/references/oneplus11-mainline-linux}
reference=$(realpath -e -- "$reference")
reference_commit=f0dde104e823232dd484c0087749482767492068
kernel_commit=f2941a66b02ad4e71ca2b219368bac57c8bf8c50
mkbootimg_commit=954bc3ead5e679005fddf3484d247f2557b3c2c9
avb_commit=c92ce4cb9a1b6d20a1bc11b7e5864af9f78615bb
audio_commit=d6bb205aca5f4b8fa6b2f44cf8b5f6a081cbf037
voice_reference_commit=d52d8c6c818c28a68c31a22e41fa967e073d089b
voice_audio=${SALAMI_VOICE_AUDIO:-0}
voice_session=${SALAMI_VOICE_SESSION_TRIAL:-0}
if [[ $voice_session != 0 && ( $voice_session != 1 || $voice_audio != 1 ) ]]; then
    echo 'SALAMI_VOICE_SESSION_TRIAL=1 requires SALAMI_VOICE_AUDIO=1.' >&2
    exit 2
fi
voice_recovery=${SALAMI_VOICE_RECOVERY:-0}
if [[ $voice_recovery != 0 && ( $voice_recovery != 1 || $voice_audio != 1 ) ]]; then
    echo 'SALAMI_VOICE_RECOVERY=1 requires SALAMI_VOICE_AUDIO=1.' >&2
    exit 2
fi
camera_support=${SALAMI_CAMERA:-0}
camera_odm=${SALAMI_CAMERA_ODM_DIR:-}
camera_aux=0
case $camera_support in
    0) ;;
    1)
        if [[ $profile != phosh ]]; then
            echo 'SALAMI_CAMERA=1 requires the phosh profile.' >&2
            exit 2
        fi
        if [[ -n $camera_odm ]]; then
            camera_odm=$(realpath -e -- "$camera_odm")
            for sensor_bin in sunny_s5k3p9 qtech_imx581 qtech_imx709; do
                if [[ ! -s $camera_odm/com.qti.sensormodule.$sensor_bin.bin ]]; then
                    echo "Missing stock sensor module in SALAMI_CAMERA_ODM_DIR: com.qti.sensormodule.$sensor_bin.bin" >&2
                    exit 2
                fi
            done
            camera_aux=1
        else
            echo 'Notice: SALAMI_CAMERA_ODM_DIR is unset; building main camera (IMX890) only.' >&2
        fi
        ;;
    *) echo 'Set SALAMI_CAMERA to 0 or 1.' >&2; exit 2 ;;
esac
nfc_support=${SALAMI_NFC:-0}
if [[ $nfc_support != 0 && ( $nfc_support != 1 || $profile != phosh ) ]]; then
    echo 'SALAMI_NFC=1 requires the phosh profile (set SALAMI_NFC to 0 or 1).' >&2
    exit 2
fi
rpmh_trial=${SALAMI_RPMH_TRIAL:-0}
rpmh_mm_stall_ufs=0
rpmh_mm_boot=0
rpmh_hung_task_timeout=20
rpmh_extra_patches=()

case $rpmh_trial in
    0|1) ;;
    bounded|mm0|mdss|mdss-icc|mdss-panel|mdss-panel-fhd|mm-stall-ufs|mm-boot)
        rpmh_extra_patches=(salami-rpmh-request-lifetime salami-rpmh-bounded-claim)
        case $rpmh_trial in
            mm0) rpmh_extra_patches+=(salami-mm0-keepalive) ;;
            mdss) rpmh_extra_patches+=(salami-mdss-runtime-hold) ;;
            mm-boot)
                # Keep only the interconnect hunk of the older display trial.
                rpmh_mm_boot=1
                rpmh_extra_patches+=(salami-mdss-icc-errors salami-mdss-dsi-boot-fix salami-iris-icc-confirmed-vote)
                ;;
            mdss-icc|mdss-panel|mdss-panel-fhd|mm-stall-ufs)
                rpmh_extra_patches+=(salami-mdss-runtime-hold salami-mdss-icc-errors salami-mdss-probe-resume)
                if [[ $rpmh_trial == mdss-panel* ]]; then
                    rpmh_extra_patches+=(salami-panel-power-readback salami-panel-model-id)
                fi
                if [[ $rpmh_trial == mdss-panel-fhd ]]; then
                    rpmh_extra_patches+=(salami-panel-fhd-trial)
                fi
                ;;
        esac
        if [[ $rpmh_trial == mm-stall-ufs || $rpmh_mm_boot == 1 ]]; then
            rpmh_mm_stall_ufs=1
            rpmh_extra_patches+=(salami-ufs-boot-guard salami-ufs-runtime-guard
                salami-rpmh-mm-stall-guard salami-rpmh-bcm-stall-preflight)
        fi
        if [[ $rpmh_mm_boot == 1 ]]; then
            rpmh_extra_patches+=(salami-rpmh-mm-boot-retry salami-mm-boot-continuity)
        fi
        rpmh_trial=1
        ;;
    *) echo 'Set SALAMI_RPMH_TRIAL to 0, 1, bounded, mm0, mdss, mdss-icc, mdss-panel, mdss-panel-fhd, mm-stall-ufs or mm-boot.' >&2; exit 2 ;;
esac

if [[ $(uname -s) != Linux ]]; then
    echo 'Use a Linux build host.' >&2
    exit 2
fi
case $(uname -m) in
    aarch64) busybox=$(command -v busybox) ;;
    x86_64) busybox=${SALAMI_ARM64_BUSYBOX:?set the path to a static ARM64 BusyBox (see README.md)} ;;
    *) echo 'Use ARM64 or x86-64 Linux.' >&2; exit 2 ;;
esac
busybox=$(realpath -e -- "$busybox")
adsp_source=${SALAMI_ADSP_FIRMWARE_DIR:-}
if [[ -n $adsp_source ]]; then
    adsp_source=$(realpath -e -- "$adsp_source")
    test -s "$adsp_source/ADSP-SHA256SUMS"
fi
case $voice_audio in
    0) ;;
    1)
        if [[ $profile != phosh || -z $adsp_source ]]; then
            echo 'The Salami voice candidate requires a Phosh build with ColorOS 15 ADSP firmware.' >&2
            exit 2
        fi
        voice_reference=$(realpath -e -- "${SALAMI_VOICE_REFERENCE:-$project/references/ubuntu-oneplus-salami}")
        git -c safe.directory="$voice_reference" -C "$voice_reference" cat-file -e "$voice_reference_commit^{commit}"
        ;;
    *) echo 'Set SALAMI_VOICE_AUDIO to 0 or 1.' >&2; exit 2 ;;
esac
radio_source=${SALAMI_PROBE_RADIO_FIRMWARE_DIR:-}
if [[ -n $radio_source ]]; then
    if [[ $profile != probe || -z $adsp_source ]]; then
        echo 'Radio firmware is supported only for the ADSP RAM probe.' >&2
        exit 2
    fi
    radio_source=$(realpath -e -- "$radio_source")
fi
probe_switch() {
    local option=$1 description=$2
    local value=${!option:-0}
    if [[ $value != 0 && $value != 1 ]]; then
        echo "Set $option to 0 or 1." >&2
        return 2
    fi
    if [[ $value == 1 && ( $profile != probe || -z $adsp_source ) ]]; then
        echo "$description requires the ADSP RAM probe." >&2
        return 2
    fi
    echo "$value"
}
keep_usb_awake=$(probe_switch SALAMI_PROBE_USB_KEEP_AWAKE 'The USB runtime PM comparison')
ucsi_log=$(probe_switch SALAMI_PROBE_UCSI_LOG 'UCSI logging')
otg_vbus_log=$(probe_switch SALAMI_PROBE_OTG_VBUS_LOG 'OTG VBUS logging')
if [[ $otg_vbus_log == 1 ]]; then
    ucsi_log=1
fi
output=$(realpath -m -- "$2")
# Kbuild's initramfs file list uses whitespace to separate fields.
if [[ $output == *[!a-zA-Z0-9_./+-]* ]]; then
    echo 'Use an output path made up of letters, digits, dots, underscores, slashes, + or -.' >&2
    exit 2
fi
tools=(aarch64-linux-gnu-gcc gcc git make patch python3 readelf tar dpkg-deb bc bison flex openssl)
if [[ $profile == phosh ]]; then
    if [[ $EUID != 0 || ! -r ${SALAMI_PASSWORD_HASH_FILE:-} ]]; then
        echo 'Phosh builds require root and SALAMI_PASSWORD_HASH_FILE (see README.md).' >&2
        exit 2
    fi
    if [[ -n ${SALAMI_SSH_AUTHORIZED_KEYS_FILE:-} && ! -s $SALAMI_SSH_AUTHORIZED_KEYS_FILE ]]; then
        echo 'SALAMI_SSH_AUTHORIZED_KEYS_FILE must contain an SSH public key.' >&2
        exit 2
    fi
    export SALAMI_PASSWORD_HASH_FILE
    tools+=(mmdebstrap xz zstd)
    if [[ $voice_audio == 0 ]]; then
        tools+=(alsatplg m4)
    fi
fi
for tool in "${tools[@]}"; do
    command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 2; }
done
if [[ $(LC_ALL=C readelf -h "$busybox" | awk '/Machine:/ {print $2}') != AArch64 ]] ||
    [[ $(LC_ALL=C readelf -l "$busybox") == *INTERP* ]]; then
    echo 'BusyBox must be a statically linked ARM64 executable.' >&2
    exit 2
fi
if [[ $profile == phosh && $(uname -m) == x86_64 ]]; then
    if ! grep -qx enabled /proc/sys/fs/binfmt_misc/qemu-aarch64 ||
        ! grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64; then
        echo 'Enable qemu-aarch64 binfmt_misc with the F flag for ARM64 chroots.' >&2
        exit 2
    fi
fi
git -c safe.directory="$reference" -C "$reference" cat-file -e "$reference_commit^{commit}"

min_free_gib=12
[[ $profile != phosh ]] || min_free_gib=24
min_free_gib=${SALAMI_MIN_FREE_GIB:-$min_free_gib}
if [[ ! $min_free_gib =~ ^[1-9][0-9]{0,5}$ ]]; then
    echo 'SALAMI_MIN_FREE_GIB must be a positive integer (up to six digits).' >&2
    exit 2
fi

check_space() {
    local path=$1 available
    available=$(df -B1 --output=avail -- "$path" | tail -n 1)
    if (( available < min_free_gib * 1024 ** 3 )); then
        printf 'Need at least %s GiB free at %s; found %s GiB. See README.md for build storage cleanup.\n' \
            "$min_free_gib" "$path" "$((available / 1024 ** 3))" >&2
        exit 1
    fi
}

check_space "$(dirname -- "$output")"
host_disk=${SALAMI_HOST_DISK_PATH:-}
if [[ -z $host_disk && $(uname -r) == *microsoft* && $project =~ ^(/mnt/[a-z])/ ]]; then
    host_disk=${BASH_REMATCH[1]}
fi
if [[ -n $host_disk ]]; then
    check_space "$host_disk"
fi

# Reserve a fresh directory and publish only after verification succeeds.
if [[ $profile == phosh || -n $adsp_source ]]; then
    mkdir -m 700 -- "$output"
    umask 022
else
    mkdir -- "$output"
fi
work=$output/work
stage=$work/reference
mkdir -p "$stage" "$work/delivery"
extra=$work/initramfs/extra
firmware_path=qcom/sm8550/oneplus/salami
early_config=(CONFIG_USB_STORAGE=y)
variant=$profile
if [[ -n $adsp_source ]]; then
    variant=$profile-adsp
    adsp=$extra/lib/firmware/$firmware_path
    mkdir -p "$adsp"
    (
        cd "$adsp_source/adsp"
        shopt -s nullglob
        segments=(adsp.b[0-9][0-9])
        dtb_segments=(adsp_dtb.b[0-9][0-9])
        test "${#segments[@]}" -gt 0
        test "${#dtb_segments[@]}" -gt 0
        test -s adsp.mdt
        test -s adsp_dtb.mdt
        install -m 644 -t "$adsp" -- adsp.mdt adsp_dtb.mdt "${segments[@]}" "${dtb_segments[@]}"
    )
    (
        cd "$adsp"
        sha256sum -- * | sed 's/  /  adsp\//'
    ) | LC_ALL=C sort -k2 > "$work/delivery/ADSP-SHA256SUMS"
    if ! cmp -s "$work/delivery/ADSP-SHA256SUMS" <(LC_ALL=C sort -k2 "$adsp_source/ADSP-SHA256SUMS"); then
        echo 'The staged ADSP files do not match ADSP-SHA256SUMS.' >&2
        exit 2
    fi
    install -D -m 755 "$project/scripts/initramfs/usb-evidence.sh" "$extra/bin/salami-usb-evidence"
    if [[ $profile == probe ]]; then
        install -D -m 755 "$project/scripts/initramfs/usb-export.sh" "$extra/bin/salami-usb-export"
    fi
    adsp_config=$(grep '^CONFIG_.*=y$' "$project/config/adsp-early.config")
    mapfile -t -O "${#early_config[@]}" early_config <<< "$adsp_config"
    if [[ $profile == phosh ]]; then
        # The phone must power the OTG drive before it can load rootfs modules.
        early_config+=(CONFIG_BATTERY_QCOM_BATTMGR=y)
    fi
fi
if [[ $rpmh_trial == 1 ]]; then
    variant=$variant-rpmh-trial
    # The Salami DT reserves ramoops memory for the console. Keep the RPMh
    # evidence there when a storage stall interrupts the journal or SSH.
    early_config+=(CONFIG_PSTORE=y CONFIG_PSTORE_CONSOLE=y CONFIG_DETECT_HUNG_TASK=y)
fi
if [[ $rpmh_mm_stall_ufs == 1 ]]; then
    if [[ $rpmh_mm_boot == 1 ]]; then
        # The installed Iris v3 handoff requires the original module directory.
        # Keep a distinct build ID even when the release must match.
        if [[ $variant != phosh-adsp-rpmh-trial ]]; then
            variant=$variant-mm-boot
        fi
        early_config+=(CONFIG_INTERCONNECT_QCOM_BCM_VOTER=y)
    else
        variant=$variant-mm-stall-ufs
    fi
    early_config+=(CONFIG_SCSI_UFSHCD=y CONFIG_SCSI_UFSHCD_PLATFORM=y CONFIG_SCSI_UFS_QCOM=y
        CONFIG_QCOM_COMMAND_DB=y CONFIG_QCOM_RPMH=y CONFIG_CMDLINE_FORCE=y)
fi
if [[ $voice_audio == 1 ]]; then
    voice_adsp_sha=$(sha256sum -- "$work/delivery/ADSP-SHA256SUMS" | cut -d ' ' -f 1)
    if [[ $voice_adsp_sha != 97e92fe1bc28926c19419061d0932aa71a5ea264e739b39c0618cbad45ec36ab ]]; then
        echo 'The voice candidate is paired with PHB110_15.0.0.831(CN01) ADSP firmware.' >&2
        exit 2
    fi
    if [[ $voice_session == 1 ]]; then variant=$variant-vcpm1; fi
    variant=$variant-voice
    voice_firmware=$work/salami-voice-firmware
    voice_archive=firmware-oneplus-salami-a15/usr/lib/firmware/qcom/sm8550
    mkdir -- "$voice_firmware"
    git -c safe.directory="$voice_reference" -C "$voice_reference" archive "$voice_reference_commit" -- \
        "$voice_archive/salamisnd-tplg.bin" "$voice_archive/salami/vcpm-cal-400c.bin" \
        "$voice_archive/salami/vcpm-cal-400d.bin" | tar -x --strip-components=6 -C "$voice_firmware"
    (cd "$voice_firmware" && sha256sum --check --strict "$project/config/salami-voice-firmware.sha256")
    cp "$project/config/salami-voice-firmware.sha256" "$work/delivery/VOICE-FIRMWARE-SHA256SUMS"
fi
if [[ $camera_support == 1 ]]; then
    variant=$variant-camera
fi
if [[ $nfc_support == 1 ]]; then
    variant=$variant-nfc
fi
if [[ -n $radio_source ]]; then
    variant=$variant-radio
    wifi=ath12k/WCN7850/hw2.0
    radio_files=("$wifi/amss.bin.zst" "$wifi/m3.bin.zst" "updates/$wifi/board-2.bin"
        qca/hmtbtfw20.tlv.zst qca/hmtnv20.bin.zst qca/hmtnv20.b10f.zst qca/hmtnv20.b112.zst
        regulatory.db regulatory.db.p7s)
    for file in "${radio_files[@]}"; do
        test -s "$radio_source/$file"
        install -D -m 644 "$radio_source/$file" "$extra/lib/firmware/$file"
    done
    (cd "$extra/lib/firmware" && sha256sum -- "${radio_files[@]}") > "$work/delivery/RADIO-SHA256SUMS"
    install -D -m 755 "$project/scripts/initramfs/radio-probe.sh" "$extra/bin/salami-radio-probe"
    radio_cc=aarch64-linux-gnu-gcc
    if [[ $(uname -m) == aarch64 ]]; then
        radio_cc=gcc
    fi
    "$radio_cc" -static -Os -Wall -Wextra -Werror -o "$extra/bin/salami-hci-up" \
        "$project/scripts/initramfs/hci-up.c"
    radio_config=$(grep '^CONFIG_.*=y$' "$project/config/probe-radio.config")
    mapfile -t -O "${#early_config[@]}" early_config <<< "$radio_config"
fi
if [[ $keep_usb_awake == 1 ]]; then
    variant=$variant-usb-keep-awake
    install -D -m 755 "$project/scripts/initramfs/usb-keep-awake.sh" "$extra/bin/salami-usb-keep-awake"
    early_config+=(CONFIG_PM=y CONFIG_USB_DWC3_QCOM=y)
fi
if [[ $ucsi_log == 1 ]]; then
    variant=$variant-ucsi-log
fi
if [[ $otg_vbus_log == 1 ]]; then
    variant=$variant-otg-vbus
    early_config+=(CONFIG_BATTERY_QCOM_BATTMGR=y)
fi
if [[ $profile == phosh || -n $adsp_source ]]; then
    early_config+=(CONFIG_USB_UAS=y CONFIG_EXT4_FS=y)
fi
if [[ $profile == phosh ]]; then
    early_config+=(
        CONFIG_INPUT_UINPUT=y
        CONFIG_PSTORE=y
        CONFIG_PSTORE_RAM=y
        CONFIG_PSTORE_CONSOLE=y
        CONFIG_PSTORE_PMSG=y
        CONFIG_DETECT_HUNG_TASK=y
        CONFIG_SOFTLOCKUP_DETECTOR=y
        CONFIG_WQ_WATCHDOG=y
    )
fi
git -c safe.directory="$reference" -C "$reference" archive "$reference_commit" | tar -xf - -C "$stage"

fetch_commit() {
    local directory=$1 url=$2 commit=$3
    local cache=${SALAMI_SOURCE_CACHE:-}
    if [[ -n $cache ]]; then
        cache=$cache/${directory##*/}.git
        if [[ -d $cache ]]; then
            url=$(realpath -e -- "$cache")
        fi
    fi
    git init -q "$directory"
    git -c safe.directory="$url" -C "$directory" fetch --depth=1 "$url" "$commit"
    git -C "$directory" checkout -q --detach FETCH_HEAD
    [[ $(git -C "$directory" rev-parse HEAD) == "$commit" ]]
}

fetch_commit "$work/kernel" https://github.com/denialwm/linux-perpetua.git "$kernel_commit"
fetch_commit "$work/mkbootimg" https://android.googlesource.com/platform/system/tools/mkbootimg "$mkbootimg_commit"
fetch_commit "$work/avb" https://android.googlesource.com/platform/external/avb "$avb_commit"

patch --batch --forward -d "$stage" -p1 < "$project/patches/usb-root.patch"
patch --batch --forward -d "$stage" -p1 < "$project/patches/salami-usb-gadget-retry.patch"
patch --batch --forward -d "$stage" -p1 < "$project/patches/probe-image-only.patch"
if [[ -n $adsp_source ]]; then
    patch --batch --forward -d "$stage" -p1 < "$project/patches/adsp-probe-evidence.patch"
fi
for config in "${early_config[@]}"; do
    "$work/kernel/scripts/config" --file "$stage/kernel/kernel.config" --enable "${config%=y}"
done
if [[ $profile == phosh ]]; then
    # After switching root, the GPU firmware importer mounts Android vendor read-only.
    "$work/kernel/scripts/config" --file "$stage/kernel/kernel.config" \
        --module EROFS_FS --enable BT_LE --module SND_SOC_TFA987X
    fragments=("$project/config/docker-netfilter.config" "$project/config/phosh-nfs.config")
    fragments+=("$project/config/phosh-apparmor.config")
    if [[ $SALAMI_SERVER == 1 ]]; then
        variant=$variant-server
        fragments+=("$project/config/phosh-server.config")
        if [[ ${SALAMI_NET_SUITE:-1} == 1 ]]; then
            fragments+=("$project/config/phosh-unified-extras.config")
        fi
    fi
    KCONFIG_CONFIG="$stage/kernel/kernel.config" \
        "$work/kernel/scripts/kconfig/merge_config.sh" -m -O "$stage/kernel" \
        "$stage/kernel/kernel.config" "${fragments[@]}"
    # The reference build copies the staged DTS into the kernel tree.
    patch --batch --forward -d "$stage" -p1 < "$project/patches/phosh-torch-name.patch"
    if [[ $camera_support == 1 ]]; then
        "$work/kernel/scripts/config" --file "$stage/kernel/kernel.config" \
            --module VIDEO_IMX890 --module VIDEOBUF2_DMA_CONTIG
        {
            printf '\n#define PHB110_IMX890_CPHY\n#define PHB110_SALAMI_MODE\n#define PHB110_VCM\n'
            cat "$project/config/salami-camera-trial.dtsi"
            if [[ $camera_aux == 1 ]]; then
                printf '\n#define PHB110_S5K3P9\n#define PHB110_IMX581\n#define PHB110_IMX709\n'
                cat "$project/config/salami-camera-aux.dtsi"
            fi
        } >> "$stage/kernel/sm8550-oneplus-salami.dts"
    fi
    if [[ $nfc_support == 1 ]]; then
        "$work/kernel/scripts/config" --file "$stage/kernel/kernel.config" \
            --module NFC --module NFC_NCI --module NFC_NXP_NCI --module NFC_NXP_NCI_I2C
        {
            printf '\n'
            cat "$project/config/salami-nfc-trial.dtsi"
        } >> "$stage/kernel/sm8550-oneplus-salami.dts"
    fi
fi
if [[ $rpmh_mm_stall_ufs == 1 ]]; then
    rpmh_cmdline=$("$work/kernel/scripts/config" --file "$stage/kernel/kernel.config" --state CMDLINE)
    rpmh_cmdline+=' ufs_qcom.salami_no_clk_scaling=1 ufs_qcom.salami_no_clk_gating=1'
    rpmh_cmdline+=' ufs_qcom.salami_no_runtime_pm=1 qcom_rpmh.salami_mm_stall_guard=1'
    if [[ $rpmh_mm_boot == 1 ]]; then
        rpmh_cmdline+=' salami_rpmh_mm_diag=1 qcom_rpmh.salami_mm_late_probe_retry=1'
        rpmh_cmdline+=' icc_bcm_voter.salami_mm_boot_floor=1'
    fi
    "$work/kernel/scripts/config" --file "$stage/kernel/kernel.config" --set-str CMDLINE "$rpmh_cmdline"
fi
sh "$stage/tools/apply-kernel-patches.sh" "$work/kernel"
git -C "$work/kernel" apply "$project/patches/salami-torch-enable-rollback.patch"
phosh_usb_patches=()
if [[ $profile == phosh ]]; then
    # Match the verified USB stack. The NCM flush needs the ordering fix
    # so a late callback cannot reschedule a newer aggregate.
    phosh_usb_patches=(salami-usb-soft-connect salami-usb-831-device
                       salami-usb-repeater-init-unwind salami-usb-role-rollback
                       salami-usb-ncm-flush salami-usb-ncm-retry-order)
    for patch in "${phosh_usb_patches[@]}"; do
        git -C "$work/kernel" apply "$project/patches/$patch.patch"
    done
fi
if [[ $profile == phosh || $rpmh_trial == 1 ]]; then
    "$work/kernel/scripts/config" --file "$stage/kernel/kernel.config" \
        --set-val DEFAULT_HUNG_TASK_TIMEOUT "$rpmh_hung_task_timeout" --set-val BOOTPARAM_HUNG_TASK_PANIC 0
    git -C "$work/kernel" apply "$project/patches/sm8550-mdss-smmu-handoff.patch"
    git -C "$work/kernel" apply "$project/patches/salami-ipa-gsi-irq-lock.patch"
fi
if [[ $profile == phosh && $rpmh_trial == 1 ]]; then
    # Match the PHB110 startup sequence exercised on the installed system.
    "$work/kernel/scripts/config" --file "$stage/kernel/kernel.config" \
        --module SM_DISPCC_8550 --module SM_GPUCC_8550
fi
if [[ $rpmh_trial == 1 ]]; then
    git -C "$work/kernel" apply "$project/patches/salami-rpmh-tcs.patch"
    git -C "$work/kernel" apply "$project/patches/salami-rpmh-irq-drain.patch"
    for patch in "${rpmh_extra_patches[@]}"; do
        if [[ $rpmh_mm_boot == 1 && $patch == salami-mdss-icc-errors ]]; then
            git -C "$work/kernel" apply --include=drivers/interconnect/qcom/icc-rpmh.c \
                "$project/patches/$patch.patch"
            grep -Fq 'ret = qcom_icc_bcm_voter_commit(qp->voter);' \
                "$work/kernel/drivers/interconnect/qcom/icc-rpmh.c"
        else
            git -C "$work/kernel" apply "$project/patches/$patch.patch"
        fi
    done
fi
voice_recovery_patches=()
if [[ $voice_audio == 1 ]]; then
    git -C "$work/kernel" apply --index "$project/patches/salami-voice-audioreach.patch"
    git -C "$work/kernel" apply --index "$project/patches/salami-voice-tx-logging.patch"
    if [[ $voice_session == 1 ]]; then
        git -C "$work/kernel" apply --index "$project/patches/salami-voice-session.patch"
    fi
    if [[ $voice_recovery == 1 ]]; then
        voice_recovery_patches=(salami-voice-graph-guard salami-voice-cal-guard salami-voice-graph-close)
        for patch in "${voice_recovery_patches[@]}"; do
            git -C "$work/kernel" apply --index "$project/patches/$patch.patch"
        done
    fi
    git -C "$work/kernel" apply --index "$project/patches/salami-voice-spf-ready.patch"
elif [[ $profile == phosh ]]; then
    git -C "$work/kernel" apply "$project/patches/salami-q6apm-spf-ready.patch"
    git -C "$work/kernel" apply "$project/patches/salami-q6apm-close-order.patch"
fi
camera_patches=()
if [[ $camera_support == 1 ]]; then
    camera_patches=(phb110-camera-perf salami-imx890-power-up phb110-imx890-cphy
        phb110-imx890-salami-tables phb110-imx890-salami-mode phb110-imx890-rx
        phb110-imx890-rdi phb110-imx890-rup phb110-imx890-stream phb110-imx890-stop)
    if [[ $camera_aux == 1 ]]; then
        camera_patches+=(phb110-camera-aux)
    fi
    camera_patches+=(phb110-camera-latency phb110-camss-unwind phb110-cci-fix)
    for patch in "${camera_patches[@]}"; do
        git -C "$work/kernel" apply "$project/patches/$patch.patch"
    done
fi
nfc_patches=()
if [[ $nfc_support == 1 ]]; then
    nfc_patches=(salami-sn110-transport salami-sn110-cmd-error)
    for patch in "${nfc_patches[@]}"; do
        git -C "$work/kernel" apply "$project/patches/$patch.patch"
    done
fi
if [[ -n $adsp_source ]]; then
    # PMIC GLINK selects the AUX HPD bridge, which calls KMS atomic helpers.
    git -C "$work/kernel" apply "$project/patches/adsp-early-drm-kms.patch"
fi
if [[ $ucsi_log == 1 ]]; then
    git -C "$work/kernel" apply "$project/patches/probe-ucsi-log.patch"
fi
if [[ $otg_vbus_log == 1 ]]; then
    git -C "$work/kernel" apply "$project/patches/probe-otg-vbus-log.patch"
fi
mkdir -p "$work/initramfs"
install -m 755 "$busybox" "$work/initramfs/busybox"
gcc -O2 "$work/kernel/usr/gen_init_cpio.c" -o "$work/initramfs/gen_init_cpio"
ramfs_args=()
if [[ $profile == phosh ]]; then
    mkdir -p "$extra/etc"
    printf '%s\n' salami_phosh_usb > "$extra/etc/root-partlabel"
fi
if [[ -d $extra ]]; then
    ramfs_args+=("$extra")
fi
build_stamp=$(date -u +%Y%m%dT%H%M%SZ)
build_id="${variant}-${reference_commit:0:8}-${build_stamp}"
if [[ $rpmh_mm_boot == 1 && $variant == phosh-adsp-rpmh-trial ]]; then
    build_id="${variant}-mm-boot-${reference_commit:0:8}-${build_stamp}"
fi
kernel_package_version="1+salami${build_stamp}"
sh "$stage/tools/build-ramfs.sh" "$work/initramfs/busybox" "$work/initramfs/gen_init_cpio" \
    "$work/initramfs" "$build_id" "${ramfs_args[@]}"
export MKBOOTIMG=$work/mkbootimg/mkbootimg.py AVBTOOL=$work/avb/avbtool.py
export CROSS_COMPILE=aarch64-linux-gnu-
boot_only=0
if [[ $profile == probe ]]; then
    boot_only=1
fi
SALAMI_BOOT_ONLY=$boot_only SALAMI_KERNEL_PACKAGE_VERSION=$kernel_package_version \
    sh "$stage/tools/build-kernel.sh" "$work/kernel" "$work/kernel-build" "$work/kernel-package" \
    "$work/initramfs/firstboot.cpio" "-salami-$variant"

release="7.3.5-salami-$variant"
kernel_deb=$work/kernel-package/linux-image-$release.deb
test -s "$work/kernel-package/boot.img"
for config in "${early_config[@]}"; do
    if ! grep -Fxq "$config" "$work/kernel-package/kernel.config"; then
        echo "Missing early kernel setting: $config" >&2
        exit 1
    fi
done
if [[ $rpmh_mm_stall_ufs == 1 ]] && ! grep -Fxq "CONFIG_CMDLINE=\"$rpmh_cmdline\"" "$work/kernel-package/kernel.config"; then
    echo 'Missing the UFS and RPMh trial boot arguments in the packaged kernel config.' >&2
    exit 1
fi
if [[ $profile == phosh || $rpmh_trial == 1 ]]; then
    grep -Fxq "CONFIG_DEFAULT_HUNG_TASK_TIMEOUT=$rpmh_hung_task_timeout" "$work/kernel-package/kernel.config"
    grep -Fxq 'CONFIG_BOOTPARAM_HUNG_TASK_PANIC=0' "$work/kernel-package/kernel.config"
fi
if [[ $profile == phosh && $rpmh_trial == 1 ]]; then
    grep -Fxq 'CONFIG_SM_DISPCC_8550=m' "$work/kernel-package/kernel.config"
    grep -Fxq 'CONFIG_SM_GPUCC_8550=m' "$work/kernel-package/kernel.config"
fi
if [[ $profile == probe ]]; then
    [[ $(<"$work/kernel-package/kernel-release.txt") == "$release" ]]
    if grep -q '/etc/root-partlabel' "$work/initramfs/rootfs.list"; then
        echo 'The RAM probe cannot have a root partition selector.' >&2
        exit 1
    fi
    cp "$work/kernel-package/boot.img" "$work/delivery/boot-ramprobe.img"
else
    test -s "$kernel_deb"
    [[ $(dpkg-deb -f "$kernel_deb" Version) == "$kernel_package_version" ]]
    python3 "$project/scripts/verify-phosh-torch.py" "$output" "$work/kernel-package/boot.img"
    for fragment in "${fragments[@]}"; do
        while IFS= read -r config; do
            [[ $config == CONFIG_*=* || $config == '# CONFIG_'*' is not set' ]] || continue
            if ! grep -Fxq "$config" "$work/kernel-package/kernel.config"; then
                echo "Missing kernel setting from $fragment: $config" >&2
                exit 1
            fi
        done < "$fragment"
    done
    if ! grep -Fxq 'CONFIG_BT_LE=y' "$work/kernel-package/kernel.config"; then
        echo 'Missing Bluetooth Low Energy support in the Phosh kernel.' >&2
        exit 1
    fi
    if ! grep -Fxq 'CONFIG_SND_SOC_TFA987X=m' "$work/kernel-package/kernel.config"; then
        echo 'Missing Salami TFA9873 speaker amplifier support.' >&2
        exit 1
    fi
    if ! grep -Fxq 'CONFIG_EROFS_FS=m' "$work/kernel-package/kernel.config" ||
       ! grep -Fxq 'CONFIG_EROFS_FS_ZIP=y' "$work/kernel-package/kernel.config"; then
        echo 'Missing EROFS support for the GPU firmware importer.' >&2
        exit 1
    fi
    if [[ $camera_support == 1 ]]; then
        grep -Fxq 'CONFIG_VIDEO_IMX890=m' "$work/kernel-package/kernel.config"
        grep -Fxq 'CONFIG_VIDEOBUF2_DMA_CONTIG=m' "$work/kernel-package/kernel.config"
        repack=$work/kernel-deb-repack
        rm -rf "$repack"
        dpkg-deb -R "$kernel_deb" "$repack"
        install -d "$repack/lib/modules/$release/extra"
        if [[ $camera_aux == 1 ]]; then
            aux_build=$work/phb110-aux-build
            mkdir -p "$aux_build"
            cp "$project/drivers/camera/phb110-aux/"{Kbuild,phb110-aux.c} "$aux_build/"
            python3 "$project/drivers/camera/phb110-aux/modes.py" \
                "$camera_odm" "$work/kernel" "$aux_build/phb110-modes.h"
            make -s -C "$work/kernel" O="$work/kernel-build" ARCH=arm64 \
                CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= M="$aux_build" modules
            aarch64-linux-gnu-strip --strip-debug \
                -o "$repack/lib/modules/$release/extra/phb110-aux.ko" \
                "$aux_build/phb110-aux.ko"
        fi
        vcm_build=$work/phb110-vcm-build
        mkdir -p "$vcm_build"
        cp "$project/drivers/camera/phb110-vcm/"{Kbuild,phb110-vcm.c} "$vcm_build/"
        make -s -C "$work/kernel" O="$work/kernel-build" ARCH=arm64 \
            CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= M="$vcm_build" modules
        aarch64-linux-gnu-strip --strip-debug \
            -o "$repack/lib/modules/$release/extra/phb110-vcm.ko" \
            "$vcm_build/phb110-vcm.ko"
        dpkg-deb --root-owner-group -Zzstd --build "$repack" "$kernel_deb"
    fi
    if [[ $nfc_support == 1 ]]; then
        grep -Fxq 'CONFIG_NFC_NXP_NCI_I2C=m' "$work/kernel-package/kernel.config"
    fi
    if [[ $voice_audio == 0 ]]; then
        fetch_commit "$work/audioreach-topology" https://github.com/linux-msm/audioreach-topology.git "$audio_commit"
    fi
    bash "$project/scripts/build-rootfs.sh" "$work" "$kernel_deb" "$release"
    cp "$work/kernel-package/boot.img" "$work/delivery/boot-phosh-usb.img"
    cp "$kernel_deb" "$work/delivery/"
fi
cp "$work/initramfs/build-id.txt" "$work/delivery/"
cp "$work/kernel-package/kernel.config" "$work/delivery/"
source_digest() {
    local checksum
    checksum=$(sha256sum -- "$2")
    printf '%s-sha256=%s\n' "$1" "${checksum%% *}"
}

# Some published manifest keys predate the current patch filenames.
patch_digest() {
    source_digest "${2:-$1}-patch" "$project/patches/$1.patch"
}

write_sources() {
    printf 'profile=%s\nreference=%s\nkernel-base=%s\nmkbootimg=%s\navb=%s\n' \
        "$profile" "$reference_commit" "$kernel_commit" "$mkbootimg_commit" "$avb_commit"
    source_digest busybox "$busybox"
    local patch file adsp_manifest_sha256
    for patch in usb-root salami-usb-gadget-retry "${phosh_usb_patches[@]}"; do
        patch_digest "$patch"
    done
    patch_digest salami-torch-enable-rollback torch-enable-rollback
    if [[ $profile == phosh || $rpmh_trial == 1 ]]; then
        patch_digest sm8550-mdss-smmu-handoff sm8550-mdss-handoff
        patch_digest salami-ipa-gsi-irq-lock ipa-gsi-irq-lock
    fi
    if [[ $rpmh_trial == 1 ]]; then
        patch_digest salami-rpmh-tcs rpmh-trial
        patch_digest salami-rpmh-irq-drain rpmh-irq-drain
        for patch in "${rpmh_extra_patches[@]}"; do
            patch_digest "$patch"
        done
    fi
    if [[ -n $adsp_source ]]; then
        adsp_manifest_sha256=$(sha256sum -- "$work/delivery/ADSP-SHA256SUMS" | cut -d ' ' -f 1)
        printf 'stock-adsp-manifest-sha256=%s\n' "$adsp_manifest_sha256"
        case "$adsp_manifest_sha256" in
            97e92fe1bc28926c19419061d0932aa71a5ea264e739b39c0618cbad45ec36ab)
                printf 'stock-adsp=PHB110_15.0.0.831(CN01)\n'
                ;;
            d5304a2c449cc751b8c8c6e4fa07aec3f5a172a0f1078125087e7c2afe6e0b13)
                printf 'stock-adsp=PHB110_16.0.5.1301(CN01)\n'
                ;;
        esac
    fi
    if [[ $profile == phosh ]]; then
        patch_digest phosh-torch-name
        patch_digest phosh-keep-window-preview
        patch_digest phoc-thumbnail-render-node
        while read -r digest file; do
            case "$file" in
                phosh-common_*) key=phosh-common ;;
                phosh_*) key=phosh ;;
                phoc_*) key=phoc ;;
                *) continue ;;
            esac
            printf 'phosh-preview-%s-package=%s\nphosh-preview-%s-sha256=%s\n' \
                "$key" "$file" "$key" "$digest"
        done < "$work/delivery/phosh-preview.sha256"
        source_digest dsi-flip-retry "$work/rootfs/usr/lib/salami/dsi-flip-retry.so"
        if [[ $voice_audio == 1 ]]; then
            printf 'voice-firmware-reference=%s\nvoice-audioreach-source=%s\n' \
                "$voice_reference_commit" b212094b5676fc959d087a964b5a6807c01af6ff
            patch_digest salami-voice-audioreach voice-audioreach
            patch_digest salami-voice-tx-logging voice-tx-logging
            source_digest voice-audio-helper "$work/rootfs/usr/lib/salami/voice-audio"
            if [[ $voice_session == 1 ]]; then
                patch_digest salami-voice-session voice-session
            fi
            for patch in "${voice_recovery_patches[@]}"; do
                patch_digest "$patch"
            done
            patch_digest salami-voice-spf-ready voice-spf-ready
        else
            printf 'audioreach-topology=%s\n' "$audio_commit"
            patch_digest salami-q6apm-spf-ready q6apm-spf-ready
            patch_digest salami-q6apm-close-order q6apm-close-order
        fi
        if [[ $camera_support == 1 ]]; then
            if [[ $camera_aux == 1 ]]; then
                printf 'camera=imx890+s5k3p9+imx581+imx709\n'
                source_digest salami-camera-aux.dtsi "$project/config/salami-camera-aux.dtsi"
                source_digest phb110-aux.c "$project/drivers/camera/phb110-aux/phb110-aux.c"
                source_digest phb110-aux-modes.py "$project/drivers/camera/phb110-aux/modes.py"
            else
                printf 'camera=imx890\n'
            fi
            source_digest salami-camera-trial.dtsi "$project/config/salami-camera-trial.dtsi"
            source_digest phb110-vcm.c "$project/drivers/camera/phb110-vcm/phb110-vcm.c"
            for patch in "${camera_patches[@]}"; do
                patch_digest "$patch"
            done
        fi
        if [[ $nfc_support == 1 ]]; then
            printf 'nfc=sn110\n'
            source_digest salami-nfc-trial.dtsi "$project/config/salami-nfc-trial.dtsi"
            for patch in "${nfc_patches[@]}"; do
                patch_digest "$patch"
            done
        fi
        printf 'kernel-package-version=%s\n' "$kernel_package_version"
        source_digest stage-phosh-apparmor "$project/scripts/stage-phosh-apparmor.sh"
        source_digest verify-apparmor "$project/scripts/verify-apparmor.sh"
        if [[ $SALAMI_SERVER != 1 ]]; then
            source_digest phosh-nfs.config "$project/config/phosh-nfs.config"
            source_digest phosh-apparmor.config "$project/config/phosh-apparmor.config"
        fi
        if [[ $SALAMI_SERVER == 1 ]]; then
            for file in "${fragments[@]}" "$project/config/phosh-server-packages.txt"; do
                source_digest "${file##*/}" "$file"
            done
            if [[ ${SALAMI_NET_SUITE:-1} == 1 ]]; then
                source_digest phosh-net-suite-packages.txt "$project/config/phosh-net-suite-packages.txt"
                source_digest stage-salami-net-suite.sh "$project/scripts/stage-salami-net-suite.sh"
            fi
        fi
    fi
    if [[ $keep_usb_awake == 1 ]]; then
        printf 'probe-usb-runtime-pm=keep-awake\n'
    fi
    if [[ $ucsi_log == 1 ]]; then
        source_digest probe-ucsi-log "$project/patches/probe-ucsi-log.patch"
    fi
    if [[ $otg_vbus_log == 1 ]]; then
        source_digest probe-otg-vbus-log "$project/patches/probe-otg-vbus-log.patch"
    fi
}

write_sources > "$work/delivery/SOURCES.txt"
(cd "$work/delivery" && sha256sum -- *) > "$work/SHA256SUMS"
mv "$work/SHA256SUMS" "$work/delivery/"
mv "$work/delivery" "$output/artifacts"
printf 'Build complete: %s/artifacts\n' "$output"
