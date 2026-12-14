#!/usr/bin/env python3
"""Non-interactive PHB110 SSH monitor, uploader, preflight, and reboot-cycle harness."""

import argparse
import datetime as dt
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shlex
import socket
import subprocess
import sys
import time

REPO = Path(__file__).resolve().parents[2]
MONITOR_DIR = Path(__file__).resolve().parent
DEPS_DIR = REPO / "build" / "reboot-monitor-20261209-221322" / "deps"
KNOWN_HOSTS = REPO / "build" / "userdata-install-20261205" / "ready-c" / "usb-known-hosts"
DEFAULT_RELAY_SCRIPT = REPO / "scripts" / "salami-kernel-relay.py"
FALLBACK_RELAY_SCRIPT = REPO / "build" / "recovery-20261210" / "salami-kernel-relay.py"

CST = dt.timezone(dt.timedelta(hours=8))
HOST = "192.168.77.2"
SOURCE = "192.168.77.10"
EXPECTED_MODEL = "OnePlus 11 (salami)"
EXPECTED_BUILD = "phb110-ubuntu-userdata-20261205T050700Z"
EXPECTED_ROOT = "/dev/sda14 ext4"

sys.path.insert(0, str(DEPS_DIR))
import paramiko  # noqa: E402


def now_str():
    return dt.datetime.now(CST).isoformat(sep=" ", timespec="milliseconds")


def get_password():
    pw = os.environ.get("SALAMI_SSH_PASS")
    if not pw:
        raise RuntimeError("SALAMI_SSH_PASS environment variable is not set")
    return pw


def resolve_usb_ifindex():
    """Return Windows interface index for UsbNcm Host Device (or None if disconnected)."""
    ps = (
        "Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue | "
        "Where-Object { $_.InterfaceDescription -like '*UsbNcm*' -and $_.Status -eq 'Up' } | "
        "Select-Object -First 1 -ExpandProperty ifIndex"
    )
    res = subprocess.run(
        ["powershell", "-NoProfile", "-Command", ps],
        capture_output=True, text=True, timeout=8,
    )
    val = res.stdout.strip()
    if val.isdigit():
        return int(val)
    return None


def connect(timeout=4):
    pw = get_password()
    sock = socket.create_connection((HOST, 22), timeout=timeout, source_address=(SOURCE, 0))
    client = paramiko.SSHClient()
    client.load_host_keys(str(KNOWN_HOSTS))
    try:
        client.connect(
            HOST, username="salami", password=pw, sock=sock,
            timeout=timeout, banner_timeout=timeout, auth_timeout=timeout,
            allow_agent=False, look_for_keys=False,
        )
    except Exception:
        client.close()
        sock.close()
        raise
    return client


def open_channel(client, command, *, sudo=False):
    pw = get_password() if sudo else None
    remote = "sudo -S -p '' -- sh -c " + shlex.quote(command) if sudo else command
    transport = client.get_transport()
    stream = transport.open_session(timeout=6)
    stream.settimeout(6)
    stream.exec_command(remote)
    if sudo:
        stream.sendall((pw + "\n").encode())
    stream.shutdown_write()
    return stream


def drain_stream(stream, out_buf, err_buf):
    for _ in range(64):
        progressed = False
        if stream.recv_ready():
            out_buf.write(stream.recv(65536))
            progressed = True
        if stream.recv_stderr_ready():
            err_buf.write(stream.recv_stderr(65536))
            progressed = True
        if not progressed:
            break


def run_ssh(client, command, *, sudo=False, out_path=None, timeout=20):
    with open_channel(client, command, sudo=sudo) as stream:
        out_ctx = Path(out_path).open("wb") if out_path else io.BytesIO()
        err_ctx = io.BytesIO()
        with out_ctx as out_f, err_ctx as err_f:
            deadline = time.monotonic() + timeout
            while True:
                drain_stream(stream, out_f, err_f)
                if stream.exit_status_ready():
                    drain_stream(stream, out_f, err_f)
                    code = stream.recv_exit_status()
                    break
                if time.monotonic() >= deadline:
                    raise TimeoutError(f"Remote command exceeded {timeout}s: {command[:80]}")
                time.sleep(0.03)
            out_txt = "" if out_path else out_f.getvalue().decode("utf-8", errors="replace")
            err_txt = err_f.getvalue().decode("utf-8", errors="replace")
            return code, out_txt, err_txt


