#!/usr/bin/env bash
# Cross-build against the staged Ubuntu ARM64 Phosh libraries. No target dev packages installed.
set -euo pipefail
umask 022
if [[ $EUID != 0 || $# != 2 ]]; then
    echo "Usage (Linux root): $0 RESOLUTE_ARM64_STAGING_ROOT NEW_OUTPUT" >&2
    exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
root=$(realpath -e -- "$1")
out=$(realpath -m -- "$2")
[[ $root != / && -x $root/usr/libexec/phosh ]]
grep -Fxq VERSION_CODENAME=resolute "$root/etc/os-release"
[[ $(chroot "$root" dpkg --print-architecture) == arm64 ]]
mkdir -- "$out"
cd "$out"

# Use the same signed indexes as the rootfs build. Extract just the headers
# needed for quick-setting.h, without adding the full Phosh SDK to the phone.
tmp=$(mktemp -d "$root/var/tmp/salami-headers.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
chroot "$root" chown _apt "${tmp#"$root"}"
phosh=$(chroot "$root" dpkg-query -W -f '${Version}' phosh)
chroot "$root" sh -ec 'cd "$1"; shift; exec apt-get -o Acquire::Retries=3 download "$@"' \
    sh "${tmp#"$root"}" "phosh-dev=$phosh" "libphosh-0.45-dev=$phosh" \
    libgtk-3-dev libgio-2.0-dev libpango1.0-dev libharfbuzz-dev libcairo2-dev \
    libgdk-pixbuf-2.0-dev libatk1.0-dev
(cd "$tmp"; sha256sum -- *.deb) > headers.sha256
for deb in "$tmp"/*.deb; do
    dpkg-deb -x "$deb" headers
done

arch=aarch64-linux-gnu
plugins=/usr/lib/$arch/phosh/plugins
schemas=/usr/share/glib-2.0/schemas
id=salami-charge-limit
so=libphosh-plugin-$id.so
mkdir -p "pkg$plugins" "pkg$schemas" pkg/DEBIAN
install -Dm644 "$repo/config/salami-charge-limit.service" "pkg/usr/lib/systemd/system/$id.service"
install -Dm755 "$repo/scripts/salami-charge-boot.sh" pkg/usr/lib/salami/check-charge-limit
inc=headers/usr/include
aarch64-linux-gnu-gcc -std=gnu11 -O2 -fPIC -shared -Wall -Wextra -Werror -Wno-unused-parameter \
    -Wl,-z,defs,-z,relro,-z,now -I"$inc" \
    -I"$inc"/{gtk-3.0,glib-2.0,cairo,pango-1.0,harfbuzz,gdk-pixbuf-2.0,atk-1.0} \
    -I"headers/usr/lib/$arch/glib-2.0/include" \
    -o "pkg$plugins/$so" "$repo/scripts/salami-charge-limit.c" -L"$root/usr/lib/$arch" \
    -l:libphosh-0.45.so.0 -l:libgtk-3.so.0 -l:libgio-2.0.so.0 -l:libgobject-2.0.so.0 -l:libglib-2.0.so.0
cat > "pkg$plugins/$id.plugin" <<EOF
[Plugin]
Id=$id
Name=80% 限充
Types=quick-setting;
Comment=电量达到 80% 时停止充电，降至 75% 时恢复
Plugin=$plugins/$so
Icon=battery-level-80-symbolic
EOF
# Extend Ubuntu's Phosh defaults. Explicit dconf choices still take priority.
chroot "$root" env XDG_CURRENT_DESKTOP=Phosh:GNOME GSETTINGS_BACKEND=memory \
    python3 - "$id" > "pkg$schemas/91-$id.gschema.override" <<'PY'
import sys
from gi.repository import Gio, GLib

settings = Gio.Settings.new("sm.puri.phosh.plugins")
plugins = settings.get_strv("quick-settings")
if sys.argv[1] not in plugins:
    plugins.append(sys.argv[1])
print("[sm.puri.phosh.plugins:Phosh]")
print("quick-settings=" + GLib.Variant("as", plugins).print_(False))
PY
cat > pkg/DEBIAN/control <<EOF
Package: $id
Version: 1.1+phb110.20261215
Architecture: arm64
Maintainer: Salami Build <salami@localhost>
Depends: phosh (>= 0.54.0), libphosh-0.45-0, libgtk-3-0t64, libglib2.0-0t64, upower (>= 1.91.1)
Description: Phosh quick setting and boot check for Salami's 80 percent charging limit
EOF
(cd pkg; find usr -type f -print0 | LC_ALL=C sort -z | xargs -0 md5sum > DEBIAN/md5sums)
SOURCE_DATE_EPOCH=1797292800 dpkg-deb --root-owner-group --build pkg "${id}_arm64.deb"
sha256sum -- "${id}_arm64.deb" headers.sha256 > SHA256SUMS
