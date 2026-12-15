#!/usr/bin/env bash
# Keep the original service, handoff override and driver package intact.
set -euo pipefail
umask 022
[[ $# == 2 ]] || { echo "Usage: $0 FORMAT_BUILD NEW_OUTPUT" >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd)
fmt=$(realpath -e "$1")
out=$(realpath -m "$2")
cd "$repo"
(cd "$fmt"; sha256sum --strict --quiet -c SHA256SUMS)
sha256sum --strict --quiet -c "$fmt/inputs.sha256"
mkdir -m 700 "$out"
# Kbuild embeds a build ID that changes with the output directory.
# Compare against the successful call, then package the unmodified, fully hashed module.
aarch64-linux-gnu-objcopy --remove-section .note.gnu.build-id \
    "$fmt/salami-voice-format.ko" "$out/format-comparison.elf"
(cd "$out"; echo 'fb27b2337ecfbbef9b659ddf4a71fe782c88e325844312e4fde2322f7c488372  format-comparison.elf' | sha256sum -c -)
root=$out/package
lib=$root/usr/lib/salami/voice-uplink
unit=usr/lib/systemd/system/salami-voice-router.service.d/30-uplink.conf
install -d "$lib" "$root/DEBIAN"
install -m 644 "$fmt/salami-voice-format.ko" "$lib/format.ko"
install -m 644 scripts/salami-voice-uplink.py "$lib/uplink.py"
install -m 644 scripts/probes/phb110-voice-codec.py "$lib/codec.py"
install -m 644 scripts/observe-salami-outgoing-call.py "$lib/monitor.py"
install -m 644 scripts/salami-voice-audio.py "$lib/audio.py"
install -D -m 644 config/salami-voice-uplink.conf "$root/$unit"
cat > "$root/DEBIAN/control" <<'EOF'
Package: salami-voice-uplink
Architecture: arm64
Version: 1.0+phb110.20261215+retry1
Maintainer: Salami Ubuntu <salami@localhost>
Depends: salami-voice (= 1.0+phb110.20261214), salami-voice-handoff (= 1.0+phb110.20261214), kmod, python3-gi
Description: Match PHB110 cellular voice TX to the negotiated speech rate
EOF
(cd "$root"; sha256sum usr/lib/salami/voice-uplink/* "$unit") > "$out/installed.sha256"
dpkg-deb --root-owner-group --build "$root" "$out/salami-voice-uplink_arm64.deb"
sha256sum scripts/{salami-voice-uplink,salami-voice-audio,observe-salami-outgoing-call}.py \
    scripts/probes/{salami-voice-format.c,phb110-voice-codec.py} \
    scripts/peripherals/{build-phb110-voice-status,package-voice-uplink}.sh \
    config/salami-voice-uplink.conf > "$out/inputs.sha256"
(cd "$out"; sha256sum *.deb installed.sha256 inputs.sha256 > SHA256SUMS)