def checked_ssh(client, command, *, sudo=False, out_path=None, timeout=20):
    code, out, err = run_ssh(client, command, sudo=sudo, out_path=out_path, timeout=timeout)
    if code != 0:
        raise RuntimeError(f"Remote exit {code}: {err.strip() or out.strip()[:200]}")
    return out.strip()


PREFLIGHT_SCRIPT = r"""
printf 'model='; tr -d '\000' </proc/device-tree/model; printf '\n'
printf 'kernel='; uname -r
printf 'build='; cat /etc/salami-userdata-build
printf 'root='; findmnt -rn -o SOURCE,FSTYPE /
printf 'uptime='; cut -d ' ' -f 1 /proc/uptime
printf 'boot_id='; cat /proc/sys/kernel/random/boot_id
printf 'trial='; test ! -e /run/salami-userdata-trial/boot-id && echo no || echo yes
for f in /sys/bus/platform/devices/ae00000.display-subsystem/power/control \
         /sys/bus/platform/devices/ae00000.display-subsystem/power/runtime_status \
         /sys/class/drm/card*-DSI-*/dpms \
         /sys/class/drm/card*-DSI-*/enabled; do
  [ -r "$f" ] && printf '%s=%s\n' "$(basename "$(dirname "$f")")/$(basename "$f")" "$(cat "$f")"
done
printf 'gpu_render='; test -e /dev/dri/by-path/platform-3d00000.gpu-render && echo yes || echo no
seat=$(timeout 3 loginctl show-seat seat0 -p ActiveSession --value 2>/dev/null || :)
printf 'seat=%s\n' "$seat"
if [ -n "$seat" ]; then
  timeout 3 loginctl show-session "$seat" -p Class -p IdleHint -p State 2>/dev/null || :
else
  echo 'Class=none'
  echo 'IdleHint=yes'
  echo 'State=none'
fi
modems=$(timeout 4 mmcli -L -J 2>/dev/null || :)
modem=$(printf '%s' "$modems" | python3 -c 'import json,sys; v=sys.stdin.read(); ids=json.loads(v).get("modem-list",[]) if v else []; print(ids[0] if len(ids)==1 else "")' 2>/dev/null || :)
printf 'modem=%s\n' "$modem"
calls=none
if [ -n "$modem" ]; then
  calls=$(timeout 4 busctl get-property org.freedesktop.ModemManager1 "$modem" org.freedesktop.ModemManager1.Modem.Voice Calls 2>/dev/null || echo unknown)
fi
printf 'calls=%s\n' "$calls"
printf 'FAILED_BEGIN\n'
timeout 4 systemctl --failed --no-legend --no-pager || true
printf 'FAILED_END\n'
printf 'DSTATE_BEGIN\n'
d1=$(ps -eLo stat,tid --no-headers | awk '$1 ~ /^D/ {print $2}' | paste -sd, -)
if [ -n "$d1" ]; then
  sleep 0.4
  ps -eLo stat,pid,tid,comm,wchan:35 --no-headers | awk -v d="$d1" 'BEGIN{split(d,a,","); for(i in a) seen[a[i]]=1} ($1 ~ /^D/ && seen[$3]) && ++n <= 20' || true
fi
printf 'DSTATE_END\n'
"""


def parse_preflight(raw):
    info = {}
    in_failed = False
    in_dstate = False
    failed = []
    dstate = []
    for line in raw.splitlines():
        if line == "FAILED_BEGIN":
            in_failed = True
            continue
        if line == "FAILED_END":
            in_failed = False
            continue
        if line == "DSTATE_BEGIN":
            in_dstate = True
            continue
        if line == "DSTATE_END":
            in_dstate = False
            continue
        if in_failed:
            if line.strip():
                failed.append(line.strip())
        elif in_dstate:
            if line.strip():
                dstate.append(line.strip())
        elif "=" in line:
            k, v = line.split("=", 1)
            info[k.strip()] = v.strip()
    info["failed_units"] = failed
    info["dstate_threads"] = dstate
    return info


