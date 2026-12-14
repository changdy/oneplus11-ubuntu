#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# != 5 || $EUID != 0 ]]; then
    echo 'Usage (root): stage-voice-ram.sh PHOSH_BUILD UBUNTU_INDEX_DIR ALSA_DEB ARM64_REFERENCE_ROOT NEW_WORK' >&2
    exit 2
fi
here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
base=$(realpath -e -- "$1")
index_dir=$(realpath -e -- "$2")
package=$(realpath -e -- "$3")
reference=$(realpath -e -- "$4")
out=$(realpath -m -- "$5")
mkdir -m 0700 "$out"
stage=$out/voice-stage
root=$stage/work/rootfs
mkdir -p "$root" "$stage/artifacts"
for entry in avb initramfs kernel kernel-build kernel-package mkbootimg reference; do
    ln -s "$base/work/$entry" "$stage/work/$entry"
done

release=$index_dir/ports.ubuntu.com_ubuntu-ports_dists_resolute_InRelease
index=$index_dir/ports.ubuntu.com_ubuntu-ports_dists_resolute_main_binary-arm64_Packages
gpgv --keyring /usr/share/keyrings/ubuntu-archive-keyring.gpg "$release"
index_sha=$(awk 'length($1)==64 && $3=="main/binary-arm64/Packages" {print $1}' "$release")
printf '%s  %s\n' "$index_sha" "$index" | sha256sum --strict -c -
version=$(dpkg-deb -f "$package" Version)
[[ $(dpkg-deb -f "$package" Package) == alsa-utils && $(dpkg-deb -f "$package" Architecture) == arm64 ]]
package_sha=$(awk -v RS='' -v FS='\n' -v version="$version" '
    $1 == "Package: alsa-utils" {
        matched = 0
        digest = ""
        for (i = 2; i <= NF; i++) {
            if ($i == "Version: " version) matched = 1
            if ($i ~ /^SHA256: /) digest = substr($i, 9)
        }
        if (matched) print digest
    }
' "$index")
printf '%s  %s\n' "$package_sha" "$package" | sha256sum --strict -c -
dpkg-deb -x "$package" "$root"
for tool in usr/bin/{amixer,aplay,arecord} usr/sbin/alsactl; do
    qemu-aarch64-static -L "$reference" "$root/$tool" --version
done

firmware=usr/lib/firmware/qcom/sm8550
fw_source=$base/work/salami-voice-firmware
manifest=$repo/config/salami-voice-firmware.sha256
(cd "$fw_source" && sha256sum --strict -c "$manifest")
for asset in salamisnd-tplg.bin salami/vcpm-cal-{400c,400d}.bin; do
    install -D -m 0644 "$fw_source/$asset" "$root/$firmware/$asset"
done
install -D -m 0755 "$repo/scripts/salami-voice-audio.py" "$root/usr/lib/salami/voice-audio"
install -D -m 0755 "$repo/scripts/observe-salami-outgoing-call.py" "$root/usr/lib/salami/voice-monitor"
install -D -m 0644 "$repo/config/salami-voice-router.service" "$root/usr/lib/systemd/system/salami-voice-router.service"
install -D -m 0644 "$repo/config/salami-81voltd.conf" "$root/etc/systemd/system/81voltd.service.d/65-salami.conf"
voice_sha=$(sha256sum "$repo/scripts/salami-voice-audio.py")
printf 'voice-audio-helper-sha256=%s\n' "${voice_sha%% *}" > "$stage/artifacts/SOURCES.txt"

ram=$out/artifacts
bash "$here/pack-field-kernel.sh" "$stage" "$here/nat-field-artifacts/ufs-layout" "$ram"
sha256sum "$0" "$release" "$index" "$package" "$manifest" "$repo/config/salami-81voltd.conf" \
    > "$ram/voice-staging-sources.sha256"
(
    cd "$ram"
    sha256sum voice-staging-sources.sha256 >> SHA256SUMS
    sha256sum --strict -c SHA256SUMS
)
bash "$here/verify-field-kernel-qemu.sh" "$stage" "$ram" "$out/qemu"
grep -F 'SALAMI_VOICE_ROUTER_PRESENT_DISABLED' "$out/qemu/qemu.log"
grep -F 'SALAMI_VOICE_OVERLAY_OK' "$out/qemu/qemu.log"
printf 'Verified voice RAM artifacts in %s\n' "$ram"
