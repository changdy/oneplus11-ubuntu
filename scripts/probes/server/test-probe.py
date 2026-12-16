#!/usr/bin/env python3
"""Run the diskless server Image, read the report and require an automatic reset."""
import argparse
import http.client
import json
import os
from pathlib import Path
import re
import socket
import struct
import subprocess
import sys
import time


def need(ok, what):
    if not ok:
        sys.exit(what)


def fetch(port, file):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
    try:
        conn.request("GET", "/" + file)
        response = conn.getresponse()
        if response.status != 200:
            raise OSError("no report yet")
        return response.read(2048).decode("ascii")
    finally:
        conn.close()


def report(text):
    need(text.startswith("READY qemu\nNO_UFS\n") and "FAIL" not in text and "ERROR" not in text,
         "bad report")
    need(re.findall(r"^PASS (\d+)$", text, re.M) == list("123678"), "incomplete test set")
    need(re.search(r"END errors=0 uptime=[0-9.]+\s*$", text), "probe did not finish")
    for expected in ("CPU quota=25000/100000", "SMB 3.1.1 65536", "WG handshake and bidirectional ping OK",
                     "ZRAM swap lz4 priority=100", "ZRAM compressed_bytes=", "IO 4194304 bytes at 1048576 Bps",
                     "compare=OK", "IPv4 IPv6 table 101 before during after OK"):
        need(expected in text, "missing measurement " + expected)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("probe", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    root, out = args.probe.resolve(strict=True), args.out.resolve()
    os.umask(0o077)
    out.mkdir(mode=0o700)
    subprocess.run(["sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS"], cwd=root, check=True)
    marker = (root / "build-id.txt").read_text()
    need(re.fullmatch(r"server-probe-\d{8}T\d{6}Z\n", marker), "expected diskless probe")
    need("ufs" not in (root / "modules.txt").read_text().lower(), "unexpected storage module")
    image = root / "Image-rpmh-ram"
    with (root / "boot-rpmh-ram.img").open("rb") as boot:
        header = boot.read(4096)
        size, ramdisk = struct.unpack_from("<II", header, 8)
        need(header[:8] == b"ANDROID!" and struct.unpack_from("<I", header, 40)[0] == 4 and
             ramdisk == 0 and boot.read(size) == image.read_bytes() + (root / "salami.dtb").read_bytes(),
             "Android boot image mismatch")
    with socket.socket() as temp:
        temp.bind(("127.0.0.1", 0))
        port = temp.getsockname()[1]
    serial = out / "serial.log"
    qmp = out / "qmp.jsonl"
    cmd = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-cpu", "cortex-a72",
           "-smp", "4", "-m", "2048", "-nodefaults", "-display", "none", "-monitor", "none",
           "-no-reboot", "-qmp", "stdio", "-serial", "file:" + str(serial), "-kernel", str(image),
           "-netdev", f"user,id=net,restrict=on,hostfwd=tcp:127.0.0.1:{port}-10.0.2.15:8080",
           "-device", "virtio-net-device,netdev=net"]
    (out / "command.json").write_text(json.dumps(cmd, indent=2) + "\n")
    with qmp.open("wb") as events, (out / "error.log").open("wb") as errors:
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=events, stderr=errors) as guest:
            try:
                guest.stdin.write(b'{"execute":"qmp_capabilities"}\n')
                guest.stdin.flush()
                deadline = time.monotonic() + 170
                while guest.poll() is None and time.monotonic() < deadline:
                    time.sleep(1)
                    try:
                        need(fetch(port, "build-id.txt") == marker, "wrong build")
                        data = fetch(port, "result.txt")
                    except (OSError, http.client.HTTPException):
                        continue
                    if "END errors=" in data:
                        (out / "result.txt").write_text(data)
                        report(data)
                        print(data, flush=True)
                        break
                else:
                    sys.exit("no final HTTP report")
                need(guest.wait(timeout=260) == 0, "QEMU failed")
            finally:
                if guest.poll() is None:
                    guest.kill()
                    guest.wait()
    log = serial.read_text(errors="replace")
    need("salami-trial-reset: armed for 480" in log and "SERVER_PROBE_RETURN" in log and
         not re.search(r"Kernel panic|Oops:|module failed|deadline reached", log), "guest failure")
    event = re.search(r"\[\s*([0-9.]+)\] reboot: Restarting system", log)
    need(event and 179 < float(event[1]) < 200, "unexpected reset time")
    states = [json.loads(row) for row in qmp.read_text().splitlines()]
    stops = [row["data"] for row in states if row.get("event") == "SHUTDOWN"]
    need(stops == [{"guest": True, "reason": "guest-reset"}], "QMP did not observe a reset")
    print("PASS probe automatic guest-reset at " + event[1] + "s")


if __name__ == "__main__":
    main()