def check_preflight_safe(info):
    errors = []
    if info.get("model") != EXPECTED_MODEL:
        errors.append(f"unexpected model: {info.get('model')}")
    if info.get("build") != EXPECTED_BUILD:
        errors.append(f"unexpected build: {info.get('build')}")
    if info.get("root") != EXPECTED_ROOT:
        errors.append(f"unexpected root: {info.get('root')}")
    if info.get("trial") != "no":
        errors.append(f"unexpected trial state: {info.get('trial')}")
    cls = info.get("Class", "")
    idle = info.get("IdleHint", "")
    if cls not in ("greeter", "none", "") and idle != "yes":
        errors.append(f"seat not idle: Class={cls} IdleHint={idle}")
    calls = info.get("calls", "")
    if calls not in ("none", "ao 0", "as 0", "[]", ""):
        errors.append(f"voice call state unsafe: {calls}")
    if info.get("failed_units"):
        errors.append(f"failed units present: {info['failed_units']}")
    if info.get("dstate_threads"):
        errors.append(f"D-state threads present: {info['dstate_threads']}")
    return errors


SAMPLE_SCRIPT = r"""
printf 'uptime='; cat /proc/uptime
for base in /sys/bus/platform/devices/ae00000.display-subsystem/power /sys/class/drm/card*-DSI-* /sys/class/backlight/*; do
    [ -d "$base" ] || continue
    for value in control runtime_status enabled status dpms bl_power actual_brightness; do
        [ -e "$base/$value" ] || continue
        printf '%s/%s=' "$(basename "$base")" "$value"
        cat "$base/$value"
    done
done
printf 'gpu_render='; test -e /dev/dri/by-path/platform-3d00000.gpu-render && echo yes || echo no
timeout -k 1 2 systemctl show -p Id -p ActiveState -p SubState -p Result \
    graphical.target greetd.service salami-mdss-hold.service salami-prepare-gpu.service \
    salami-kernel-relay.service ModemManager.service rmtfs.service ssh.service || true
timeout -k 1 2 loginctl list-sessions --no-legend || true
printf 'blocked threads and stacks:\n'
ps -eLo stat,pid,tid,comm,wchan:42 --no-headers | awk '$1 ~ /^D/ && ++n <= 16' |
while read -r state pid tid comm site; do
    printf '%s %s %s %s %s\n' "$state" "$pid" "$tid" "$comm" "$site"
    head -n 18 "/proc/$pid/task/$tid/stack" 2>/dev/null || true
done
"""


def format_journal_slice(src_jsonl, dest_log, minimum=0.0, maximum=float("inf")):
    first = None
    count = 0
    with Path(src_jsonl).open("r", encoding="utf-8") as raw, Path(dest_log).open("w", encoding="utf-8") as out:
        for line in raw:
            record = json.loads(line)
            stamp = int(record["__MONOTONIC_TIMESTAMP"]) / 1_000_000
            first = stamp if first is None else min(first, stamp)
            if minimum <= stamp <= maximum:
                msg = record.get("MESSAGE", "")
                if isinstance(msg, list):
                    msg = bytes(msg).decode("utf-8", errors="replace")
                unit = (
                    record.get("_SYSTEMD_UNIT")
                    or record.get("_SYSTEMD_USER_UNIT")
                    or record.get("SYSLOG_IDENTIFIER")
                    or record.get("_COMM")
                    or ""
                )
                print(f"[{stamp:10.6f}] [{record.get('PRIORITY', '?')}] {unit}: {msg}", file=out)
                count += 1
    return count, first


