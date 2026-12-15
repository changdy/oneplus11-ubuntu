#!/usr/bin/python3 -IB
"""One bounded PHB110 boot check for the observed IMS data-call collision."""
import json
import os
from pathlib import Path
import re
import subprocess
import time

VOICE = "81voltd.service"
MODEM = "ModemManager.service"
MM = "org.freedesktop.ModemManager1"
CHECK = Path(__file__).resolve().with_name("check-ims")
ONCE = Path("/run/salami-ims-boot/checked")
READY = Path("/var/lib/rmtfs/.salami-mobile-ready")
ERROR = "call-already-present"
BOOT_WINDOW = 300


class Uncertain(Exception):
    pass


def command(*args, timeout=6):
    result = subprocess.run(args, capture_output=True, text=True, timeout=timeout,
                            env={**os.environ, "LC_ALL": "C"})
    if result.returncode:
        raise Uncertain
    return result.stdout.strip()


def properties(output, separator):
    data = {}
    for line in output.splitlines():
        name, sep, value = line.partition(separator)
        if not sep or name in data:
            raise Uncertain
        data[name] = value
    return data


def identity(unit):
    state = properties(command("systemctl", "show", unit,
                               "-p", "ActiveState,SubState,InvocationID,MainPID"), "=")
    invocation = state["InvocationID"]
    if (state["ActiveState"] != "active" or state["SubState"] != "running" or
            int(state["MainPID"]) <= 1 or not re.fullmatch("[0-9a-f]{32}", invocation)
            or not int(invocation, 16)):
        raise Uncertain
    return invocation


def services():
    if (time.clock_gettime(time.CLOCK_BOOTTIME) >= BOOT_WINDOW or not READY.exists() or
            Path("/run/systemd/shutdown/scheduled").exists()):
        raise Uncertain
    return identity(MODEM), identity(VOICE)


def collision(invocation):
    # Only this invocation. Do not replay an error from an earlier service.
    lines = command("journalctl", "-q", "--no-pager", "-b", "-o", "cat",
                    "_SYSTEMD_UNIT=" + VOICE, "_SYSTEMD_INVOCATION_ID=" + invocation)
    return any("Failed to connect:" in line and ERROR in line for line in lines.splitlines())


def snapshot():
    data = properties(command("/usr/bin/python3", "-IB", str(CHECK), "--pdp", "--settings",
                              timeout=18), ": ")
    if data["registration"] == "registered":
        return "registered"
    if (data["registration"] == "unregistered" and data["IMS data session"] == "inactive"
            and data["voice service"] in ("not reported", "unavailable")
            and data["SMS service"] in ("not reported", "unavailable")
            and data["IMS voice setting"] == "enabled"
            and data["IMS service setting"] in ("enabled", "not reported")):
        return "disconnected"
    return "other"


def idle():
    listing = json.loads(command("mmcli", "-L", "-J", "--timeout=3"))["modem-list"]
    if (not isinstance(listing, list) or len(listing) != 1 or
            not re.fullmatch(r"/org/freedesktop/ModemManager1/Modem/\d+", listing[0])):
        raise Uncertain
    modem = listing[0]
    info = json.loads(command("mmcli", "-m", modem, "-J", "--timeout=3"))["modem"]["generic"]
    if info["state"] not in ("registered", "connected"):
        raise Uncertain
    # Re-read calls last. This includes incoming, held and dialling calls.
    calls = command("busctl", "--system", "--auto-start=no", "--timeout=3s",
                    "get-property", MM, modem, MM + ".Modem.Voice", "Calls")
    if calls != "ao 0":
        raise Uncertain
    return modem


def check():
    initial = services()
    time.sleep(20)
    if services() != initial:
        return "service changed"
    state = snapshot()
    if state == "registered":
        return "registered without retry"
    if not collision(initial[1]):
        return "no matching connection failure"
    if state != "disconnected":
        return "registration in progress or policy prevents retry"
    modem = idle()
    # Allow the modem time to finish registration without intervention.
    time.sleep(35)
    if services() != initial:
        return "service changed during grace period"
    state = snapshot()
    if state == "registered":
        return "registered during grace period"
    if state != "disconnected":
        return "state changed during grace period"
    if services() != initial or idle() != modem:
        return "modem changed"
    # No start of a stopped daemon. Do not replace a pending stop/shutdown.
    command("systemctl", "--no-block", "--job-mode=fail", "try-restart", VOICE)
    print("IMS boot: requested one 81voltd retry after call-already-present", flush=True)
    for _ in range(3):
        time.sleep(12)
        if identity(MODEM) != initial[0]:
            return "modem manager changed after retry"
        if identity(VOICE) != initial[1] and snapshot() == "registered":
            return "registered after retry"
    return "retry limit reached"


def main():
    try:
        ONCE.mkdir(mode=0o700)
    except FileExistsError:
        return
    try:
        result = check()
    except (OSError, KeyError, TypeError, ValueError, subprocess.SubprocessError, Uncertain):
        # Never print raw modem output, call metadata or command arguments.
        result = "stopped on busy or unavailable state"
    print("IMS boot: " + result, flush=True)


if __name__ == "__main__":
    main()
