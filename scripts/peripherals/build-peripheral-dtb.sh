#!/usr/bin/env bash
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
base=$1
logs=$2
mkdir -p "$logs"
mode=$3
case "$mode" in
    combined) name=salami-peripherals-trial ;;
    hall) name=salami-hall-phosh ;;
    *) exit 2 ;;
esac
work=$(mktemp -d -- "$logs/build.XXXXXXXX")
unshare --mount --propagation private bash -s -- "$base" "$work" "$repo" "$mode" > "$logs/$name-dtb-build.log" 2>&1 <<'BUILD'
set -euo pipefail
base=$1
work=$2
repo=$3
mode=$4
for subdir in kernel kernel-build; do
    mkdir -p "$work/$subdir"/{lower,upper,work}
    mount --bind "$base/$subdir" "$work/$subdir/lower"
    mount -o remount,bind,ro "$work/$subdir/lower"
    mount -t overlay overlay -o "lowerdir=$work/$subdir/lower,upperdir=$work/$subdir/upper,workdir=$work/$subdir/work" "$base/$subdir"
done
source="$base/kernel"
obj="$base/kernel-build"
dir="$source/arch/arm64/boot/dts/qcom"
cp "$repo/config/"salami-hall*.dtsi "$repo/config/salami-mxm1120-trial.dtsi" "$repo/config/salami-nfc-trial.dtsi" "$dir/"
dtb=qcom/sm8550-oneplus-salami.dtb
printf '\n#include "salami-hall-slider-trial.dtsi"\n' >> "$dir/sm8550-oneplus-salami.dts"
if [ "$mode" = combined ]; then
    printf '#include "salami-nfc-trial.dtsi"\n' >> "$dir/sm8550-oneplus-salami.dts"
fi
make -s -C "$source" O="$obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- "$dtb"
cp "$obj/arch/arm64/boot/dts/$dtb" "$work/salami-peripherals-trial.dtb"
"$obj/scripts/dtc/dtc" -q -I dtb -O dts "$work/salami-peripherals-trial.dtb" -o "$work/compiled.dts"
BUILD
python3 - "$work/compiled.dts" "$mode" <<'PY'
from pathlib import Path
import re
import sys

text = Path(sys.argv[1]).read_text()
nodes = {}
parents = []
for entry in text.splitlines():
    entry = entry.strip()
    if entry.endswith(" {"):
        parents.append(entry.removesuffix(" {"))
        nodes["/" + "/".join(parents[1:])] = {}
    elif entry == "};":
        parents.pop()
    elif parents and " = " in entry:
        name, value = entry.removesuffix(";").split(" = ", 1)
        nodes["/" + "/".join(parents[1:])][name] = value

hub = "/soc@0/geniqup@8c0000"
bus = hub + "/i2c@884000"
rails = "/soc@0/rsc@17a00000/regulators-0"
selector = nodes["/hall-identify"]
for path in (hub, bus):
    assert nodes[path]["status"] == '"okay"', path
    print(f"{path}: enabled")
assert nodes[bus]["clock-frequency"] == "<0x61a80>"
assert selector["i2c-bus"].strip("<>") == nodes[bus]["phandle"].strip("<>")
for suffix, node, name, voltage in (
    ("vio", "ldo1", "salami-l1b-hall", 1800000),
    ("vdd", "ldo2", "salami-l2b-hall", 3008000),
):
    rail = nodes[f"{rails}/{node}"]
    assert rail["regulator-name"] == f'"{name}"'
    assert int(rail["regulator-min-microvolt"].strip("<>"), 0) == voltage
    assert int(rail["regulator-max-microvolt"].strip("<>"), 0) == voltage
    assert selector[f"{suffix}-supply"] == rail["phandle"]
    for address in ("c", "d", "18", "19"):
        assert nodes[f"{bus}/hall-sensor@{address}"][f"{suffix}-supply"] == rail["phandle"]
    print(f"{name}: {voltage} uV, selector and all candidates verified")
assert selector["hall-clients"].strip("<>").split() == [
    nodes[f"{bus}/hall-sensor@{address}"]["phandle"].strip("<>")
    for address in ("18", "19", "c", "d")
]
expected = {
    "hall-identify": [r'\bhall-clients\s*=', r'\bsalami,hall-identify\b'],
    "hall-sensor@18": [r'\boplus,hall-ist8801,down\b', r'\breg = <0x18>'],
    "hall-sensor@19": [r'\boplus,hall-ist8801,up\b', r'\breg = <0x19>'],
}
if sys.argv[2] == "combined":
    expected["nfc@28"] = [r'\bnxp,nxp-nci-i2c\b', r'\breg = <0x28>', r'\binterrupts = <0x37 0x04>']
else:
    nfc_bus = "/soc@0/geniqup@ac0000/i2c@a80000"
    assert nodes[nfc_bus]["status"] == '"disabled"'
    assert nfc_bus + "/nfc@28" not in nodes
for node, values in expected.items():
    body, = re.findall(r'(?m)^\s*' + re.escape(node) + r' \{([^}]*)\}', text)
    for value in values:
        assert re.search(value, body), (node, value)
    print(f"{node}: verified")
    assert text.count(node + " {") == 1
print(f"{sys.argv[2]} DTB checks passed")
PY
cp "$work/salami-peripherals-trial.dtb" "$logs/$name.dtb"
(cd "$logs" && sha256sum "$name.dtb" > "$name.sha256")
