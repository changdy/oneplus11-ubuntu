#!/usr/bin/env bash
# Run from the project root. Stage private copies to keep the live GNSS build untouched.
set -euo pipefail
if [[ $# != 6 ]]; then echo 'Usage: bash rebuild.sh UBUNTU_SOURCE STOCK_DEB CROSS_FILE SYSROOT PHOSH_WORK NEW_LINUX_OUTPUT' >&2; exit 2; fi
p=$PWD
dest=$(realpath -m "$6")
mkdir -m700 "$dest"
mkdir -p "$dest/input/scripts/probes" "$dest/input/patches"
cp scripts/build-salami-modemmanager-reconnect.sh scripts/salami-gnss.py "$dest/input/scripts/"
cp scripts/probes/{test-mm-reconnect.sh,test-mm-netlink-lifetime-smoke.c,test-mm-rmnet-reconnect.c} "$dest/input/scripts/probes/"
cp patches/modemmanager-{netlink-lifetime,salami-gnss,wms-ims-ack}.patch "$dest/input/patches/"
(
    cd "$dest/input"
    sha256sum scripts/*.* scripts/probes/* patches/* > SOURCES
    grep -Fq 'version=$base+salami3' scripts/build-salami-modemmanager-reconnect.sh
    sed -i 's/+salami3/+salami3+sms1~trial1/g' scripts/build-salami-modemmanager-reconnect.sh scripts/probes/test-mm-reconnect.sh
    cat patches/modemmanager-wms-ims-ack.patch >> patches/modemmanager-salami-gnss.patch
)
SALAMI_MM_GNSS=1 JOBS=5 bash "$dest/input/scripts/build-salami-modemmanager-reconnect.sh" "$1" "$2" "$3" "$dest/mm"
bash "$dest/input/scripts/probes/test-mm-reconnect.sh" "$dest/mm" "$2" "$4" "$5/rootfs"
bash "$p/scripts/probes/run-wms-submit-wire-test.sh" "$dest/mm" "$4" "$dest/send"
