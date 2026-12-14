"""Validate an assembled RAM image and run the existing Salami round-trip monitor."""

import argparse
import hashlib
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import time


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]

UFS_STORAGE_CHECK = r"""
root=/run/salami-userdata-trial/lower
test "$(findmnt -rn -M / -o FSTYPE)" = overlay || exit 1
test "$(findmnt -rn -M "$root" -o SOURCE,FSTYPE)" = '/dev/sda14 ext4' || exit 1
options=$(findmnt -rn -M "$root" -o OPTIONS) || exit 1
printf 'lower_mount_options=%s\n' "$options"
printf '%s\n' "$options" | grep -Eq '(^|,)ro(,|$)' || exit 1
for disk in sda sdb sdc sdd sde sdf sda14; do
    readonly=$(cat "/sys/class/block/$disk/ro") || exit 1
    printf '%s ro=%s\n' "$disk" "$readonly"
    test "$readonly" = 1 || exit 1
done
"""

UFS_RUNTIME_CHECK = r"""
host=/sys/bus/platform/devices/1d84000.ufshc
set -- "$host"/host*/target*/*:0:0:49488
test "$#" -eq 1 && test -d "$1" || exit 1
for device in "$host" "$1"; do
    state=$(cat "$device/power/runtime_status") || exit 1
    printf '%s: %s\n' "$device/power/runtime_status" "$state"
    test "$state" = active || exit 1
    suspended_time=$(cat "$device/power/runtime_suspended_time") || exit 1
    printf '%s: %s\n' "$device/power/runtime_suspended_time" "$suspended_time"
    if test -r "$device/power/runtime_usage"; then
        usage=$(cat "$device/power/runtime_usage") || exit 1
        printf '%s: %s\n' "$device/power/runtime_usage" "$usage"
        test "$usage" -gt 0 || exit 1
    fi
done
"""


