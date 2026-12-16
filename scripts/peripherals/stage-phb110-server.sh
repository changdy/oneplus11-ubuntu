#!/usr/bin/env bash
# Assemble an ephemeral upper layer only. The device keeps its desktop,
# modem, firmware, accounts and original target. No package installation.
set -euo pipefail
umask 022
[[ $EUID == 0 && $# == 2 ]] || { echo "Usage: $0 PHOSH_SERVER_BUILD NEW_OUTPUT" >&2; exit 2; }
build=$(realpath -e "$1")
out=$(realpath -m "$2")
cd "$(dirname "$0")/../.."
mkdir -m0700 "$out"
root=$out/payload
units=$root/etc/systemd/system
mkdir -p "$units"/{timers,multi-user}.target.wants "$root/etc/udev/rules.d"
sha256sum scripts/{stage-server-ram.sh,peripherals/stage-phb110-server.sh} \
    config/phosh-server/{samba-ram.files,smb.conf,zram.conf,cockpit-local.conf} > "$out/inputs.sha256"
cat > "$units/salami-rpmh-trial-return.service" <<'UNIT'
[Unit]
Description=Reboot from the read-only PHB110 server trial
ConditionPathExists=/run/salami-server-trial/boot-id

[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl --no-block reboot
UNIT
cat > "$units/salami-rpmh-trial-return.timer" <<'UNIT'
[Unit]
Description=Return to the installed boot after six minutes
ConditionPathExists=/run/salami-server-trial/boot-id

[Timer]
OnBootSec=360s
AccuracySec=1s
UNIT
ln -s ../salami-rpmh-trial-return.timer "$units/timers.target.wants/"
cat > "$root/etc/udev/rules.d/60-salami-ufs-read-only.rules" <<'RULE'
ACTION=="add", SUBSYSTEM=="block", KERNELS=="1d84000.ufshc", ATTR{ro}=="0", RUN+="/usr/sbin/blockdev --setro %N"
RULE
bash scripts/stage-server-ram.sh "$build" "$root" "$out" --split
cp "$build/artifacts/SHA256SUMS" "$out/phosh.sha256"
sha256sum --quiet --strict -c "$out/inputs.sha256"
(cd "$out"
 tar --sort=name --format=gnu --owner=0 --group=0 --mtime=@0 -C payload -cf server.tar .
 tar -tvf server.tar > server.files
 sha256sum server.tar server.files phosh.sha256 server-packages.tsv inputs.sha256 > SHA256SUMS
 cat SHA256SUMS)
