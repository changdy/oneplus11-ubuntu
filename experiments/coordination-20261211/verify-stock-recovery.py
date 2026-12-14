"""Verify a recovered PHB110 over pinned SSH and check read-only UFS progress."""

import argparse
import os
from pathlib import Path
import re
import sys
import threading
import time
import uuid


REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "build/antigravity-monitor-20261210"))
import monitor


SERVICES = ("ssh.service", "ModemManager.service", "docker.service")
IDENTITY = r"""
set -eu
export LC_ALL=C
printf 'boot=%s\n' "$(cat /proc/sys/kernel/random/boot_id)"
printf 'uptime=%s\n' "$(cut -d . -f 1 /proc/uptime)"
printf 'build=%s\n' "$(cat /etc/salami-userdata-build)"
printf 'kernel=%s\n' "$(uname -r)"
printf 'root=%s\n' "$(findmnt -rn -o SOURCE,FSTYPE /)"
printf 'root_options=%s\n' "$(findmnt -rn -o OPTIONS /)"
printf 'trial=%s\n' "$(test -e /run/salami-userdata-trial/boot-id && echo yes || echo no)"
for service in ssh.service ModemManager.service docker.service graphical.target; do
    printf '%s=%s\n' "$service" "$(systemctl is-active "$service" || true)"
done
"""
STORAGE = r"""
set -eu
export LC_ALL=C
stat=/sys/class/block/sda14/stat
read -r reads _ sectors _ writes rest < "$stat"
printf 'before reads=%s read_sectors=%s writes=%s\n' "$reads" "$sectors" "$writes"
timeout --kill-after=2s 8s python3 - <<'PY'
import mmap
import os

size = 65536
fd = os.open("/usr/sbin/ModemManager", os.O_RDONLY | os.O_DIRECT)
try:
    with mmap.mmap(-1, size) as buffer:
        if os.preadv(fd, [buffer], 0) != size:
            raise SystemExit("Short direct read of the installed ModemManager")
finally:
    os.close(fd)
PY
read -r reads_after _ sectors_after _ writes_after rest < "$stat"
printf 'after reads=%s read_sectors=%s writes=%s\n' "$reads_after" "$sectors_after" "$writes_after"
test "$((sectors_after - sectors))" -ge 128
journal_blocked() {
    ps -e -o stat=,comm= | awk '$1 ~ /^D/ && $2 ~ /^jbd2\/sda14/ {print $2}'
}
blocked=$(journal_blocked)
if test -n "$blocked"; then
    sleep 1
    if test -n "$(journal_blocked)"; then
        printf 'root journal thread still blocked: %s\n' "$blocked" >&2
        exit 1
    fi
fi
printf 'readonly_ufs_probe=65536 bytes\n'
"""


class RecoveryPending(Exception):
    pass


def check_identity(output, previous_boot, *, require_graphical=False):
    state = dict(line.split("=", 1) for line in output.splitlines() if "=" in line)
    boot = uuid.UUID(state["boot"])
    if boot == previous_boot:
        raise RecoveryPending("The phone still reports the previous boot ID")
    if (
        state.get("build") != monitor.EXPECTED_BUILD
        or state.get("root") != monitor.EXPECTED_ROOT
        or state.get("kernel") != "7.3.5-salami-phosh-adsp-rpmh-trial"
        or state.get("trial") != "no"
        or "rw" not in state.get("root_options", "").split(",")
    ):
        raise RecoveryPending("The authenticated phone has not entered the expected installed root")
    if int(state["uptime"]) < 180:
        raise RecoveryPending(f"Installed system uptime is {state['uptime']} seconds")
    required = (*SERVICES, "graphical.target") if require_graphical else SERVICES
    inactive = [service for service in required if state.get(service) != "active"]
    if inactive:
        raise RecoveryPending("Waiting for " + ", ".join(inactive))
    return boot


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--previous-boot", type=uuid.UUID, required=True)
    parser.add_argument("--wait", type=int, default=0, metavar="SECONDS")
    parser.add_argument("--require-graphical", action="store_true")
    args = parser.parse_args()
    if args.wait < 0:
        parser.error("--wait must be nonnegative")
    if not os.environ.get("SALAMI_SSH_PASS"):
        raise SystemExit("SALAMI_SSH_PASS is required for a field run")

    deadline = time.monotonic() + args.wait
    with args.evidence.open("x", encoding="utf-8", buffering=1) as log:
        while True:
            storage_started = False
            try:
                with monitor.connect(timeout=5) as device:
                    watchdog = threading.Timer(24, device.close)
                    watchdog.daemon = True
                    watchdog.start()
                    try:
                        identity = monitor.checked_ssh(device, IDENTITY, timeout=7)
                        log.write(f"{monitor.now_str()}\n{identity}\n")
                        boot = check_identity(identity, args.previous_boot, require_graphical=args.require_graphical)
                        storage_started = True
                        code, output, errors = monitor.run_ssh(device, STORAGE, timeout=12)
                        log.write(f"{output}{errors}storage_exit={code}\n")
                        if code or "readonly_ufs_probe=65536 bytes" not in output.splitlines():
                            raise SystemExit(f"Installed root storage check failed. See {args.evidence}")
                    finally:
                        watchdog.cancel()
                message = f"SALAMI_STOCK_RECOVERY_OK {boot}"
                print(message)
                log.write(message + "\n")
                return
            except (RecoveryPending, OSError, monitor.paramiko.SSHException) as error:
                message = str(error) if isinstance(error, RecoveryPending) else type(error).__name__
                log.write(f"{monitor.now_str()} {message}\n")
                if storage_started or time.monotonic() >= deadline:
                    raise SystemExit(f"Installed recovery is not verified ({message}). See {args.evidence}")
                time.sleep(min(15, max(0, deadline - time.monotonic())))


if __name__ == "__main__":
    main()
