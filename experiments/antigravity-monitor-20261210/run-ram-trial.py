#!/usr/bin/env python3
"""Run non-destructive PHB110 read-only RAM trial via orderly Fastboot entry and capture full telemetry."""

import argparse
import hashlib
import json
import logging
import os
from pathlib import Path
import re
import subprocess
import sys
import time

MONITOR_DIR = Path(__file__).resolve().parent
REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(MONITOR_DIR))
import monitor  # noqa: E402

FASTBOOT = REPO / "build/host/android/platform-tools/fastboot.exe"
RAM_IMG = MONITOR_DIR / "ram-trial" / "boot-rpmh-ram.img"
ENTER_FB = REPO / "scripts" / "enter-salami-fastboot.sh"
RELAY_SCRIPT = REPO / "scripts" / "salami-kernel-relay.py"
RETURN_AT_SECONDS = 180
RELAY_KEY = MONITOR_DIR / "relay.key"
OUT_DIR = MONITOR_DIR / "ram-trial-live-1"


def log(msg):
    line = f"{monitor.now_str()} {msg}"
    print(line, flush=True)
    with (OUT_DIR / "observer.log").open("a", encoding="utf-8") as f:
        f.write(line + "\n")


def run_fastboot(*args, timeout=30):
    res = subprocess.run(
        [str(FASTBOOT), *args],
        capture_output=True, text=True, timeout=timeout,
    )
    return res.returncode, res.stdout, res.stderr


def wait_ssh_boot(exclude_boot_ids, timeout_s, desc, *, installed=False):
    deadline = time.monotonic() + timeout_s
    last_err = None
    identity = "cat /proc/sys/kernel/random/boot_id; uname -r; cut -d' ' -f1 /proc/uptime"
    if installed:
        identity = "test ! -e /run/salami-userdata-trial/boot-id || exit 1; " + identity
    while time.monotonic() < deadline:
        client = None
        try:
            client = monitor.connect(timeout=2)
            lines = monitor.checked_ssh(client, identity, timeout=4).splitlines()
            if len(lines) >= 3 and lines[0] not in exclude_boot_ids:
                log(f"{desc} SSH ready: boot_id={lines[0]} kernel={lines[1]} uptime={lines[2]}s")
                return client, lines[0], lines[1], float(lines[2])
            client.close()
        except Exception as exc:
            s = f"{type(exc).__name__}: {exc}"
            if s != last_err:
                log(f"{desc} SSH waiting: {s}")
                last_err = s
            if client is not None:
                client.close()
        time.sleep(2.0)
    raise TimeoutError(f"{desc} did not become reachable over SSH within {timeout_s}s")


TRIAL_CHECK_CMD = r"""
echo "=== IDENTITY ==="
uname -a
printf "boot_id="; cat /proc/sys/kernel/random/boot_id
printf "trial_boot_id="; cat /run/salami-userdata-trial/boot-id 2>/dev/null || echo MISSING
printf "uptime="; cut -d' ' -f1 /proc/uptime
echo "=== MOUNTS ==="
findmnt -o TARGET,SOURCE,FSTYPE,OPTIONS -M /
findmnt -o TARGET,SOURCE,FSTYPE,OPTIONS -M /run/salami-userdata-trial/lower
echo "=== UFS_RO ==="
for d in /sys/block/sd[a-f]; do echo "$d ro=$(cat $d/ro)"; done
echo "=== MDSS_POWER ==="
for f in control runtime_status runtime_usage runtime_suspended_time; do
    printf "%s=" "$f"
    cat "/sys/devices/platform/soc@0/ae00000.display-subsystem/power/$f" 2>/dev/null || echo NA
done
echo "=== SMMU_FAULTS_COUNT ==="
dmesg | grep -c "arm-smmu 15000000.iommu: Unhandled context fault" || true
echo "=== DMESG_KEY ==="
dmesg -T | grep -Ei "preserved .* boot mappings|15000000\.iommu|msm-mdss|msm_dpu|panel-samsung|rpmh|TCS wait|Error sending AMC|deferred probe timeout|blocked for more than|IPA driver|received modem|pstore|ramoops" || true
echo "=== FAILED_UNITS ==="
systemctl --failed --no-pager
echo "=== TIMERS ==="
systemctl list-timers --all --no-pager | grep -E "NEXT|salami-rpmh-trial-return" || true
echo "=== DSTATE ==="
ps -eo pid,stat,comm | awk '$2 ~ /D/' || true
echo "=== NET ==="
ip -br a
echo "=== MODEM ==="
mmcli -L || true
echo "=== DRI ==="
ls -l /dev/dri/by-path 2>/dev/null || true
echo "=== DISPLAY ==="
for p in /sys/class/drm/card*-DSI-1/dpms /sys/class/drm/card*-DSI-1/enabled /sys/class/backlight/*/bl_power /sys/class/backlight/*/brightness; do
    [ -e "$p" ] && printf "%s=%s\n" "$p" "$(cat "$p")"
done
"""

