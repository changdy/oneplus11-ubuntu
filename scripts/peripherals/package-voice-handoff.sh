#!/usr/bin/env bash
# Update only the active-call helper in the router's mount namespace.
set -euo pipefail
[[ $# == 1 || $# == 2 ]] || { echo "Usage: $0 NEW_OUTPUT [VOICE_DEB]" >&2; exit 2; }
umask 022
repo=$(cd "$(dirname "$0")/../.." && pwd)
out=$(realpath -m "$1")
version=1.0+phb110.20261214
if [[ $# == 2 ]]; then
    [[ $(dpkg-deb -f "$2" Package) == salami-voice && $(dpkg-deb -f "$2" Architecture) == arm64 ]]
    actual=$(dpkg-deb -f "$2" Version)
    case "$actual" in
        "$version"|"$version+vcpm1"|"$version+vcpm1+txsrc"[123]|"$version+vcpm1+drift1"|\
        "$version+vcpm1+txsrc3+drift1") ;;
        *) echo 'Unexpected voice package version.' >&2; exit 2 ;;
    esac
    version=$actual
fi
mkdir -m 700 "$out"
root=$out/package
install -D -m 755 "$repo/scripts/salami-voice-audio.py" "$root/usr/lib/salami/voice-handoff/voice-audio"
install -D -m 644 "$repo/config/salami-voice-handoff.conf" \
    "$root/usr/lib/systemd/system/salami-voice-router.service.d/20-handoff.conf"
mkdir "$root/DEBIAN"
cat >"$root/DEBIAN/control" <<EOF
Package: salami-voice-handoff
Architecture: arm64
Version: $version
Maintainer: Salami Ubuntu <salami@localhost>
Depends: salami-voice (= $version), pipewire-bin
Description: Release an idle Salami ringtone sink before a cellular voice session
EOF
dpkg-deb --root-owner-group --build "$root" "$out/salami-voice-handoff_arm64.deb"
(cd "$root"; sha256sum usr/lib/salami/voice-handoff/voice-audio usr/lib/systemd/system/salami-voice-router.service.d/20-handoff.conf) >"$out/installed.sha256"
(cd "$out"; sha256sum *.deb installed.sha256 >SHA256SUMS)