def summarize_cycle(cycle_dir, label, metrics):
    startup_log = cycle_dir / "startup-first120s.log"
    shutdown_log = cycle_dir / "shutdown-tail.log"
    kernel_log = cycle_dir / "startup-kernel.log"
    relay_log = cycle_dir / "relay-collect.log"

    startup_txt = startup_log.read_text(encoding="utf-8", errors="replace") if startup_log.exists() else ""
    shutdown_txt = shutdown_log.read_text(encoding="utf-8", errors="replace") if shutdown_log.exists() else ""
    kernel_txt = kernel_log.read_text(encoding="utf-8", errors="replace") if kernel_log.exists() else ""
    relay_txt = relay_log.read_text(encoding="utf-8", errors="replace") if relay_log.exists() else ""

    patterns = {
        "smmu_context_faults": r"Unhandled context fault",
        "deferred_probe_timeout": r"deferred probe timeout",
        "mdss_probe_failed": r"msm-mdss.*failed with error",
        "dsi_atomic_commit_failed": r"Atomic commit failed",
        "adsp_spf_timeout": r"SPF did not acknowledge|CMD timeout for \[1001021\]",
        "tcs_wait_exceeded": r"TCS wait exceeded",
        "gsi_stall_or_error": r"GSI command (?:stalled|IRQ)",
        "soundwire_timeout": r"SoundWire|exit clock stop.*timeout|SDW.*timeout",
        "ext4_recovery": r"EXT4-fs \(sda14\): recovery complete",
        "pcie_dummy_regulator": r"qcom-pcie 1c00000\.pcie: supply vdda not found",
        "relay_dstate_events": r"^# D-STATE ",
    }
    counts = {}
    for key, pat in patterns.items():
        hay = relay_txt if key == "relay_dstate_events" else (kernel_txt or startup_txt)
        counts[key] = len(re.findall(pat, hay, re.M | re.I))
    counts["shutdown_modem_offline"] = len(re.findall(r"received modem offline event", shutdown_txt))
    counts["shutdown_stevia_failure"] = len(re.findall(r"mobi\.phosh\.OSK\.service: Failed", shutdown_txt))
    counts["shutdown_panel_rewake"] = len(re.findall(r"display-on command sent", shutdown_txt))

    summary = {
        "label": label,
        "timestamp": now_str(),
        "metrics": metrics,
        "counts": counts,
    }
    (cycle_dir / "summary.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return summary


def cmd_preflight(args):
    with connect() as client:
        raw = checked_ssh(client, PREFLIGHT_SCRIPT, sudo=True, timeout=20)
    info = parse_preflight(raw)
    errors = check_preflight_safe(info)
    result = {"ok": not errors, "errors": errors, "info": info}
    text = json.dumps(result, indent=2, ensure_ascii=False)
    if args.out:
        Path(args.out).write_text(text + "\n", encoding="utf-8")
    print(text)
    if errors and not args.no_fail:
        sys.exit(1)


def cmd_run(args):
    with connect() as client:
        code, out, err = run_ssh(client, args.command, sudo=args.sudo, out_path=args.out, timeout=args.timeout)
    if out:
        sys.stdout.write(out)
    if err:
        sys.stderr.write(err)
    sys.exit(code)


def cmd_upload(args):
    local = Path(args.local)
    data = local.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    tmp = f"/tmp/.salami-upload-{os.getpid()}-{int(time.time())}"
    with connect() as client:
        sftp = client.open_sftp()
        try:
            sftp.put(str(local), tmp)
        finally:
            sftp.close()
        install_cmd = (
            f"install -D -m {shlex.quote(args.mode)} {shlex.quote(tmp)} {shlex.quote(args.remote)} && "
            f"rm -f -- {shlex.quote(tmp)} && "
            f"sha256sum -- {shlex.quote(args.remote)}"
        )
        out = checked_ssh(client, install_cmd, sudo=args.sudo, timeout=30)
    remote_sha = out.split()[0]
    if remote_sha != digest:
        raise RuntimeError(f"SHA256 mismatch: local={digest} remote={remote_sha}")
    print(f"Uploaded {local} -> {args.remote} (mode={args.mode}, sha256={digest})")


def cmd_download(args):
    with connect() as client:
        if args.sudo:
            data = checked_ssh(client, f"base64 -w0 -- {shlex.quote(args.remote)}", sudo=True, timeout=60)
            import base64
            raw = base64.b64decode(data)
            Path(args.local).write_bytes(raw)
        else:
            sftp = client.open_sftp()
            try:
                sftp.get(args.remote, str(args.local))
            finally:
                sftp.close()
    digest = hashlib.sha256(Path(args.local).read_bytes()).hexdigest()
    print(f"Downloaded {args.remote} -> {args.local} (sha256={digest})")


def start_relay_collector(relay_script, key_path, peer, source, out_log, host_log, seconds=420):
    cmd = [
        sys.executable, str(relay_script),
        "collect", "--peer", peer, "--output", str(out_log), "--key", str(key_path), "--seconds", str(seconds),
    ]
    if source:
        cmd.extend(["--source", source])
    lf = Path(host_log).open("ab")
    proc = subprocess.Popen(cmd, stdout=lf, stderr=subprocess.STDOUT)
    return proc, lf


def cmd_reboot_cycle(args):
    cycle_dir = MONITOR_DIR / args.label
    cycle_dir.mkdir(parents=True, exist_ok=True)
    events_log = cycle_dir / "observer.log"

    def log_ev(msg):
        line = f"{now_str()} {msg}"
        print(line, flush=True)
        with events_log.open("a", encoding="utf-8") as f:
            print(line, file=f)

    relay_script = Path(args.relay_script) if args.relay_script else (
        DEFAULT_RELAY_SCRIPT if DEFAULT_RELAY_SCRIPT.exists() else FALLBACK_RELAY_SCRIPT
    )
    key_path = Path(args.relay_key) if args.relay_key else None

    with connect() as before:
        raw_pre = checked_ssh(before, PREFLIGHT_SCRIPT, sudo=True, timeout=20)
        info_pre = parse_preflight(raw_pre)
        (cycle_dir / "preflight.json").write_text(json.dumps(info_pre, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        errs = check_preflight_safe(info_pre)
        if errs:
            raise RuntimeError(f"Preflight failed: {errs}")

        old_boot = info_pre["boot_id"]
        old_uptime = float(info_pre["uptime"])
        start_ms = max(0, int(old_uptime * 1000) - 2000)

        checked_ssh(before, "test -d /var/log/journal && journalctl --sync", sudo=True, timeout=20)
        checked_ssh(before, SAMPLE_SCRIPT, sudo=True, out_path=cycle_dir / "state-before.log", timeout=15)

        relay_proc = None
        relay_lf = None
        relay_out = cycle_dir / "relay-collect.log"
        if key_path and key_path.exists():
            relay_peer = args.peer
            relay_src = SOURCE if "." in relay_peer else ""
            if ":" in relay_peer and "%" not in relay_peer:
                ifindex = resolve_usb_ifindex()
                if ifindex is not None:
                    relay_peer = f"{relay_peer}%{ifindex}"
            relay_proc, relay_lf = start_relay_collector(
                relay_script, key_path, relay_peer, relay_src,
                relay_out, cycle_dir / "relay-host.log", seconds=420,
            )
            log_ev(f"Started host kernel relay collector targeting {relay_peer}")

        outputs = []
        t_reboot_sent = None
        t_usb_down = None
        t_usb_up = None
        t_relay_new_boot = None
        t_ssh_ready = None
        ssh_uptime = None
        new_boot = None
        new_uptime = None
        fresh = None

        try:
            for name, command in [
                ("shutdown-live-journal", "journalctl -b -n 0 -f -o short-monotonic --no-pager"),
                ("shutdown-live-kernel", "dmesg -W -e --color=never"),
            ]:
                outputs.append((
                    open_channel(before, command, sudo=True),
                    (cycle_dir / f"{name}.log").open("wb"),
                    (cycle_dir / f"{name}.errors.log").open("wb"),
                ))
            time.sleep(0.4)
            t_reboot_sent = time.monotonic()
            (cycle_dir / "reboot-request.txt").write_text(
                f"{now_str()} old_boot={old_boot} old_boot_scan_start={start_ms / 1000:.3f}\n",
                encoding="utf-8",
            )
            log_ev(f"Triggering reboot from boot_id={old_boot} uptime={old_uptime:.2f}s")
            try:
                code, _, err = run_ssh(
                    before,
                    'printf "request_device_uptime=%s\n" "$(cut -d" " -f1 /proc/uptime)"; '
                    "exec systemctl --no-block --no-ask-password reboot",
                    sudo=True, out_path=cycle_dir / "reboot-command.log", timeout=6,
                )
                log_ev(f"Reboot command returned exit={code} err={err.strip()}")
            except Exception as exc:
                log_ev(f"Reboot command connection ended: {exc}")

            deadline = t_reboot_sent + 300
            next_ssh_probe = 0.0
            next_if_probe = 0.0
            last_ssh_err = None
            seen_down = False
            while time.monotonic() < deadline:
                for stream, out_f, err_f in outputs:
                    drain_stream(stream, out_f, err_f)
                    out_f.flush()
                    err_f.flush()

                now_m = time.monotonic()
                if now_m >= next_if_probe:
                    next_if_probe = now_m + 1.0
                    cur_if = resolve_usb_ifindex()
                    if cur_if is None and not seen_down:
                        seen_down = True
                        t_usb_down = now_m - t_reboot_sent
                        log_ev(f"Host USB NCM disconnected at +{t_usb_down:.2f}s")
                    elif cur_if is not None and seen_down and t_usb_up is None:
                        t_usb_up = now_m - t_reboot_sent
                        log_ev(f"Host USB NCM re-enumerated (ifIndex={cur_if}) at +{t_usb_up:.2f}s")

                if t_relay_new_boot is None and relay_out.exists():
                    rtxt = relay_out.read_text(encoding="utf-8", errors="replace")
                    for m in re.finditer(r"^# verified boot ([0-9a-f-]+)", rtxt, re.M):
                        if m.group(1) != old_boot:
                            t_relay_new_boot = now_m - t_reboot_sent
                            log_ev(f"Kernel relay authenticated new boot {m.group(1)} at +{t_relay_new_boot:.2f}s")
                            break

                if now_m >= next_ssh_probe:
                    next_ssh_probe = now_m + 1.5
                    cand = None
                    try:
                        cand = connect(timeout=2)
                        res = checked_ssh(
                            cand,
                            "cat /proc/sys/kernel/random/boot_id; cut -d' ' -f1 /proc/uptime",
                            timeout=4,
                        ).splitlines()
                        if len(res) >= 2 and res[0] != old_boot:
                            new_boot = res[0]
                            new_uptime = float(res[1])
                            ssh_uptime = new_uptime
                            t_ssh_ready = now_m - t_reboot_sent
                            fresh = cand
                            cand = None
                            log_ev(f"New boot {new_boot} SSH ready at +{t_ssh_ready:.2f}s (device uptime {new_uptime:.2f}s)")
                            break
                    except Exception as exc:
                        err_s = f"{type(exc).__name__}: {exc}"
                        if err_s != last_ssh_err:
                            log_ev(f"SSH waiting: {err_s}")
                            last_ssh_err = err_s
                    finally:
                        if cand is not None:
                            cand.close()

                time.sleep(0.15)
        finally:
            for stream, out_f, err_f in outputs:
                try:
                    drain_stream(stream, out_f, err_f)
                except Exception:
                    pass
                stream.close()
                out_f.close()
                err_f.close()

        if fresh is None:
            if relay_proc:
                time.sleep(5)
                relay_proc.terminate()
                relay_lf.close()
            raise TimeoutError("Phone did not recover SSH with new boot_id within 300s")

    try:
        with fresh:
            checked_ssh(fresh, PREFLIGHT_SCRIPT, sudo=True, out_path=cycle_dir / "identity-after.txt", timeout=15)
            noticed = time.monotonic()
            while new_uptime < args.min_uptime and (time.monotonic() - noticed) < (args.min_uptime + 45):
                try:
                    code, out_s, err_s = run_ssh(fresh, SAMPLE_SCRIPT, sudo=True, timeout=10)
                    with (cycle_dir / "boot-samples.log").open("a", encoding="utf-8") as sf:
                        print(f"=== {now_str()} exit={code} ===\n{out_s}{err_s}", file=sf)
                    m = re.search(r"^uptime=(\d+\.\d+)", out_s, re.M)
                    if m:
                        new_uptime = float(m.group(1))
                except Exception as exc:
                    log_ev(f"Sample error: {exc}")
                if new_uptime >= args.min_uptime:
                    break
                time.sleep(min(5.0, max(0.5, args.min_uptime - new_uptime)))

            if t_relay_new_boot is None and relay_out.exists():
                rtxt = relay_out.read_text(encoding="utf-8", errors="replace")
                for m in re.finditer(r"^# verified boot ([0-9a-f-]+)", rtxt, re.M):
                    if m.group(1) != old_boot:
                        t_relay_new_boot = time.monotonic() - t_reboot_sent
                        break

            pulls = [
                ("startup-journal.jsonl", f"journalctl -o json --no-pager _BOOT_ID={new_boot.replace('-', '')}", 40),
                ("startup-kernel.log", "dmesg --color=never", 25),
                ("shutdown-journal.jsonl", f"journalctl -o json --no-pager _BOOT_ID={old_boot.replace('-', '')}", 40),
                ("final-state.log",
                 "systemctl --failed --no-pager; echo '---TIME---'; systemd-analyze time; "
                 "echo '---BLAME---'; systemd-analyze blame --no-pager | head -n 30; "
                 "echo '---CHAIN-SSH---'; systemd-analyze critical-chain ssh.service --no-pager || true; "
                 "echo '---CHAIN-GUI---'; systemd-analyze critical-chain graphical.target --no-pager || true; "
                 "echo '---TIMESTAMPS---'; systemctl show -p ActiveEnterTimestampMonotonic graphical.target greetd.service ssh.service salami-kernel-relay.service rmtfs.service; "
                 "echo '---PSTORE---'; find /sys/fs/pstore /var/lib/systemd/pstore -maxdepth 2 -type f -printf '%p %s bytes\\n' 2>/dev/null || true; "
                 "echo '---DRI---'; ls -l /dev/dri/by-path; "
                 "echo '---MODINFO-IPA---'; modinfo -n ipa; cat /sys/module/ipa/taint 2>/dev/null || true; "
                 "echo '---NET---'; ip -brief address; "
                 "echo '---MMCLI---'; timeout 5 mmcli -L || true", 30),
            ]
            for fname, cmd, to in pulls:
                try:
                    checked_ssh(fresh, cmd, sudo=True, out_path=cycle_dir / fname, timeout=to)
                except Exception as exc:
                    log_ev(f"Pull {fname} failed: {exc}")
    finally:
        if relay_proc:
            time.sleep(1.5)
            relay_proc.terminate()
            try:
                relay_proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                relay_proc.kill()
            relay_lf.close()

    if (cycle_dir / "startup-journal.jsonl").exists() and (cycle_dir / "startup-journal.jsonl").stat().st_size:
        cnt, first_ts = format_journal_slice(cycle_dir / "startup-journal.jsonl", cycle_dir / "startup-first120s.log", 0.0, 120.0)
        log_ev(f"startup-first120s.log: {cnt} entries, first={first_ts}")
    if (cycle_dir / "shutdown-journal.jsonl").exists() and (cycle_dir / "shutdown-journal.jsonl").stat().st_size:
        cnt, first_ts = format_journal_slice(cycle_dir / "shutdown-journal.jsonl", cycle_dir / "shutdown-tail.log", start_ms / 1000.0, float("inf"))
        log_ev(f"shutdown-tail.log: {cnt} entries")

    metrics = {
        "old_boot": old_boot,
        "new_boot": new_boot,
        "usb_down_s": round(t_usb_down, 2) if t_usb_down is not None else None,
        "usb_up_s": round(t_usb_up, 2) if t_usb_up is not None else None,
        "relay_auth_s": round(t_relay_new_boot, 2) if t_relay_new_boot is not None else None,
        "ssh_ready_wall_s": round(t_ssh_ready, 2) if t_ssh_ready is not None else None,
        "ssh_ready_device_uptime_s": round(ssh_uptime, 2) if ssh_uptime is not None else None,
        "final_uptime_s": round(new_uptime, 2) if new_uptime is not None else None,
    }
    summary = summarize_cycle(cycle_dir, args.label, metrics)
    print(json.dumps(summary, indent=2, ensure_ascii=False))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest="cmd", required=True)

    sp_pre = sub.add_parser("preflight")
    sp_pre.add_argument("--out")
    sp_pre.add_argument("--no-fail", action="store_true")

    sp_run = sub.add_parser("run-cmd")
    sp_run.add_argument("--sudo", action="store_true")
    sp_run.add_argument("--out")
    sp_run.add_argument("--timeout", type=int, default=30)
    sp_run.add_argument("command")

    sp_up = sub.add_parser("upload")
    sp_up.add_argument("local")
    sp_up.add_argument("remote")
    sp_up.add_argument("--mode", default="0644")
    sp_up.add_argument("--sudo", action="store_true")

    sp_dl = sub.add_parser("download")
    sp_dl.add_argument("remote")
    sp_dl.add_argument("local")
    sp_dl.add_argument("--sudo", action="store_true")

    sp_reb = sub.add_parser("reboot-cycle")
    sp_reb.add_argument("--label", required=True)
    sp_reb.add_argument("--relay-key", default="")
    sp_reb.add_argument("--relay-script", default="")
    sp_reb.add_argument("--peer", default=HOST)
    sp_reb.add_argument("--min-uptime", type=float, default=120.0)

    args = p.parse_args()
    if args.cmd == "preflight":
        cmd_preflight(args)
    elif args.cmd == "run-cmd":
        cmd_run(args)
    elif args.cmd == "upload":
        cmd_upload(args)
    elif args.cmd == "download":
        cmd_download(args)
    elif args.cmd == "reboot-cycle":
        cmd_reboot_cycle(args)


if __name__ == "__main__":
    main()
