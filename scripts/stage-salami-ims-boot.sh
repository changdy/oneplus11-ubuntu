#!/usr/bin/env bash
# Identical four-file overlay for fresh Phosh builds and existing installations.
set -euo pipefail
root=$(realpath -e -- "${1:?usage: stage-salami-ims-boot.sh STAGING_ROOT}")
[[ -d $root && $root != / ]]
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
units=$root/etc/systemd/system
install -D -m 0644 "$project/config/salami-ims-boot.service" "$units/salami-ims-boot.service"
install -D -m 0644 "$project/config/salami-ims-boot.conf" "$units/81voltd.service.d/70-salami-ims-boot.conf"
install -D -m 0755 "$project/scripts/salami-ims-boot.py" "$root/usr/lib/salami/ims-boot/recover.py"
install -D -m 0755 "$project/scripts/check-salami-ims.py" "$root/usr/lib/salami/ims-boot/check-ims"