def checked_manifest(artifacts):
    manifest = {}
    for row in (artifacts / "SHA256SUMS").read_text(encoding="ascii").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  ([a-zA-Z0-9_.+-]+)", row)
        if match is None or match[2] in manifest or match[2] in {".", ".."}:
            raise SystemExit(f"Invalid SHA256SUMS row in {artifacts}")
        source = artifacts / match[2]
        with source.open("rb") as stream:
            actual = hashlib.file_digest(stream, "sha256").hexdigest()
        if source.is_symlink() or actual != match[1]:
            raise SystemExit(f"Checksum failed for {source}")
        manifest[match[2]] = actual
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifacts", type=Path)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--boot", action="store_true")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--netfilter", action="store_true")
    action.add_argument("--voice", action="store_true")
    action.add_argument("--ufs", action="store_true")
    parser.add_argument("--logout-idle", action="store_true",
                        help="Allow the bootloader helper to log out a locked, idle desktop normally")
    args = parser.parse_args()
    artifacts = args.artifacts.resolve(strict=True)
    manifest = checked_manifest(artifacts)
    build_id = (artifacts / "build-id.txt").read_text(encoding="ascii").strip()
    image = artifacts / "boot-rpmh-ram.img"
    if not re.fullmatch(r"rpmh-ram-[0-9]{8}T[0-9]{6}Z", build_id) or image.stat().st_size != 201326592:
        raise SystemExit("Unexpected RAM-trial build ID or Android boot image size")
    if (artifacts / "trial-reset.txt").read_text(encoding="ascii").strip() != "8min":
        raise SystemExit("Expected the paired eight-minute kernel fallback")
    image_sha = manifest[image.name]
    display_sha = manifest["msm.ko"]
    voice_manifest = ""
    if "voice-overlay.sha256" in manifest:
        voice_manifest = (artifacts / "voice-overlay.sha256").read_text(encoding="ascii").rstrip("\n")
        allowed_voice_files = {
            "usr/lib/salami/voice-audio", "usr/lib/salami/voice-monitor",
            "usr/lib/systemd/system/salami-voice-router.service",
            "usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin",
            "usr/lib/firmware/qcom/sm8550/salami/vcpm-cal-400c.bin",
            "usr/lib/firmware/qcom/sm8550/salami/vcpm-cal-400d.bin",
            "usr/bin/amixer", "usr/bin/aplay", "usr/bin/arecord", "usr/sbin/alsactl",
            "etc/systemd/system/81voltd.service.d/65-salami.conf",
        }
        if "voice-ims-overlay.sha256" in manifest:
            ims_row = (artifacts / "voice-ims-overlay.sha256").read_text(encoding="ascii").rstrip("\n")
            if not re.fullmatch(r"[0-9a-f]{64}  usr/sbin/ModemManager", ims_row) or \
                    voice_manifest.splitlines().count(ims_row) != 1:
                raise SystemExit("The voice overlay does not match its ModemManager manifest")
            allowed_voice_files.add("usr/sbin/ModemManager")
        if not voice_manifest or not all(
            re.fullmatch(r"[0-9a-f]{64}  .+", row) and row[66:] in allowed_voice_files
            for row in voice_manifest.splitlines()
        ):
            raise SystemExit("The voice overlay manifest has an unexpected entry")
    if args.voice and "  usr/lib/salami/voice-monitor" not in voice_manifest:
        raise SystemExit("The voice trial requires the checked automatic call router")
    return_seconds = int((artifacts / "trial-return-seconds.txt").read_text(encoding="ascii")) \
        if "trial-return-seconds.txt" in manifest else 180
    if return_seconds not in {180, 360}:
        raise SystemExit("Unexpected RAM-trial return timer duration")
    return_action = "reboot"
    if "trial-return-action.txt" in manifest:
        return_action = (artifacts / "trial-return-action.txt").read_text(encoding="ascii").strip()
    if return_action not in {"reboot", "poweroff"}:
        raise SystemExit("Unexpected RAM-trial return action")
    ufs_modes = {}
    for kind, module_param in (("scaling", "no_clk_scaling"), ("gating", "no_clk_gating"),
                               ("runtime-pm", "no_runtime_pm")):
        marker = f"trial-ufs-{kind}.txt"
        if marker not in manifest:
            continue
        if "kernel.config" not in manifest:
            raise SystemExit("No checked kernel configuration in the UFS trial artifacts")
        mode = (artifacts / marker).read_text(encoding="ascii").strip()
        config = (artifacts / "kernel.config").read_text(encoding="ascii").splitlines()
        cmdline = next((row[len('CONFIG_CMDLINE="'):-1].split() for row in config
                        if row.startswith('CONFIG_CMDLINE="') and row.endswith('"')), ())
        prefix = f"ufs_qcom.salami_{module_param}="
        values = [token for token in cmdline if token.startswith(prefix)]
        if mode not in {"0", "1"} or "CONFIG_CMDLINE_FORCE=y" not in config or values != [prefix + mode]:
            raise SystemExit(f"The UFS {kind} mode manifest does not match the kernel command line")
        ufs_modes[kind] = mode
    ufs_mode = ufs_modes.get("scaling")
    gating_mode = ufs_modes.get("gating")
    runtime_mode = ufs_modes.get("runtime-pm")
    if args.ufs and (ufs_mode is None or return_seconds < 225):
        raise SystemExit("The UFS probe requires a declared UFS mode and at least 225 seconds")
    if args.netfilter:
        if "kernel.config" not in manifest:
            raise SystemExit("No checked kernel configuration in the trial artifacts")
        config = (artifacts / "kernel.config").read_text(encoding="ascii").splitlines()
        if not {"CONFIG_NF_TABLES=m", "CONFIG_NF_NAT=m"} <= set(config):
            raise SystemExit("The trial kernel does not include the expected netfilter modules")
        bundle = HERE / "netfilter-tools" / "salami-netfilter-live.tar.gz"
        bundle_manifest = (bundle.parent / (bundle.name + ".sha256")).read_text(encoding="ascii")
        with bundle.open("rb") as stream:
            bundle_sha = hashlib.file_digest(stream, "sha256").hexdigest()
        if bundle_manifest.strip() != f"{bundle_sha}  {bundle.name}":
            raise SystemExit("The field netfilter probe does not match its SHA-256 manifest")
    print(f"{build_id} {image_sha} {image}", flush=True)
    if not args.boot:
        return
    if return_action == "poweroff":
        print("The trial will shut down. The field operator must then power on the phone.", flush=True)

    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True)
    run_ram_trial = load_monitor()
    if not os.environ.get("SALAMI_SSH_PASS"):
        raise SystemExit("SALAMI_SSH_PASS is required for a field run")
    run_ram_trial.FASTBOOT = REPO / "build/host/android/platform-tools/fastboot.exe"
    run_ram_trial.ENTER_FB = REPO / "build/black-screen-20261210/enter-fastboot-hardened.sh"
    run_ram_trial.RETURN_AT_SECONDS = return_seconds
    run_ram_trial.TRIAL_CHECK_CMD += f"""
test "$(cat /run/salami-userdata-trial/boot-id)" = {shlex.quote(build_id)} || exit 1
printf '%s  %s\\n' {display_sha} "$(modinfo -n msm)" | sha256sum --strict -c - || exit 1
cat /proc/asound/pcm
journalctl -k -b -g 'started at EL[12]|HYP mode' --no-pager -o cat
grep -Fx {shlex.quote(f'ExecStart=/usr/bin/systemctl --no-block {return_action}')} \
    /etc/systemd/system/salami-rpmh-trial-return.service || exit 1
"""
    if voice_manifest:
        run_ram_trial.TRIAL_CHECK_CMD += f"""
cd / || exit 1
printf '%s\n' {shlex.quote(voice_manifest)} | sha256sum --strict -c - || exit 1
grep -F 'MultiMedia5' /proc/asound/pcm || exit 1
grep -F 'MultiMedia6' /proc/asound/pcm || exit 1
for tool in amixer aplay arecord alsactl; do
    "$tool" --version || exit 1
done
echo SALAMI_FIELD_VOICE_OVERLAY_OK
"""
    if ufs_mode is not None:
        capability_comparison = "-eq" if ufs_mode == "1" else "-gt"
        parameter = "Y" if ufs_mode == "1" else "N"
        devfreq = "! -e" if ufs_mode == "1" else "-f"
        run_ram_trial.TRIAL_CHECK_CMD += f"""
grep -Fqw 'ufs_qcom.salami_no_clk_scaling={ufs_mode}' /proc/cmdline || exit 1
test "$(cat /sys/module/ufs_qcom/parameters/salami_no_clk_scaling)" = {parameter} || exit 1
host=/sys/bus/platform/devices/1d84000.ufshc
value=$(cat "$host/capabilities/clock_scaling") || exit 1
printf 'UFS clock_scaling capability=%s\n' "$value"
test "$value" {capability_comparison} 0 || exit 1
test {devfreq} "$host/clkscale_enable" || exit 1
echo 'SALAMI_UFS_MODE_OK {ufs_mode}'
"""
    if gating_mode is not None:
        parameter = "Y" if gating_mode == "1" else "N"
        sysfs = "! -e" if gating_mode == "1" else "-f"
        run_ram_trial.TRIAL_CHECK_CMD += f"""
grep -Fqw 'ufs_qcom.salami_no_clk_gating={gating_mode}' /proc/cmdline || exit 1
test "$(cat /sys/module/ufs_qcom/parameters/salami_no_clk_gating)" = {parameter} || exit 1
test {sysfs} /sys/bus/platform/devices/1d84000.ufshc/clkgate_enable || exit 1
echo 'SALAMI_UFS_GATING_OK {gating_mode}'
"""
    if runtime_mode is not None:
        parameter = "Y" if runtime_mode == "1" else "N"
        run_ram_trial.TRIAL_CHECK_CMD += f"""
grep -Fqw 'ufs_qcom.salami_no_runtime_pm={runtime_mode}' /proc/cmdline || exit 1
test "$(cat /sys/module/ufs_qcom/parameters/salami_no_runtime_pm)" = {parameter} || exit 1
"""
        if runtime_mode == "1":
            run_ram_trial.TRIAL_CHECK_CMD += UFS_RUNTIME_CHECK + r"""
dmesg | grep -F 'Salami trial: UFS host runtime PM pinned' || exit 1
dmesg | grep -F 'Salami trial: UFS device WLUN runtime PM pinned' || exit 1
"""
        run_ram_trial.TRIAL_CHECK_CMD += f"echo 'SALAMI_UFS_RUNTIME_OK {runtime_mode}'\n"
    if args.ufs:
        run_ram_trial.TRIAL_CHECK_CMD += UFS_STORAGE_CHECK
    run_ram_trial.RETURN_CHECK_CMD += """
test "$(uname -r)" = 7.3.5-salami-phosh-adsp-rpmh-trial || exit 1
test "$(findmnt -rn -o SOURCE,FSTYPE /)" = '/dev/sda14 ext4' || exit 1
test "$(cat /etc/salami-userdata-build)" = phb110-ubuntu-userdata-20261205T050700Z || exit 1
echo SALAMI_FIELD_STOCK_ROOT_OK
"""
    sys.argv = [sys.argv[0], "--img", str(image), "--expected-sha256", image_sha, "--out-dir", str(evidence)]

    def probe_netfilter(client, *, return_at):
        run_netfilter(run_ram_trial.monitor, client, bundle, bundle_sha, build_id, return_at,
                      evidence / "netfilter-live.log")

    def probe_voice(client, *, return_at):
        run_voice(run_ram_trial.monitor, client, build_id, return_at, evidence)

    def probe_ufs(client, *, return_at):
        run_ufs(run_ram_trial.monitor, client, return_at - return_seconds, evidence / "ufs-live.log",
                require_active_runtime=runtime_mode == "1")

    def probe_return(previous_boot):
        subprocess.run([
            sys.executable, "-u", str(HERE / "verify-stock-recovery.py"),
            str(evidence / "built-in-recovery.log"), "--previous-boot", previous_boot, "--wait", "240",
            "--require-graphical",
        ], check=True, timeout=270)

    trial_action = None
    if args.voice:
        trial_action = probe_voice
    elif args.netfilter:
        trial_action = probe_netfilter
    elif args.ufs:
        trial_action = probe_ufs
    run_ram_trial.main(
        trial_action=trial_action, return_action=return_action, logout_idle=args.logout_idle,
        return_probe=probe_return if args.ufs else None,
    )
    trial = (evidence / "trial-state.log").read_text(encoding="utf-8")
    returned = (evidence / "return-state.log").read_text(encoding="utf-8")
    if not trial.startswith("exit=0\n") or not returned.startswith("exit=0\n") or \
            "trial_present=NO" not in returned or "SALAMI_FIELD_STOCK_ROOT_OK" not in returned:
        raise SystemExit(f"Trial identity, display module, or return check failed in {evidence}")
    if args.netfilter:
        netfilter = evidence / "netfilter-live.log"
        result = netfilter.read_text(encoding="utf-8").splitlines() if netfilter.is_file() else []
        required = {"exit=0", "SALAMI_NETFILTER_RULES_OK", "SALAMI_DOCKER_BRIDGE_EGRESS_OK",
                    "SALAMI_DOCKER_BRIDGE_INGRESS_OK"}
        if not required <= set(result):
            raise SystemExit(f"Netfilter action did not pass in {evidence}")
    if args.voice:
        routed = evidence / "voice-router.log"
        output = routed.read_text(encoding="utf-8") if routed.is_file() else ""
        required = ("routing active call", "Voice playback PCM started", "Voice capture PCM started",
                    "Voice streams closed and mixer values restored")
        if not output.startswith("exit=0\n") or not all(item in output for item in required):
            raise SystemExit(f"The voice route did not complete a verified call. See {evidence}")
    if args.ufs:
        samples = evidence / "ufs-live.log"
        required = {f"SALAMI_UFS_MODE_OK {ufs_mode}"}
        if gating_mode is not None:
            required.add(f"SALAMI_UFS_GATING_OK {gating_mode}")
        if runtime_mode is not None:
            required.add(f"SALAMI_UFS_RUNTIME_OK {runtime_mode}")
        if (not required <= set(trial.splitlines())
                or not samples.is_file()
                or "SALAMI_UFS_SAMPLES_OK" not in samples.read_text(encoding="utf-8").splitlines()):
            raise SystemExit(f"The UFS probe did not complete all reads. See {evidence}")


