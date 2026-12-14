#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 4 ]]; then echo 'Usage: bash guest.sh PHOSH_WORK TRIAL_BUILD SALAMI3_BUILD NEW_LINUX_OUTPUT' >&2; exit 2; fi
dest=$(realpath -m "$4")
mkdir -m700 "$dest"
trial=$(realpath -e "$2")
old=$(realpath -e "$3")
(cd "$old"; sha256sum --check --strict SHA256SUMS)
cmp "$trial/package/usr/lib/salami/gnss" "$old/package/usr/lib/salami/gnss"
cp scripts/probes/{phosh-test-disk.sh,test-salami-gnss.py} "$dest/"
python3 - "$dest" <<'PY'
from pathlib import Path
import sys

s = Path("scripts/probes/qemu-mm-gnss.sh").read_text()
s = s.replace("+salami3_arm64", "+salami3+sms1~trial1_arm64")
s = s.replace("before=3064a0ca6815308e25034c4e1a62afc536f333039d302c291bd0ec96ecd6a977",
              "before=116d561b0514acdfbe756aead01f67fd48176d393da470cc85e9c6f742de3677")
s = s.replace('check 3 "$after"', 'check 3+sms1~trial1 "$after"').replace('check 1 "$before"', 'check 3 "$before"')
s = s.replace('    if [[ $1 == 3 ]]; then', '    if [[ $1 == 3+sms1~trial1 ]]; then')
s = s.replace('        test ! -e /usr/lib/salami/gnss', '        test -x /usr/lib/salami/gnss')
s = s.replace('    echo "GNSS_CHECK', '    echo "ecf604fd091e6fd6ceb4eec33958c5884dc10920a774547a16f65b2d08a217c7  /usr/lib/salami/gnss" | sha256sum -c --strict\n    echo "GNSS_CHECK')
(Path(sys.argv[1]) / 'qemu-ack.sh').write_text(s)
PY
bash "$dest/qemu-ack.sh" "$1" "$trial" "$old/modemmanager_1.25.95-1ubuntu1+salami3_arm64.deb" "$dest/guest"
