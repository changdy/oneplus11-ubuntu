#!/usr/bin/env bash
# Offline installation on an ARM64 Phosh copy. No phone or block devices.
set -euo pipefail
if [[ ${1:-} != --private ]]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift
if [[ $EUID != 0 || $# != 6 ]]; then
    echo "Usage: $0 PHOSH_WORK RELEASE_ARTIFACTS SPLIT1 K2 ORIGINAL_HALL_DEB NEW_OUTPUT" >&2
    exit 2
fi
umask 077
export LC_ALL=C
repo=$(cd "$(dirname "$0")/../.." && pwd)
base=$(realpath -e "$1")
release=$(realpath -e "$2")
split=$(realpath -e "$3")
k2=$(realpath -e "$4")
old=$(realpath -e "$5")
scratch=$(realpath -m "$6")
(cd "$release"; sha256sum --strict --quiet -c SHA256SUMS)
python3 -IB "$repo/scripts/probes/test-phb110-mobile.py" "$release" "$split" "$k2"
echo "547537a08c3f95d72970d4de9caa6bb75a1f07f4756febd297abc2a0e3f0fba2  $old" | sha256sum -c -
mkdir "$scratch"
cd "$scratch"
mkdir root lower upper overlay
mount --bind "$base/rootfs" lower
mount -o remount,bind,ro lower
mount -t overlay overlay -o "lowerdir=$PWD/lower,upperdir=$PWD/upper,workdir=$PWD/overlay" root
mkdir root/tmp/mobile
tar -xzf "$release/mobile.tar.gz" -C root/tmp/mobile
cmp root/tmp/mobile/RELEASE.sha256 "$release/mobile/RELEASE.sha256"
test ! -e root/usr/sbin/policy-rc.d
printf '#!/bin/sh\nexit 101\n' > root/usr/sbin/policy-rc.d
chmod 755 root/usr/sbin/policy-rc.d
cp "$old" root/tmp/old.deb
guest() { chroot root "$@"; }
guest dpkg -i /tmp/old.deb
systemctl --root=root enable salami-hall-slider.service
hall=usr/lib/salami/hall-slider
test -f "root/$hall/kernel.sha256"
guest python3 -IB /tmp/mobile/upgrade.py verify
for bad in packages/salami-hall-slider.deb bin/boards bin/salami-ssc-direct packages/iio-sensor-proxy.deb; do
    mv "root/tmp/mobile/$bad" withheld
    if python3 -IB root/tmp/mobile/upgrade.py verify 2>/dev/null; then exit 1; fi
    mv withheld "root/tmp/mobile/$bad"
done
echo 'PASS missing package, kernel list or SSC helper rejected'
# A fresh checksum list must not make a stale inventory or old Hall
# package compatible with the advertised system.
(
    cp -a root/tmp/mobile incompatible
    cd incompatible
    rebuild_checks() { sha256sum SHA256SUMS bin/* packages/*.deb upgrade.py packages.tsv > RELEASE.sha256; }
    echo "unexpected" >> packages.tsv
    rebuild_checks
    if python3 -IB upgrade.py verify 2>../rejection; then exit 1; fi
    grep -q 'Package versions do not match' ../rejection
    cp "$old" packages/salami-hall-slider.deb
    sed 's/^salami-hall-slider.*/salami-hall-slider\t1+20261214004438\tarm64/' \
        "$release/mobile/packages.tsv" > packages.tsv
    rebuild_checks
    if python3 -IB upgrade.py verify 2>../rejection; then exit 1; fi
    grep -q 'Wrong Hall/SSC kernel pairing' ../rejection
)
echo 'PASS mismatched package inventory and old single-kernel deb rejected'
# Run the real installer in the isolated root. Stub only stock data and
# systemd's live bus. The package operations and enablement are real.
sys=root/sys/firmware/devicetree/base
mkdir -p "$sys" root/sys/kernel
cp "$split/kernel.notes" root/sys/kernel/notes
printf '%s\0' "$(cat "$split/combined/pair")" > "$sys/oneplus,salami-voice-pair"
guest python3 -IB - <<'PY'
import runpy
from pathlib import Path
import shutil
import subprocess
from unittest.mock import patch

root = Path("/tmp/mobile")
up = runpy.run_path(str(root / "upgrade.py"))
packages, profiles = up["verify_bundle"](root)
ssc = runpy.run_path(str(root / "bin/run-salami-ssc-once.py"))
original = subprocess.run

def offline(args, *a, **kw):
    if args[0] == "systemctl":
        if args[1] == "daemon-reload":
            return subprocess.CompletedProcess(args, 0)
        assert args[1] in ("enable", "is-enabled")
        args = ["systemctl", "--root=/", *args[1:]]
    return original(args, *a, **kw)

def fake_calibration(work, stage, device, files, *, mobile_boot):
    assert mobile_boot == profiles[0][3]
    stage.mkdir(mode=0o700)
    shutil.copytree(work / "bin", stage / "bin")
    (stage / "early.sha256").write_bytes((work / "SHA256SUMS").read_bytes())

ssc["display_snapshot"] = fake_calibration
for path, reason in ((ssc["ROOT"] / "armed", "One-shot"), (ssc["DISPLAY"], "Unmanaged"),
                     (Path("/etc/systemd/system/salami-ssc-display.service"), "Conflicting")):
    path.mkdir(parents=True)
    try:
        up["check_upgrade"](ssc, packages)
    except RuntimeError as exc:
        assert reason in str(exc)
    else:
        raise AssertionError("Allowed conflicting SSC configuration")
    path.rmdir()
print("PASS active trial, unmanaged snapshot and manual service rejected")
with patch.object(subprocess, "run", offline):
    up["install"](ssc, packages, None, profiles[0][3])
    assert (ssc["DISPLAY"] / "early.sha256").is_file()
    shutil.rmtree(ssc["DISPLAY"])
PY
guest apt-get check
test -z "$(guest dpkg --audit)"
test -z "$(guest dpkg --verify salami-hall-slider iio-sensor-proxy libssc2)"
for unit in salami-hall-slider salami-ssc-display; do
    systemctl --root=root is-enabled "$unit.service"
done
test ! -f "root/$hall/kernel.sha256"
test ! -e root/var/lib/salami-ssc-display
cmp "root/$hall/boards" root/tmp/mobile/bin/boards
cmp "root/$hall/match-phb110-board.sh" root/tmp/mobile/bin/match-phb110-board.sh
cmp root/usr/lib/systemd/system/iio-sensor-proxy.service.d/90-salami-ssc-display.conf \
    "$repo/config/90-salami-ssc-display.conf"
(cd "root/$hall"; sha256sum -c --strict --quiet SHA256SUMS)
# No sysfs mount in the guest. Feed the packaged ExecCondition actual
# release notes and the exact NUL-terminated DT property, then cross them.
match() { guest /bin/bash "/$hall/match-phb110-board.sh"; }
for boot in "$split" "$k2" "$split"; do
    cp "$boot/kernel.notes" root/sys/kernel/notes
    printf '%s\0' "$(cat "$boot/combined/pair")" > "$sys/oneplus,salami-voice-pair"
    match
done
cp "$k2/kernel.notes" root/sys/kernel/notes
if match; then exit 1; fi
echo 'PASS split1 -> k2 -> split1, wrong DT refused'
rm -f "$sys/oneplus,salami-voice-pair" root/sys/kernel/notes
rmdir "$sys" root/sys/firmware/devicetree root/sys/firmware root/sys/kernel
phosh() { guest env GSETTINGS_BACKEND=memory XDG_CURRENT_DESKTOP=Phosh:GNOME gsettings get "$@"; }
phosh org.gnome.settings-daemon.plugins.power ambient-enabled | grep -Fx true
phosh org.gnome.settings-daemon.peripherals.touchscreen orientation-lock | grep -Fx false
echo 'PASS ARM64 Hall upgrade, SSC gate, brightness and orientation defaults'
rm root/usr/sbin/policy-rc.d root/tmp/old.deb
rm -rf -- root/tmp/mobile
mkdir artifacts verify
ln -s "$base" work
for file in "$base"/../artifacts/*; do
    case ${file##*/} in rootfs.tar.xz|SHA256SUMS|packages.tsv|build-id.txt) continue ;; esac
    cp -a "$file" artifacts/
done
guest dpkg-query -W > artifacts/packages.tsv
cat "$release/build-id.txt" > artifacts/build-id.txt
XZ_OPT='-T4 -0' tar --xattrs --xattrs-include='*' --acls --numeric-owner -cJpf artifacts/rootfs.tar.xz -C root .
(cd artifacts; sha256sum * > ../sums; mv ../sums SHA256SUMS)
umount root lower
bash "$repo/scripts/verify-phosh.sh" "$scratch" "$scratch/verify"
echo 'PASS PHB110 mobile external root regression'