def run_voice(monitor, client, build_id, return_at, evidence):
    setup = f"""
set -eu
test "$(cat /run/salami-userdata-trial/boot-id)" = {shlex.quote(build_id)}
test "$(findmnt -n -o FSTYPE /)" = overlay
systemctl is-active --quiet ModemManager.service
systemctl start salami-voice-router.service
systemctl is-active --quiet salami-voice-router.service
"""
    monitor.checked_ssh(client, setup, sudo=True, timeout=10)
    try:
        ims_deadline = min(time.monotonic() + 55, return_at - 100)
        for _ in range(12):
            if time.monotonic() >= ims_deadline:
                raise RuntimeError("IMS voice readiness was not reached within the trial window")
            result, output, errors = monitor.run_ssh(
                client, "/usr/lib/salami/check-ims --settings", sudo=True, timeout=10
            )
            (evidence / "voice-ims.log").write_text(f"exit={result}\n{output}\n{errors}", encoding="utf-8")
            if result == 0 and {"registration: registered", "voice service: available"} <= set(output.splitlines()):
                break
            time.sleep(4)
        else:
            raise RuntimeError("IMS voice readiness was not reached within the trial window")
        budget = min(150, int(return_at - time.monotonic() - 25))
        (evidence / "voice-ready.log").write_text(f"available_seconds={budget}\n", encoding="utf-8")
        print(f"SALAMI_VOICE_READY {budget}s", flush=True)
        time.sleep(budget)
    finally:
        code, out, err = monitor.run_ssh(
            client,
            "systemctl stop salami-voice-router.service && "
            "journalctl -u salami-voice-router.service -b --no-pager -o short-monotonic",
            sudo=True, timeout=22,
        )
        (evidence / "voice-router.log").write_text(f"exit={code}\n{out}\n{err}", encoding="utf-8")


