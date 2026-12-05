#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 || $EUID != 0 ]]; then
    echo "Usage (as root): $0 [ARM64 Ubuntu root]" >&2
    exit 2
fi

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
root=$(realpath -e -- "${1:-/}")
run=()
if [[ $root != / ]]; then
    run=(chroot "$root")
fi
grep -qx 'VERSION_CODENAME=resolute' "$root/etc/os-release"
[[ $("${run[@]}" dpkg --print-architecture) == arm64 ]]
mapfile -t apps < <(awk '!/^#/ && NF {print $1}' "$project/config/phosh-apps.txt")
[[ ${#apps[@]} -gt 0 ]]

# The digest is published with the release's Linux ARM64 Debian package.
localsend_version=1.19.0
localsend_sha256=8a54f1dc0f70ef4d9fa3037a29e8713d5580c461675fae9a5ba59b39010513c3
localsend_url=https://github.com/localsend/localsend/releases/download/v$localsend_version/LocalSend-$localsend_version-linux-arm-64.deb
staging=$(mktemp -d -- "${root%/}/var/tmp/salami-apps.XXXXXXXX")
deb=$staging/localsend-arm64.deb
trap 'rm -f -- "$deb"; rmdir -- "$staging"' EXIT
chmod 755 "$staging"
if [[ -n ${SALAMI_LOCALSEND_DEB:-} ]]; then
    install -m 644 -- "$SALAMI_LOCALSEND_DEB" "$deb"
else
    python3 - "$localsend_url" "$deb" <<'PY'
import shutil
import sys
import urllib.request

with urllib.request.urlopen(sys.argv[1], timeout=45) as response, open(sys.argv[2], "wb") as package:
    shutil.copyfileobj(response, package)
PY
fi
printf '%s  %s\n' "$localsend_sha256" "$deb" | sha256sum --check --strict
[[ $(dpkg-deb -f "$deb" Package) == localsend ]]
[[ $(dpkg-deb -f "$deb" Architecture) == arm64 ]]

# Scope the archive key and APT preference to Mozilla's native Firefox package.
install -D -m 644 "$project/config/mozilla-archive-keyring.asc" \
    "$root/etc/apt/keyrings/salami-mozilla.asc"
install -D -m 644 "$project/config/mozilla-firefox.sources" \
    "$root/etc/apt/sources.list.d/salami-mozilla.sources"
install -D -m 644 "$project/config/mozilla-firefox.pref" \
    "$root/etc/apt/preferences.d/salami-mozilla"

apt=("${run[@]}" apt-get -o Acquire::Retries=3 -o Dpkg::Use-Pty=0)
"${apt[@]}" -o Acquire::Languages=none -o APT::Update::Error-Mode=any update
install_args=(--no-install-recommends --no-remove install "${apps[@]}" firefox/mozilla "${deb#"${root%/}"}")
"${apt[@]}" -s "${install_args[@]}"
DEBIAN_FRONTEND=noninteractive "${apt[@]}" -y "${install_args[@]}"
test -s "$root/usr/share/applications/firefox.desktop"
test -s "$root/usr/share/applications/localsend_app.desktop"
install -m 644 "$project/config/salami-phosh-apps.gschema.override" \
    "$root/usr/share/glib-2.0/schemas/90-salami-phosh-apps.gschema.override"
"${run[@]}" glib-compile-schemas /usr/share/glib-2.0/schemas
"${run[@]}" dpkg-query -W -f '${db:Status-Status}\t${Package}\t${Version}\n' \
    "${apps[@]}" firefox localsend | awk -F '\t' '$1 != "installed" { exit 1 } { print $2 "\t" $3 }'
