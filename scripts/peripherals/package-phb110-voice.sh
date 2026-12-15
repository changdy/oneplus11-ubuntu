#!/usr/bin/env bash
# Local ARM64 overlay, paired only with the 13 December installed boot.
set -euo pipefail
[[ $# == 3 ]] || { echo "Usage: $0 VOICE_MODULES ARM64_ALSA_ROOT NEW_OUTPUT" >&2; exit 2; }
umask 022
repo=$(cd "$(dirname "$0")/../.." && pwd)
mods=$(realpath -e "$1")
alsa=$(realpath -e "$2")
out=$(realpath -m "$3")
mkdir -m 0700 "$out"
(cd "$mods"; sha256sum --strict -c SHA256SUMS)
(cd "$repo"; sha256sum --strict -c "$mods/inputs.sha256")
version=1.0+phb110.20261214
if grep -q '  patches/salami-voice-session\.patch$' "$mods/inputs.sha256"; then
    version=$version+vcpm1
fi
(cd "$alsa"; sha256sum --strict -c - <<'HASH'
eb6d3305ff6feec9afe01e47c437e070bdfee3e5e8d0929d64c771a2686de561  usr/bin/amixer
3c18bcc12c5b4b5e823a7655a4a9aa72a447db58cf06ff07fb76e85183732b3f  usr/sbin/alsactl
HASH
)
fw=$out/firmware
mkdir "$fw"
ref="$repo/references/ubuntu-oneplus-salami"
prefix=firmware-oneplus-salami-a15/usr/lib/firmware/qcom/sm8550
rev=d52d8c6c818c28a68c31a22e41fa967e073d089b
git -c safe.directory="$ref" -C "$ref" archive "$rev" -- "$prefix/salamisnd-tplg.bin" \
    "$prefix"/salami/vcpm-cal-400{c,d}.bin | tar -C "$fw" -xf - --strip-components=6
(cd "$fw"; sha256sum --strict -c "$repo/config/salami-voice-firmware.sha256")
topology=$fw/salamisnd-tplg.bin
if grep -q '  patches/salami-voice-uplink-test\.patch$' "$mods/inputs.sha256"; then
    [[ $version == *+vcpm1 ]]
    version=$version+txsrc3
    python3 -B "$repo/scripts/peripherals/phb110-voice-test-source.py" "$topology" "$out/test-source.bin"
    (cd "$out"; echo '53f18ad3ade03b56710bc0fa0e0eb9609b948476e19a587e58da6067b7de54b7  test-source.bin' | sha256sum -c -)
    topology=$out/test-source.bin
fi
if grep -q '  patches/salami-voice-drift\.patch$' "$mods/inputs.sha256"; then
    [[ $version == *+vcpm1 || $version == *+vcpm1+txsrc3 ]]
    version=$version+drift1
fi
if grep -q '  patches/salami-voice-graph-guard\.patch$' "$mods/inputs.sha256"; then
    # Keep the offline recovery modules distinct from the installed packages.
    version=$version+recovery1
fi
release=7.3.5-salami-phosh-adsp-rpmh-trial
dir=usr/lib/modules/$release/kernel/sound/soc/qcom/qdsp6
top=usr/lib/firmware/qcom/sm8550
pkg=$out/package
lib=$pkg/usr/lib/salami
target=$lib/voice
units=$pkg/usr/lib/systemd/system
mkdir -p "$pkg"/{DEBIAN,var/lib/salami-voice} "$target" "$units" "$pkg/$top/salami"
install -m 644 "$topology" "$target/salamisnd-tplg.bin"
install -m 644 "$fw/salami/"*.bin "$pkg/$top/salami/"
install -m 755 "$alsa/usr/bin/amixer" "$alsa/usr/sbin/alsactl" "$target/"
install -m 755 "$repo/scripts/peripherals/prepare-phb110-voice.sh" "$target/prepare"
install -m 755 "$repo/scripts/observe-salami-outgoing-call.py" "$lib/voice-monitor"
install -m 755 "$repo/scripts/salami-voice-audio.py" "$lib/voice-audio"
install -m 644 "$repo"/config/salami-voice-{prepare,router}.service "$units/"
cat > "$target/stock.sha256" <<EOF
27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395  sys/kernel/notes
1c8e1e9f711557bbb3d9e7bb2889016b4a70c8f1ff9c1f9d195000765d06df6e  $top/salamisnd-tplg.bin
6e318bebcdf64ec40d389d2a1bc5f62cf50817dbb8348c740af5976a9c0e2344  $dir/../snd-soc-sc8280xp.ko
EOF
printf '%s  %s\n' "$(sha256sum "$topology" | cut -d' ' -f1)" "$top/salamisnd-tplg.bin" > "$target/mounted.sha256"
for name in snd-q6apm q6apm-dai q6apm-lpass-dais q6prm q6prm-clocks snd-q6dsp-common; do
    src=$mods/voice/$name.ko
    old=$mods/stock/$name.ko
    [[ $(modinfo -F vermagic "$src") == "$release "* ]]
    diff -u <(modinfo -F alias "$old") <(modinfo -F alias "$src")
    printf '%s  %s\n' "$(sha256sum "$old" | cut -d' ' -f1)" "$dir/$name.ko" >> "$target/stock.sha256"
    case "$name" in q6prm-clocks|snd-q6dsp-common) cmp "$old" "$src"; continue ;; esac
    install -m 644 "$src" "$target/"
    printf '%s  %s\n' "$(sha256sum "$src" | cut -d' ' -f1)" "$dir/$name.ko" >> "$target/mounted.sha256"
done
(cd "$pkg"; find usr -type f ! -name files.sha256 -print0 | LC_ALL=C sort -z | xargs -0 sha256sum) > "$target/files.sha256"
cat > "$pkg/DEBIAN/control" <<EOF
Package: salami-voice
Version: $version
Architecture: arm64
Maintainer: Salami Ubuntu <salami@localhost>
Depends: libasound2t64, libc6, python3, python3-gi, modemmanager, systemd, mount, coreutils
Description: PHB110 cellular call DSP and automatic speaker route
 For the installed 7.3.5 Salami kernel with the 2026-12-13 boot repair.
EOF
cat > "$pkg/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -eu
if [ -e /run/salami-voice-ready ]; then
    echo 'Disable salami-voice-router and salami-voice-prepare, then reboot before removal.' >&2
    exit 1
fi
if [ "$1" = remove ]; then
    systemctl disable salami-voice-router.service salami-voice-prepare.service
fi
EOF
chmod 755 "$pkg/DEBIAN/prerm"
dpkg-deb --root-owner-group --build "$pkg" "$out/salami-voice_arm64.deb"
(cd "$out"; sha256sum salami-voice_arm64.deb > SHA256SUMS)