RETURN_CHECK_CMD = r"""
echo "=== IDENTITY ==="
uname -a
printf "boot_id="; cat /proc/sys/kernel/random/boot_id
printf "trial_present="; [ -e /run/salami-userdata-trial/boot-id ] && echo YES || echo NO
printf "uptime="; cut -d' ' -f1 /proc/uptime
echo "=== PSTORE ==="
ls -la /sys/fs/pstore 2>/dev/null || true
echo "=== FAILED_UNITS ==="
systemctl --failed --no-pager
echo "=== DSTATE ==="
ps -eo pid,stat,comm | awk '$2 ~ /D/' || true
echo "=== MODEM ==="
mmcli -L || true
"""


def main(trial_action=None, return_action="reboot", logout_idle=False, return_probe=None):
    global RAM_IMG, OUT_DIR
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--already-in-fastboot", action="store_true")
    parser.add_argument("--img", default=str(RAM_IMG))
    parser.add_argument("--expected-sha256", default="")
    parser.add_argument("--out-dir", default=str(OUT_DIR))
    args = parser.parse_args()
    transport_log = logging.getLogger("paramiko.transport")
    transport_log.addHandler(logging.NullHandler())
    transport_log.propagate = False

    RAM_IMG = Path(args.img).resolve()
    OUT_DIR = Path(args.out_dir).resolve()
    monitor.get_password()
    assert FASTBOOT.is_file(), f"Missing fastboot.exe at {FASTBOOT}"
    assert RAM_IMG.is_file(), f"Missing boot-rpmh-ram.img at {RAM_IMG}"
    assert RELAY_KEY.is_file(), f"Missing relay.key at {RELAY_KEY}"
    actual_sha256 = hashlib.sha256(RAM_IMG.read_bytes()).hexdigest()
    if args.expected_sha256:
        assert actual_sha256 == args.expected_sha256.lower(), f"RAM_IMG SHA256 mismatch: {actual_sha256} != {args.expected_sha256}"
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for p in ("observer.log", "fastboot.log", "relay-collect.log", "trial-state.log", "trial-state-late.log", "trial-dmesg.log", "trial-dmesg-late.log", "return-state.log", "return-pstore.log"):
        (OUT_DIR / p).unlink(missing_ok=True)

    # Keep the kernel relay open across bootloader entry and both boots.
    relay_seconds = RETURN_AT_SECONDS + (600 if return_probe else 300)
    with (OUT_DIR / "relay-stdout.log").open("w", encoding="utf-8") as relay_output:
        relay_proc = subprocess.Popen(
            [
                sys.executable, str(RELAY_SCRIPT), "collect",
                "--peer", monitor.HOST, "--source", monitor.SOURCE,
                "--key", str(RELAY_KEY), "--seconds", str(relay_seconds),
                "--output", str(OUT_DIR / "relay-collect.log"),
            ],
            stdout=relay_output,
            stderr=subprocess.STDOUT,
        )
    log(f"Started kernel relay collector pid={relay_proc.pid} img_sha256={actual_sha256}")

    serial = None
    bootloader_verified = False
    try:
        if args.already_in_fastboot:
            old_boot_id = os.environ["SALAMI_TRIAL_PREVIOUS_BOOT_ID"]
            if not re.fullmatch(r"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}", old_boot_id):
                raise ValueError("Invalid previous boot ID")
            log(f"Skipping SSH reboot (--already-in-fastboot); previous boot_id={old_boot_id}")
        else:
            # 2. Preflight built-in OS
            with monitor.connect(timeout=5) as client:
                lines = monitor.checked_ssh(
                    client, "cat /proc/sys/kernel/random/boot_id; uname -r; cut -d' ' -f1 /proc/uptime", timeout=5
                ).splitlines()
                old_boot_id, old_kernel, old_up = lines[0], lines[1], lines[2]
                log(f"Built-in OS preflight: boot_id={old_boot_id} kernel={old_kernel} uptime={old_up}s")

                # Upload LF-normalized enter-salami-fastboot.sh
                payload = ENTER_FB.read_bytes().replace(b"\r\n", b"\n")
                sftp = client.open_sftp()
                try:
                    with sftp.file("/tmp/enter-salami-fastboot.sh", "wb") as rf:
                        rf.write(payload)
                    sftp.chmod("/tmp/enter-salami-fastboot.sh", 0o755)
                finally:
                    sftp.close()
                log("Uploaded /tmp/enter-salami-fastboot.sh")

                command = "sh /tmp/enter-salami-fastboot.sh"
                if logout_idle:
                    command += " --logout-idle"
                code, out, err = monitor.run_ssh(client, command, sudo=True, timeout=55)
                log(f"enter-salami-fastboot.sh exit={code} out={out.strip()!r} err={err.strip()!r}")
                if code == -1 and 'Reboot parameter on logind: s "bootloader"' in out:
                    log("SSH closed after the reboot parameter was verified; waiting for USB Fastboot")
                elif code != 0:
                    raise RuntimeError(f"enter-salami-fastboot.sh failed: exit={code} {out} {err}")

        # 3. Wait for fastboot device
        fb_deadline = time.monotonic() + 60
        while time.monotonic() < fb_deadline:
            rc, out, err = run_fastboot("devices", timeout=5)
            devices = [parts[0] for line in out.splitlines()
                       if len(parts := line.split()) >= 2 and parts[1] == "fastboot"]
            if len(devices) > 1:
                raise RuntimeError("More than one Fastboot device is attached")
            if rc == 0 and devices:
                serial = devices[0]
            if serial:
                break
            time.sleep(0.5)
        if not serial:
            raise TimeoutError("Device did not enter fastboot mode within 60s")
        log("One USB Fastboot device detected")

        # 4. Assert fastboot vars
        fb_log = OUT_DIR / "fastboot.log"
        expected = {
            "product": "kalama",
            "is-userspace": "no",
            "unlocked": "yes",
            "current-slot": "a",
            "slot-unbootable:a": "no",
            "slot-successful:a": "yes",
        }
        with fb_log.open("w", encoding="utf-8") as f:
            print(f"# Fastboot prechecks at {monitor.now_str()}", file=f)
            for var, exp in expected.items():
                rc, out, err = run_fastboot("-s", serial, "getvar", var, timeout=10)
                combined = (out + "\n" + err).strip()
                print(f"$ fastboot getvar {var}\n{combined}", file=f)
                m = re.search(rf"^{re.escape(var)}:\s*(.+)$", combined, re.M)
                val = m.group(1).strip() if m else ""
                if val != exp:
                    raise RuntimeError(f"Fastboot var {var} expected {exp!r}, got {val!r}")
            bootloader_verified = True

            # 5. Temporary fastboot boot
            t_fb_boot = time.monotonic()
            print(f"\n# Temporary fastboot boot {RAM_IMG} at {monitor.now_str()}", file=f)
            rc, out, err = run_fastboot("-s", serial, "boot", str(RAM_IMG), timeout=60)
            print(f"exit={rc}\n{out}\n{err}", file=f)
            if rc != 0:
                raise RuntimeError(f"fastboot boot failed rc={rc}: {err}")
        log(f"fastboot boot accepted in {time.monotonic() - t_fb_boot:.2f}s")

        # Losing trial SSH must not close the relay before the recovery boot.
        excluded_boot_ids = {old_boot_id}
        trial_started = t_fb_boot
        trial_error = None
        try:
            t_trial_client, trial_boot_id, _, trial_up = wait_ssh_boot(excluded_boot_ids, 150, "RAM-trial")
            excluded_boot_ids.add(trial_boot_id)
            trial_started = time.monotonic() - trial_up
            capture_trial(t_trial_client, trial_started, trial_action)
        except (OSError, monitor.paramiko.SSHException) as exc:
            trial_error = exc
            log(f"Trial capture interrupted: {type(exc).__name__}: {exc}. Keeping the kernel relay open through recovery.")

        # 7. Wait for the installed boot_a to return.
        if return_action == "poweroff":
            log(f"Waiting for power-off at {RETURN_AT_SECONDS}s and the field operator's power-on...")
        else:
            log(f"Waiting for {RETURN_AT_SECONDS}s automatic return reboot back to built-in boot_a...")
        time.sleep(max(0.0, trial_started + RETURN_AT_SECONDS - 10.0 - time.monotonic()))
        ret_client, _, _, _ = wait_ssh_boot(excluded_boot_ids, 240, "Built-in return", installed=True)
        return_error = None
        try:
            capture_return(ret_client)
        except (OSError, monitor.paramiko.SSHException) as exc:
            if return_probe is None:
                raise
            return_error = exc
            log(f"Initial return snapshot interrupted: {type(exc).__name__}: {exc}")
        if return_probe is not None:
            return_probe(old_boot_id)

        # Let relay settle a few seconds on return boot then stop cleanly
        time.sleep(8)
        if trial_error is not None:
            raise trial_error
        if return_error is not None:
            raise return_error
        log("RAM TRIAL LIVE VERIFICATION SEQUENCE COMPLETED")
    except Exception:
        if bootloader_verified and return_action == "reboot":
            try:
                rc, out, _ = run_fastboot("devices", timeout=5)
                if rc == 0 and any(line.split() == [serial, "fastboot"] for line in out.splitlines()):
                    rc, _, _ = run_fastboot("-s", serial, "reboot", timeout=10)
                    log(f"Recovery reboot for the verified Fastboot device returned {rc}")
            except (OSError, subprocess.TimeoutExpired) as exc:
                log(f"Recovery could not contact the verified Fastboot device: {type(exc).__name__}")
        raise
    finally:
        if relay_proc.poll() is None:
            relay_proc.terminate()
            try:
                relay_proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                relay_proc.kill()


