#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
src=$(cat "$here/isolated-source.txt")/src
artifact=$here/../rpmh-boot-pack-20261212/guard-bcm-a-artifacts
db=$here/../rpmh-field-20261207/stock-rpmh-command-database.txt
export DTC="${DTC:-${src%/src}/obj/scripts/dtc/dtc}"
python3 "$here/map-icc.py" "$src" "$artifact/salami.dtb" "$db" | tee "$here/icc-map.log"
