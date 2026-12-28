#!/usr/bin/env python3
"""Boot the packaged kernel under QEMU, or receive one report from USB (no reboot)."""
import argparse
import hashlib
import http.client
from pathlib import Path
import re
import socket
import struct
import subprocess
import tempfile
import time


def receive(host, port, board, notes, timeout, proc=None):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc and proc.poll() is not None:
            raise RuntimeError("QEMU exited before report")
        conn = http.client.HTTPConnection(host, port, timeout=2)
        try:
            conn.request("GET", "/gh.txt")
            response = conn.getresponse()
            if response.status == 200:
                body = response.read(180)
                match = re.fullmatch(rb"GH-RAM-1 board=(salami|qemu) flags=(unknown|[0-7]) notes=([a-f0-9]{64})\n", body)
                if not match or match[1].decode() != board or match[3].decode() != notes:
                    raise ValueError("Unexpected report source, format or kernel")
                return body.decode()
        except (OSError, http.client.HTTPException):
            pass
        finally:
            conn.close()
        time.sleep(0.5)
    raise TimeoutError("No matching report. Gunyah status unknown.")


def fetch_optional(host, port, path, max_bytes=65536):
    conn = http.client.HTTPConnection(host, port, timeout=5)
    try:
        conn.request("GET", path)
        response = conn.getresponse()
        if response.status == 200:
            data = response.read(max_bytes)
            return data if data else None
        return None
    except (OSError, http.client.HTTPException):
        return None
    finally:
        conn.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=Path)
    parser.add_argument("--usb", action="store_true", help="listen for real device instead of QEMU")
    args = parser.parse_args()
    d = args.folder
    notes = (d / "kernel.notes").read_bytes()
    expected = hashlib.sha256(notes).hexdigest()
    if args.usb:
        report = receive("192.168.77.2", 8080, "salami", expected, 240)
        print(report, end="")
        (d / "usb-report.txt").write_text(report)
        hyp_dtb = fetch_optional("192.168.77.2", 8080, "/hyp.dtb")
        if hyp_dtb:
            (d / "hyp.dtb").write_bytes(hyp_dtb)
            print(f"saved hyp.dtb ({len(hyp_dtb)} bytes)")
        irq_parent = fetch_optional("192.168.77.2", 8080, "/irq-parent.txt")
        if irq_parent:
            (d / "irq-parent.txt").write_bytes(irq_parent)
            print(f"saved irq-parent.txt ({len(irq_parent)} bytes)")
        return

    boot = (d / "boot-gh-temp.img").read_bytes()
    size, offset, vbsize = struct.unpack_from(">QQQ", boot, len(boot)-52)
    n = struct.unpack_from("<I", boot, 8)[0]
    assert boot[:8] == b"ANDROID!" and boot[-64:-60] == b"AVBf"
    assert size == offset == (4096+n+4095)//4096*4096 and vbsize == 832
    assert boot[offset:offset+4] == b"AVB0" and struct.unpack_from(">Q", boot, offset+272)[0] == size
    assert hashlib.sha256(boot[offset+392:offset+408]+boot[:size]).digest() == boot[offset+408:offset+440]
    dt = (d / "salami.dtb").read_bytes()
    payload = boot[4096:4096+n]
    assert payload.endswith(dt) and payload.count(dt) == 2 and notes in payload
    assert expected.encode() in dt
    with tempfile.TemporaryDirectory() as tmp, (d / "qemu-ram.log").open("wb") as log:
        kernel = Path(tmp) / "Image"
        kernel.write_bytes(payload[:-len(dt)])
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        cmd = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-cpu", "max",
               "-m", "1024M", "-smp", "2", "-nodefaults", "-no-reboot", "-display", "none",
               "-serial", "stdio", "-monitor", "none", "-kernel", str(kernel),
               "-append", "console=ttyAMA0 rdinit=/init panic=-1",
               "-netdev", f"user,id=n0,restrict=on,hostfwd=tcp:127.0.0.1:{port}-10.0.2.15:8080",
               "-device", "virtio-net-device,netdev=n0"]
        with subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT) as proc:
            try:
                report = receive("127.0.0.1", port, "qemu", expected, 65, proc)
                assert "flags=unknown " in report
                print(report, end="")
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O")
    main()

