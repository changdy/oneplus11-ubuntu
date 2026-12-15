#!/usr/bin/env bash
# Cold boots of a disposable USB disk, no external network or physical devices.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
if [[ $# != 4 && $# != 5 ]]; then
    echo "Usage: $0 PHOSH_WORK PHB110_KERNEL_SOURCE CHARGE_RULE NEW_LINUX_OUTPUT [QUICK_SETTING_DEB]" >&2
    exit 2
fi
base=$(realpath -e -- "$1")
kernel=$(realpath -e -- "$2")
rule=$(realpath -e -- "$3")
scratch=$(realpath -m -- "$4")
if [[ $# == 5 ]]; then deb=$(realpath -e -- "$5"); fi
here=$(cd -- "$(dirname -- "$0")" && pwd)
source "$here/phosh-test-disk.sh"
phosh_test_root
module=$scratch/module
mkdir "$module"
driver=$kernel/drivers/power/supply/qcom_battmgr.c
# Compile the actual SM8550 threshold logic against a simulated battery.
sed -n '/^#define CHARGE_CTRL_/p; /^static int qcom_battmgr_sm8550_charge_control(/,/^}/p' \
    "$driver" > "$module/thresholds.inc"
sed -n -E '/^static int qcom_battmgr_(set_charge_start_threshold|set_charge_end_threshold|bat_is_writeable|bat_set_property)\(/,/^}/p' \
    "$driver" > "$module/setters.inc"
(cd "$module"; sha256sum --strict -c - <<'SHA'
995bba23771530fd997ac3ea2620be5388c9a57db9bb638b4559e273e3d3f690  thresholds.inc
dfdbe36dd4a5888ea1ce42f86e722a209a2fdeedd044aea2bc0d7ab1ab754bf7  setters.inc
SHA
)
cp "$here/simulated_battery.c" "$module/"
echo 'obj-m := simulated_battery.o' > "$module/Makefile"
make -s -C "$base/kernel" O="$base/kernel-build" M="$module" \
    ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= modules
install -m 644 "$rule" "$fixture/80-salami-charge-limit.rules"
install -m 644 "$module/simulated_battery.ko" "$fixture/"
install -m 755 "$here/charge-limit-guest.sh" "$fixture/check"
phases=(ENABLE RESTORE)
if [[ $# == 5 ]]; then
    bash "$here/../stage-charge-limit.sh" root "$deb"
    install -m 644 "$here/test-charge-tile.py" "$fixture/"
    phases+=(DISABLED)
fi
phosh_test_disk
for phase in "${phases[@]}"; do
    phosh_test_boot "$phase"
    grep -aE 'CHARGE_|LIMIT=' "$phase.log" || :
    grep -aFq "CHARGE_${phase}_PASS" "$phase.log"
done
