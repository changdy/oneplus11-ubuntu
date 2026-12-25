#!/usr/bin/env bash
# Build patched phosh/phoc packages inside a disposable ARM64 Ubuntu root.
set -euo pipefail
umask 022

if [[ $EUID != 0 || $# != 2 ]]; then
    echo "Usage (Linux root): $0 DISPOSABLE_RESOLUTE_ARM64_ROOT NEW_OUTPUT" >&2
    exit 2
fi

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
root=$(realpath -e -- "$1")
out=$(realpath -m -- "$2")
base=0.54.0-1
version=$base+salami.preview1
source_date_epoch=1797495600
staging=/var/tmp/salami-phosh-preview
jobs=${JOBS:-6}

for tool in chroot patch python3 sha256sum dpkg-deb; do
    command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 2; }
done
[[ $root != / && -f $root/etc/os-release ]]
grep -Fxq 'VERSION_CODENAME=resolute' "$root/etc/os-release"
[[ $(chroot "$root" dpkg --print-architecture) == arm64 ]]
[[ ! -e $out ]]
[[ $jobs =~ ^[1-9][0-9]{0,5}$ ]]

# Refuse to silently rebase the fix on a different Ubuntu version.
for package in phosh phosh-common phoc; do
    [[ $(chroot "$root" dpkg-query -W -f '${Version}' "$package") == "$base" ]]
done

mkdir -- "$out"

# The source build needs the same resolver and source indexes as the host.
rm -f -- "$root/etc/resolv.conf"
install -m 644 -- /etc/resolv.conf "$root/etc/resolv.conf"
source_list=$root/etc/apt/sources.list
test -s "$source_list"
sed -n 's/^[[:space:]]*deb[[:space:]]/deb-src /p' "$source_list" \
    > "$root/etc/apt/sources.list.d/salami-phosh-preview-src.list"
test -s "$root/etc/apt/sources.list.d/salami-phosh-preview-src.list"

chroot "$root" env DEBIAN_FRONTEND=noninteractive \
    apt-get -o Acquire::Retries=3 -o Acquire::Languages=none update
chroot "$root" env DEBIAN_FRONTEND=noninteractive \
    apt-get -y --no-install-recommends -o Acquire::Retries=3 build-dep phosh phoc

# The chroot's installed version must still match the source version.
for package in phosh phosh-common phoc; do
    [[ $(chroot "$root" dpkg-query -W -f '${Version}' "$package") == "$base" ]]
done

rm -rf -- "$root$staging"
install -d -m 755 -- "$root$staging"
chroot "$root" sh -ec \
    'cd -- "$1"; exec apt-get -o Acquire::Retries=3 source phosh phoc' \
    sh "$staging"

cd -- "$root$staging"
sha256sum --check --strict <<'SUMS'
b3f69806db1d621732c5b2f12be6cfe356501c990681934d30eb66205ad42da5  phosh_0.54.0-1.dsc
67e5664d7cccf4ab9a0f19d60b5a010f698482b6c57dc4d4a106ca3760098a11  phosh_0.54.0.orig.tar.xz
11bd4d46170f3f1a74e1d18882d9e466f2f32472c3890ef9e7dbe401589ef18a  phosh_0.54.0-1.debian.tar.xz
721038a427ceb1f7037c9e5e2249491a0906b968b4cada902f045d88e4587eb6  phoc_0.54.0-1.dsc
a1de898a7a66a3e56ebf71d5cd610af56e4d83c638e55d5e3e5ccd40c745c85b  phoc_0.54.0.orig.tar.xz
cc1cf7b360d281e39506288451143d1e99292715a16a2773a30f3552534a8c42  phoc_0.54.0-1.debian.tar.xz
SUMS
[[ -d phosh-0.54.0 && -d phoc-0.54.0 ]]

patch -d phosh-0.54.0 -p1 --batch --forward --fuzz=0 \
    < "$repo/patches/phosh-keep-window-preview.patch"
patch -d phoc-0.54.0 -p1 --batch --forward --fuzz=0 \
    < "$repo/patches/phoc-thumbnail-render-node.patch"
grep -Fq 'if (!app_id)' phosh-0.54.0/src/toplevel-manager.c
grep -Fq 'Keep real windows even if capturing their thumbnail failed.' \
    phosh-0.54.0/src/overview.c
grep -Fq 'create_thumbnail_allocator' phoc-0.54.0/src/render.c

bump_changelog() {
    local package=$1 changelog=$2
    python3 - "$package" "$changelog" "$version" "$source_date_epoch" <<'PY'
import sys
from datetime import datetime, timedelta, timezone
from email.utils import format_datetime
from pathlib import Path

package, changelog, version, epoch = sys.argv[1], Path(sys.argv[2]), sys.argv[3], int(sys.argv[4])
text = changelog.read_text()
lines = text.splitlines()
if not lines or lines[0] != f"{package} (0.54.0-1) unstable; urgency=medium":
    raise SystemExit(f"unexpected changelog header for {package}: {lines[0] if lines else ''}")
stamp = format_datetime(datetime.fromtimestamp(epoch, timezone.utc).astimezone(timezone(timedelta(hours=8))))
entry = (
    f"{package} ({version}) resolute; urgency=medium\n\n"
    "  * Apply the Salami PHB110 window preview fixes.\n\n"
    f" -- Salami Build <salami@localhost>  {stamp}\n\n"
)
changelog.write_text(entry + text)
PY
}

bump_changelog phosh phosh-0.54.0/debian/changelog
bump_changelog phoc phoc-0.54.0/debian/changelog

build_package() {
    local directory=$1
    chroot "$root" env \
        DEBIAN_FRONTEND=noninteractive \
        DEB_BUILD_OPTIONS='nocheck nodoc' \
        DEB_BUILD_PROFILES=nodoc \
        LC_ALL=C.UTF-8 \
        HOME=/root \
        SOURCE_DATE_EPOCH="$source_date_epoch" \
        bash -ec \
        'cd -- "$1" && shift && exec dpkg-buildpackage -b -uc -us -j"$1"' \
        bash "$staging/$directory" "$jobs"
}

build_package phosh-0.54.0
build_package phoc-0.54.0

files=(
    "phosh_${version}_arm64.deb"
    "phosh-common_${version}_all.deb"
    "phoc_${version}_arm64.deb"
)
for file in "${files[@]}"; do
    test -f "$root$staging/$file"
    install -m 644 -- "$root$staging/$file" "$out/$file"
done

[[ $(dpkg-deb -f "$out/${files[0]}" Package) == phosh ]]
[[ $(dpkg-deb -f "$out/${files[0]}" Version) == "$version" ]]
[[ $(dpkg-deb -f "$out/${files[1]}" Package) == phosh-common ]]
[[ $(dpkg-deb -f "$out/${files[1]}" Version) == "$version" ]]
[[ $(dpkg-deb -f "$out/${files[2]}" Package) == phoc ]]
[[ $(dpkg-deb -f "$out/${files[2]}" Version) == "$version" ]]

check=$(mktemp -d)
trap 'rm -rf -- "$check"' EXIT
dpkg-deb -x "$out/${files[2]}" "$check"
grep -aFq 'Using renderer DRM node for offscreen thumbnails' "$check/usr/bin/phoc"
grep -aFq 'Failed to allocate %dx%d thumbnail buffer' "$check/usr/bin/phoc"
rm -rf -- "$check"

(
    cd -- "$out"
    sha256sum -- "${files[@]}" > SHA256SUMS
)
{
    (cd -- "$root$staging" && sha256sum -- \
        phosh_0.54.0-1.dsc phosh_0.54.0.orig.tar.xz phosh_0.54.0-1.debian.tar.xz \
        phoc_0.54.0-1.dsc phoc_0.54.0.orig.tar.xz phoc_0.54.0-1.debian.tar.xz)
    sha256sum -- \
        "$repo/patches/phosh-keep-window-preview.patch" \
        "$repo/patches/phoc-thumbnail-render-node.patch" \
        "$repo/scripts/build-phosh-preview-packages.sh"
} > "$out/BUILD-INPUTS.sha256"

cat "$out/SHA256SUMS"