def capture_trial(client, trial_started, trial_action):
    with client:
        code, out, err = monitor.run_ssh(client, TRIAL_CHECK_CMD, sudo=True, timeout=30)
        (OUT_DIR / "trial-state.log").write_text(f"exit={code}\n{out}\n=== STDERR ===\n{err}", encoding="utf-8")
        log(f"Collected trial-state.log (exit={code})")
        if trial_action is not None and code == 0:
            try:
                trial_action(client, return_at=trial_started + RETURN_AT_SECONDS)
            except Exception as exc:
                log(f"Trial action failed: {type(exc).__name__}: {exc}")
        code, _, err = monitor.run_ssh(client, "dmesg -e --color=never", sudo=True,
                                       out_path=OUT_DIR / "trial-dmesg.log", timeout=30)
        log(f"Collected trial-dmesg.log (exit={code} err={err.strip()!r})")

    # Wait for rmtfs, ModemManager and Phosh to settle before the second snapshot.
    wait_late = max(0.0, trial_started + 75.0 - time.monotonic())
    if wait_late > 0:
        log(f"Waiting {wait_late:.1f}s for settled late snapshot (uptime~75s)...")
        time.sleep(wait_late)
    try:
        with monitor.connect(timeout=5) as late_client:
            code, out, err = monitor.run_ssh(late_client, TRIAL_CHECK_CMD, sudo=True, timeout=30)
            (OUT_DIR / "trial-state-late.log").write_text(f"exit={code}\n{out}\n=== STDERR ===\n{err}", encoding="utf-8")
            log(f"Collected trial-state-late.log (exit={code})")
            code, _, err = monitor.run_ssh(late_client, "dmesg -e --color=never", sudo=True,
                                           out_path=OUT_DIR / "trial-dmesg-late.log", timeout=30)
            log(f"Collected trial-dmesg-late.log (exit={code} err={err.strip()!r})")
    except Exception as exc:
        log(f"Late snapshot error: {exc}")


def capture_return(client):
    with client:
        code, out, err = monitor.run_ssh(client, RETURN_CHECK_CMD, sudo=True, timeout=25)
        (OUT_DIR / "return-state.log").write_text(f"exit={code}\n{out}\n=== STDERR ===\n{err}", encoding="utf-8")
        log(f"Collected return-state.log (exit={code})")
        code, out, err = monitor.run_ssh(
            client,
            "for f in /sys/fs/pstore/*; do [ -e \"$f\" ] && echo \"=== $f ===\" && tail -n 120 \"$f\"; done || true",
            sudo=True, timeout=20,
        )
        (OUT_DIR / "return-pstore.log").write_text(f"exit={code}\n{out}\n{err}", encoding="utf-8")
        log(f"Collected return-pstore.log (exit={code})")


if __name__ == "__main__":
    main()
