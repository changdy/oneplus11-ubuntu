#!/usr/bin/env bash
# Install into a staged ARM64 root only. Retain an existing UPower opt-out.
set -euo pipefail
root=$(realpath -e -- "${1:?ARM64 staging root}")
deb=$(realpath -e -- "${2:?salami-charge-limit_arm64.deb}")
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
[[ $root != / && -x $root/usr/libexec/upowerd ]]
[[ $(dpkg-deb -f "$deb" Package) == salami-charge-limit ]]
install -D -m 644 "$repo/config/80-salami-charge-limit.rules" \
    "$root/usr/lib/udev/rules.d/80-salami-charge-limit.rules"
state="$root/var/lib/upower/charging-threshold-status"
if [[ ! -e $state && ! -L $state ]]; then
    install -d -m 755 "$root/var/lib/upower"
    printf '1' > "$state"
fi
systemctl --root="$root" enable upower.service
tmp=$(mktemp "$root/tmp/salami-charge-limit.XXXXXXXX.deb")
trap 'rm -f -- "$tmp"' EXIT
install -m 644 "$deb" "$tmp"
chroot "$root" dpkg -i "${tmp#"$root"}"
systemctl --root="$root" enable salami-charge-limit.service
chroot "$root" env GSETTINGS_BACKEND=memory XDG_CURRENT_DESKTOP=Phosh:GNOME \
    gsettings get sm.puri.phosh.plugins quick-settings | grep -F "'salami-charge-limit'"
grep -Fxq 'libphosh-plugin-salami-charge-limit.so: phosh-quick-setting-widget' \
    "$root/usr/lib/aarch64-linux-gnu/phosh/plugins/giomodule.cache"