def run_netfilter(monitor, client, bundle, bundle_sha, build_id, return_at, evidence):
    remote = monitor.checked_ssh(client, "mktemp -d /dev/shm/salami-netfilter.XXXXXXXX", timeout=5)
    if not re.fullmatch(r"/dev/shm/salami-netfilter\.[a-zA-Z0-9]{8}", remote):
        raise RuntimeError("The phone returned an invalid RAM staging directory")
    archive = remote + "/probes.tar.gz"
    try:
        with client.open_sftp() as sftp:
            sftp.get_channel().settimeout(10)
            sftp.put(str(bundle), archive)
        budget = min(90, int(return_at - time.monotonic() - 18))
        if budget < 40:
            raise RuntimeError("The RAM trial has less than 40 seconds for the netfilter test")
        command = f"""
set -eu
test "$(cat /run/salami-userdata-trial/boot-id)" = {shlex.quote(build_id)}
test "$(findmnt -n -o FSTYPE /)" = overlay
archive={shlex.quote(archive)}
printf '%s  %s\n' {bundle_sha} "$archive" | sha256sum --strict -c -
work=$(mktemp -d /run/salami-netfilter.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
tar -xzf "$archive" -C "$work"
cd "$work"
sha256sum --strict -c SHA256SUMS
timeout --kill-after=5s {budget}s sh -eu -c '
    sh ./verify-netfilter.sh "$PWD/nft"
    sh ./verify-docker-bridge.sh "$PWD/busybox"
'
"""
        code, out, err = monitor.run_ssh(client, command, sudo=True, timeout=budget + 10)
        evidence.write_text(f"exit={code}\n{out}\n=== STDERR ===\n{err}", encoding="utf-8")
        if code != 0:
            raise RuntimeError(f"Netfilter verification exited with {code}")
    finally:
        monitor.run_ssh(client, f"rm -f -- {shlex.quote(archive)}; rmdir -- {shlex.quote(remote)}",
                        timeout=4)


