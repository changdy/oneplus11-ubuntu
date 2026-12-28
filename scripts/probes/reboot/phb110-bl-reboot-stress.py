import json
import os
import re
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
HOST_USB = "192.168.77.2"
HOST_WIFI = os.environ.get("SALAMI_WIFI_HOST")
USER = "salami"
EXPECTED_NOTES = "cbe633e69ab477ff296f0693a4d954ea4270016f90a2d8d030f0ff721ed2b436"
FASTBOOT = REPO_ROOT / "build/host/android/platform-tools/fastboot.exe"

TOTAL_ROUNDS = int(sys.argv[1]) if len(sys.argv) > 1 else 20
HOLD_122S_ROUNDS = {1, (TOTAL_ROUNDS + 1) // 2, TOTAL_ROUNDS}
FASTBOOT_WAIT_TIMEOUT = 90
RECONNECT_TIMEOUT = 240
STEADY_TIMEOUT = 60

OUT_DIR = REPO_ROOT / "build" / "reboot-stress-20261226"
OUT_DIR.mkdir(parents=True, exist_ok=True)
RESULTS_JSONL = OUT_DIR / "bl_results.jsonl"
LOG_FILE = OUT_DIR / "bl_run.log"


def load_sudo_password() -> str:
    txt = (REPO_ROOT / "build" / "local" / "device-access.md").read_text(encoding="utf-8")
    m = re.search(r"密码为\s*`([^`]+)`", txt)
    if not m:
        raise RuntimeError("Could not read sudo password from build/local/device-access.md")
    return m.group(1)


def log(msg: str):
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    line = f"[{ts}] {msg}"
    print(line, flush=True)
    with LOG_FILE.open("a", encoding="utf-8") as f:
        f.write(line + "\n")


def ssh_run(host: str, script: str, timeout: int = 15):
    cmd = [
        "ssh",
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=5",
        "-o", "ServerAliveInterval=5",
        "-o", "ServerAliveCountMax=2",
        f"{USER}@{host}",
        "bash -s",
    ]
    full_input = script.replace("\r\n", "\n").encode("utf-8")
    try:
        p = subprocess.run(cmd, input=full_input, capture_output=True, timeout=timeout)
        return (
            p.returncode,
            p.stdout.decode("utf-8", errors="replace"),
            p.stderr.decode("utf-8", errors="replace"),
        )
    except subprocess.TimeoutExpired as e:
        out = e.stdout.decode("utf-8", errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        err = e.stderr.decode("utf-8", errors="replace") if isinstance(e.stderr, bytes) else (e.stderr or "timeout")
        return 124, out, err
    except Exception as e:
        return 255, "", str(e)


def get_boot_id(host: str):
    rc, out, _ = ssh_run(host, "cat /proc/sys/kernel/random/boot_id\n", timeout=8)
    if rc == 0 and out.strip():
        return out.strip()
    return None


def trigger_reboot_bootloader(host: str, sudo_pw: str):
    cmd = [
        "ssh",
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=5",
        f"{USER}@{host}",
        "read -r PW; printf '%s\\n' \"$PW\" | sudo -S -p '' reboot bootloader",
    ]
    try:
        subprocess.run(cmd, input=(sudo_pw + "\n").encode("utf-8"), capture_output=True, timeout=10)
    except Exception:
        pass


def fb_cmd(args: list[str], timeout: int = 15):
    try:
        p = subprocess.run([FASTBOOT] + args, capture_output=True, timeout=timeout)
        out = p.stdout.decode("utf-8", errors="replace") + "\n" + p.stderr.decode("utf-8", errors="replace")
        return p.returncode, out.strip()
    except subprocess.TimeoutExpired:
        return 124, "timeout"
    except Exception as e:
        return 255, str(e)


def fb_getvar(name: str) -> str:
    rc, out = fb_cmd(["getvar", name], timeout=10)
    for line in out.splitlines():
        m = re.match(rf"^{re.escape(name)}:\s*(.+)$", line.strip())
        if m:
            return m.group(1).strip()
    return f"ERR({rc})"


def wait_for_fastboot(timeout: int = FASTBOOT_WAIT_TIMEOUT) -> bool:
    t0 = time.monotonic()
    while time.monotonic() - t0 < timeout:
        rc, out = fb_cmd(["devices"], timeout=8)
        if rc == 0 and "fastboot" in out.lower():
            return True
        time.sleep(1)
    return False


CHECK_SCRIPT = r"""
set +e
echo "BOOT_ID=$(cat /proc/sys/kernel/random/boot_id)"
echo "UPTIME=$(awk '{print $1}' /proc/uptime)"
echo "NOTES=$(sha256sum /sys/kernel/notes | awk '{print $1}')"
echo "SYS_STATE=$(systemctl is-system-running 2>/dev/null)"
FAILED=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | paste -sd, -)
echo "FAILED=${FAILED:-none}"
echo "GPU_SVC=$(systemctl is-active salami-prepare-gpu.service 2>/dev/null)"
echo "GREETD=$(systemctl is-active greetd.service 2>/dev/null)"
echo "AUDIO_SVC=$(systemctl is-active salami-audio-fix.service 2>/dev/null)"
echo "HALL_SVC=$(systemctl is-active salami-hall-slider.service 2>/dev/null)"
echo "NPU_SVC=$(systemctl is-active salami-cdsp-npu.service 2>/dev/null)"
echo "DOCKER_SVC=$(systemctl is-active docker.service 2>/dev/null)"
echo "DRM=$(test -c /dev/dri/renderD128 && echo ok || echo missing)"
echo "WDT_DEV=$(test -c /dev/watchdog0 && echo ok || echo missing)"
echo "WDT_NMI=$(cat /proc/sys/kernel/nmi_watchdog 2>/dev/null)"
echo "IRQ14=$(cat /proc/irq/14/effective_affinity_list 2>/dev/null)"
echo "IRQ163=$(cat /proc/irq/163/effective_affinity_list 2>/dev/null)"
echo "WIFI=$(ip -4 -o addr show wlp1s0 2>/dev/null | awk '{print $4}' | head -n1)"
echo "BAT_CAP=$(cat /sys/class/power_supply/qcom-battmgr-bat/capacity 2>/dev/null)"
echo "BAT_STATUS=$(cat /sys/class/power_supply/qcom-battmgr-bat/status 2>/dev/null)"
echo "BAT_TEMP=$(cat /sys/class/power_supply/qcom-battmgr-bat/temp 2>/dev/null)"
echo "PSTORE=$(ls -A /sys/fs/pstore 2>/dev/null | wc -l)"
"""


def parse_kv(text: str) -> dict:
    d = {}
    for line in text.splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            d[k.strip()] = v.strip()
    return d


def main():
    sudo_pw = load_sudo_password()
    log(f"=== Starting {TOTAL_ROUNDS}-round BOOTLOADER-path reboot stress test (122s hold on rounds {sorted(HOLD_122S_ROUNDS)}) ===")

    init_boot = get_boot_id(HOST_USB)
    if not init_boot:
        log("FATAL: Phone not reachable on USB SSH before BL test start.")
        sys.exit(1)
    log(f"Initial boot_id={init_boot}")

    prev_boot = init_boot
    passed = 0
    warnings = []
    failures = []

    for r in range(1, TOTAL_ROUNDS + 1):
        t0 = time.monotonic()
        log(f"--- BL Round {r}/{TOTAL_ROUNDS}: issuing 'reboot bootloader' (from boot_id={prev_boot[:8]}) ---")
        trigger_reboot_bootloader(HOST_USB, sudo_pw)

        time.sleep(5)
        if not wait_for_fastboot(FASTBOOT_WAIT_TIMEOUT):
            t_fb = round(time.monotonic() - t0, 1)
            log(f"BL Round {r}: FAIL - Phone did not appear in Bootloader Fastboot within {FASTBOOT_WAIT_TIMEOUT}s")
            rec = {"round": r, "status": "FAIL_NO_FASTBOOT", "t_fb": t_fb}
            with RESULTS_JSONL.open("a", encoding="utf-8") as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            failures.append(rec)
            sys.exit(2)

        t_fb = round(time.monotonic() - t0, 1)
        fb_userspace = fb_getvar("is-userspace")
        fb_slot = fb_getvar("current-slot")
        fb_unlocked = fb_getvar("unlocked")
        fb_slot_ok = fb_getvar("slot-successful:a")
        fb_slot_unboot = fb_getvar("slot-unbootable:a")

        if fb_userspace != "no" or fb_slot != "a" or fb_slot_ok != "yes" or fb_slot_unboot != "no":
            log(f"BL Round {r}: ABORT - Unexpected BL state: is-userspace={fb_userspace} slot={fb_slot} ok={fb_slot_ok} unboot={fb_slot_unboot}")
            sys.exit(4)

        rc_rb, out_rb = fb_cmd(["reboot"], timeout=15)
        if rc_rb != 0:
            log(f"BL Round {r}: FAIL - 'fastboot reboot' failed (rc={rc_rb}): {out_rb}")
            sys.exit(2)

        t_after_fb = time.monotonic()
        time.sleep(10)

        new_boot = None
        wifi_seen = False
        while time.monotonic() - t_after_fb < RECONNECT_TIMEOUT:
            bid = get_boot_id(HOST_USB)
            if bid and bid != prev_boot:
                new_boot = bid
                break
            if HOST_WIFI and not wifi_seen and time.monotonic() - t_after_fb > 120:
                wbid = get_boot_id(HOST_WIFI)
                if wbid and wbid != prev_boot:
                    wifi_seen = True
                    log(f"BL Round {r}: WARNING - USB SSH not back at {time.monotonic()-t_after_fb:.1f}s, Wi-Fi IS back (boot_id={wbid[:8]})")
            time.sleep(2)

        t_boot = round(time.monotonic() - t_after_fb, 1)
        if not new_boot:
            log(f"BL Round {r}: FAIL - Did not reconnect on USB within {RECONNECT_TIMEOUT}s after fastboot reboot (wifi_seen={wifi_seen})")
            rec = {"round": r, "status": "FAIL_BOOT_TIMEOUT", "t_fb": t_fb, "t_boot": t_boot, "wifi_seen": wifi_seen}
            with RESULTS_JSONL.open("a", encoding="utf-8") as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            failures.append(rec)
            sys.exit(2)

        t_steady_start = time.monotonic()
        info = {}
        while time.monotonic() - t_steady_start < STEADY_TIMEOUT:
            rc, out, _ = ssh_run(HOST_USB, CHECK_SCRIPT, timeout=15)
            if rc == 0:
                info = parse_kv(out)
                if info.get("SYS_STATE") not in ("starting", "initializing", ""):
                    break
            time.sleep(3)

        if r in HOLD_122S_ROUNDS:
            try:
                up = float(info.get("UPTIME", "0"))
            except ValueError:
                up = 0.0
            if up < 130.0:
                wait_s = int(132.0 - up)
                log(f"BL Round {r}: waiting {wait_s}s for 122s boot bandwidth guard release check...")
                time.sleep(max(1, wait_s))
            rc, out, _ = ssh_run(HOST_USB, CHECK_SCRIPT, timeout=15)
            if rc == 0:
                info = parse_kv(out)

        dmesg_info = {}
        dmesg_cmd = [
            "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
            f"{USER}@{HOST_USB}",
            "read -r PW; "
            "printf '%s\\n' \"$PW\" | sudo -S -p '' dmesg 2>/dev/null > /tmp/s_dm.txt; "
            "echo DMESG_RPMH=$(grep -ciE 'rpmh_write_batch|rpmh_rsc_batch_timeout|TCS.*timeout|MM0.*timeout|MM1.*timeout' /tmp/s_dm.txt); "
            "echo DMESG_DPU=$(grep -ciE 'mdss_runtime_resume|wait_for_commit_done|kickoff.*timeout|dsi.*commit.*fail' /tmp/s_dm.txt); "
            "echo DMESG_LOCKUP=$(grep -ciE 'soft lockup|hard lockup|rcu_sched.*stall|blocked for more than|\\bBUG:|\\bOops:|Kernel panic' /tmp/s_dm.txt); "
            "echo DMESG_EXT4=$(grep -ciE 'EXT4-fs error|orphan inodes' /tmp/s_dm.txt); "
            "echo DMESG_AUDIO=$(grep -ciE 'APM.*timeout|GPR.*not registered' /tmp/s_dm.txt); "
            "echo DMESG_IRIS=$(grep -ciE 'skip power collapse|Runtime PM usage count underflow' /tmp/s_dm.txt); "
            "printf '%s\\n' \"$PW\" | sudo -S -p '' journalctl -b -1 --no-pager -n 120 2>/dev/null > /tmp/s_pj.txt; "
            "echo PREV_90S=$(grep -ciE \"State 'stop-sigterm' timed out|timed out.*Killing\" /tmp/s_pj.txt); "
            "rm -f /tmp/s_dm.txt /tmp/s_pj.txt"
        ]
        p_dm = subprocess.run(dmesg_cmd, input=(sudo_pw + "\n").encode("utf-8"), capture_output=True, timeout=25)
        if p_dm.returncode == 0:
            dmesg_info = parse_kv(p_dm.stdout.decode("utf-8", errors="replace"))

        t_total = round(time.monotonic() - t0, 1)
        rec = {
            "round": r,
            "boot_id": new_boot,
            "t_fb": t_fb,
            "t_boot": t_boot,
            "t_total": t_total,
            "held_122s": r in HOLD_122S_ROUNDS,
            "fb_userspace": fb_userspace,
            "fb_slot": fb_slot,
            "fb_unlocked": fb_unlocked,
            "fb_slot_ok": fb_slot_ok,
            **info,
            **dmesg_info,
        }

        issues = []
        if rec.get("NOTES") != EXPECTED_NOTES:
            issues.append(f"notes_mismatch={rec.get('NOTES','')[:12]}")
        if rec.get("SYS_STATE") != "running":
            issues.append(f"sys_state={rec.get('SYS_STATE')}")
        if rec.get("FAILED") not in ("none", "", None):
            issues.append(f"failed={rec.get('FAILED')}")
        if rec.get("DRM") != "ok":
            issues.append("drm_missing")
        if rec.get("WDT_DEV") != "ok" or rec.get("WDT_NMI") != "1":
            issues.append(f"wdt={rec.get('WDT_DEV')}/{rec.get('WDT_NMI')}")
        if rec.get("IRQ14") != "1" or rec.get("IRQ163") != "2":
            issues.append(f"irq={rec.get('IRQ14')}/{rec.get('IRQ163')}")
        if rec.get("PSTORE") not in ("0", "", None):
            issues.append(f"pstore={rec.get('PSTORE')}")
        for k in ("DMESG_RPMH", "DMESG_DPU", "DMESG_LOCKUP", "DMESG_EXT4", "DMESG_AUDIO", "DMESG_IRIS", "PREV_90S"):
            v = rec.get(k, "0")
            if v not in ("0", "", None):
                issues.append(f"{k}={v}")

        rec["issues"] = issues
        rec["status"] = "PASS" if not issues else "WARN"
        with RESULTS_JSONL.open("a", encoding="utf-8") as f:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")

        if not issues:
            passed += 1
        else:
            warnings.append(rec)

        bat_t = rec.get("BAT_TEMP", "0")
        bat_c = rec.get("BAT_CAP", "0")
        bat_s = rec.get("BAT_STATUS", "?")
        try:
            temp_c = int(bat_t) / 10.0
        except ValueError:
            temp_c = 0.0
        try:
            cap_pct = int(bat_c)
        except ValueError:
            cap_pct = 100

        log(
            f"BL Round {r}/{TOTAL_ROUNDS}: {rec['status']} | fb={t_fb}s boot={t_boot}s total={t_total}s "
            f"up={rec.get('UPTIME')}s state={rec.get('SYS_STATE')} failed={rec.get('FAILED')} "
            f"drm={rec.get('DRM')} wdt={rec.get('WDT_DEV')} irq={rec.get('IRQ14')}/{rec.get('IRQ163')} "
            f"wifi={rec.get('WIFI') or 'none'} bat={cap_pct}%({bat_s},{temp_c:.1f}C) "
            f"issues={issues or 'none'}"
        )

        prev_boot = new_boot

        if temp_c > 45.0:
            log(f"SAFETY STOP: battery temperature {temp_c:.1f}C > 45.0C")
            sys.exit(3)
        if cap_pct < 15 and bat_s != "Charging":
            log(f"SAFETY STOP: battery {cap_pct}% and status={bat_s}")
            sys.exit(3)

    log(f"=== BL COMPLETE: {passed}/{TOTAL_ROUNDS} clean PASS, {len(warnings)} WARN, {len(failures)} FAIL ===")


if __name__ == "__main__":
    main()