def run_ufs(monitor, client, started_at, evidence, *, require_active_runtime=False):
    command = "set -eu\n" + UFS_STORAGE_CHECK + r"""
printf 'uptime=%s\n' "$(cut -d ' ' -f 1 /proc/uptime)"
printf 'graphical=%s\n' "$(systemctl is-active graphical.target || true)"
host=/sys/bus/platform/devices/1d84000.ufshc
for file in "$host/power/runtime_status" /sys/class/scsi_device/*:0:0:49488/device/power/runtime_status; do
    if test -r "$file"; then printf '%s: %s\n' "$file" "$(cat "$file")"; fi
done
grep -Ei 'rpmh|ufs' /proc/interrupts || true
read -r reads _ sectors rest < /sys/class/block/sda14/stat
printf 'before reads=%s sectors=%s\n' "$reads" "$sectors"
timeout --kill-after=2s 8s python3 - <<'PY'
import mmap
import os

size = 65536
fd = os.open('/run/salami-userdata-trial/lower/usr/sbin/ModemManager', os.O_RDONLY | os.O_DIRECT)
try:
    with mmap.mmap(-1, size) as buffer:
        if os.preadv(fd, [buffer], 0) != size:
            raise SystemExit('Short direct read from the read-only lower root')
finally:
    os.close(fd)
PY
read -r reads_after _ sectors_after rest < /sys/class/block/sda14/stat
printf 'after reads=%s sectors=%s\n' "$reads_after" "$sectors_after"
test "$((sectors_after - sectors))" -ge 128
"""
    if require_active_runtime:
        command += UFS_RUNTIME_CHECK
    with evidence.open("x", encoding="utf-8", buffering=1) as log:
        all_reads_passed = True
        suspended_baseline = None
        for offset in (65, 100, 180):
            while (delay := started_at + offset - time.monotonic()) > 0:
                time.sleep(min(15, delay))
            if time.monotonic() > started_at + offset + 20:
                log.write(f"scheduled={offset}s missed\n")
                all_reads_passed = False
                continue
            log.write(f"scheduled={offset}s\n")
            code, out, err = monitor.run_ssh(client, command, sudo=True, timeout=14)
            log.write(f"exit={code}\n{out}\n{err}\n")
            all_reads_passed &= code == 0
            if require_active_runtime and code == 0:
                suspended_time = re.findall(r"^/sys/[^\n]+/runtime_suspended_time: ([0-9]+)$",
                                            out, re.M)
                if suspended_baseline is None:
                    suspended_baseline = suspended_time
                if len(suspended_time) != 2 or suspended_time != suspended_baseline:
                    log.write("The UFS runtime suspended time changed or could not be read\n")
                    all_reads_passed = False
            if offset == 180 and "graphical=active" not in out.splitlines():
                log.write("graphical.target was not active at the final sample\n")
                all_reads_passed = False
        if not all_reads_passed:
            raise RuntimeError(f"The UFS reads or final graphical target check did not pass; see {evidence}")
        log.write("SALAMI_UFS_SAMPLES_OK\n")


def load_monitor():
    import importlib.util

    file = REPO / "build/antigravity-monitor-20261210/run-ram-trial.py"
    spec = importlib.util.spec_from_file_location("salami_ram_trial", file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


if __name__ == "__main__":
    main()
