#!/usr/bin/env python3
"""Unit tests for scripts/salami-kernel-relay.py."""

import importlib.util
import os
from pathlib import Path
import socket
import threading
import tempfile

REPO = Path(__file__).resolve().parents[2]
RELAY_PATH = REPO / "scripts" / "salami-kernel-relay.py"
spec = importlib.util.spec_from_file_location("salami_kernel_relay", RELAY_PATH)
relay = importlib.util.module_from_spec(spec)
spec.loader.exec_module(relay)


def test_selected_record():
    # Warning/err priority (<=3) always selected
    assert relay.selected_record(b"3,100,1234,-;some random error\n") == b"3,100,1234,-;some random error\n"
    # Info priority (6) selected only when matching expanded milestone regex
    for line in [
        b"6,1,0,-;Linux version 7.3.5\n",
        b"6,2,100,-;ramoops: using 0x200000@0xe2000000\n",
        b"6,3,200,-;qcom-pcie 1c00000.pcie: PCIe Gen.2 x2 link up\n",
        b"6,4,300,-;msm-mdss ae00000.display-subsystem: deferred probe timeout\n",
        b"6,5,400,-;ipa 3f40000.ipa: received modem offline event\n",
        b"30,6,500,-;systemd-shutdown[1]: Syncing filesystems\n",
        b"6,7,2500000,-;ufs_device_wlun 0:0:0:49488: Salami trial: UFS device WLUN runtime PM pinned\n",
        b"6,8,128086,-;bcm_voter 17a00000.rsc:bcm-voter: Salami MM boot floor active for up to 120 seconds\n",
        b"6,9,121826588,-;bcm_voter 17a00000.rsc:bcm-voter: Salami MM boot floor released, zero mask=0x2\n",
    ]:
        assert relay.selected_record(line) == line, f"missed {line}"
    assert relay.selected_record(b"6,7,600,-;unrelated info line\n") is None


def test_dstate_format():
    assert relay.format_dstate_report(set()) == b""
    # Self PID exists; stack should be readable or gracefully skipped
    pid = str(os.getpid())
    rep = relay.format_dstate_report({(pid, pid)})
    assert isinstance(rep, bytes)
    if rep:
        assert f"pid={pid} tid={pid}".encode() in rep


def test_auth_handshake():
    key = os.urandom(32)
    boot_id = "00000000-0000-4000-8000-000000000001"
    a, b = socket.socketpair()
    try:
        res = {}
        def srv():
            res["srv"] = relay.server_authenticate(a, key, boot_id)
        t = threading.Thread(target=srv)
        t.start()
        got_boot = relay.client_authenticate(b, key)
        t.join(timeout=3)
        assert res["srv"] is True
        assert got_boot == boot_id
    finally:
        a.close()
        b.close()

    # Wrong key rejected
    a, b = socket.socketpair()
    try:
        res = {}
        def srv_bad():
            res["srv"] = relay.server_authenticate(a, key, boot_id)
            a.close()
        t = threading.Thread(target=srv_bad)
        t.start()
        try:
            relay.client_authenticate(b, b"\x00" * 32)
            raise AssertionError("expected failure on wrong key")
        except (EOFError, ValueError):
            pass
        t.join(timeout=3)
        assert res["srv"] is False
    finally:
        a.close()
        b.close()


def test_serve_build_identity():
    import types
    orig_identity = relay.IDENTITY
    orig_lock = relay.lock_process_memory
    orig_boot = relay.BOOT_ID
    try:
        relay.lock_process_memory = lambda: None
        with tempfile.TemporaryDirectory() as td:
            td_path = Path(td)
            id_file = td_path / "build"
            boot_file = td_path / "boot_id"
            boot_file.write_text("00000000-0000-4000-8000-000000000002\n", encoding="ascii")
            relay.IDENTITY = id_file
            relay.BOOT_ID = boot_file

            # Empty identity fails with --build auto
            id_file.write_text("\n", encoding="utf-8")
            args_auto = types.SimpleNamespace(build="auto", interface="lo", listen="::", port=17742, seconds=1)
            try:
                relay.serve(args_auto, b"\x11" * 32)
                raise AssertionError("expected ValueError on empty identity")
            except ValueError as exc:
                assert "Missing installed Ubuntu build identity" in str(exc)

            # Non-empty identity fails with exact mismatch
            id_file.write_text("phb110-test-build-2\n", encoding="utf-8")
            args_exact = types.SimpleNamespace(build="phb110-test-build-1", interface="lo", listen="::", port=17742, seconds=1)
            try:
                relay.serve(args_exact, b"\x11" * 32)
                raise AssertionError("expected ValueError on mismatched build")
            except ValueError as exc:
                assert "Unexpected installed Ubuntu build" in str(exc)

            # --build auto passes identity validation and proceeds past lock_process_memory to socket setup
            args_auto.interface = "nonexistent-iface-0"
            args_auto.seconds = 0
            import errno as py_errno
            orig_if = relay.socket.if_nametoindex
            def stop_after_identity(_name):
                raise PermissionError(py_errno.EPERM, "past identity check")
            relay.socket.if_nametoindex = stop_after_identity
            try:
                relay.serve(args_auto, b"\x11" * 32)
                raise AssertionError("expected PermissionError after identity check")
            except PermissionError as exc:
                assert "past identity check" in str(exc)
            finally:
                relay.socket.if_nametoindex = orig_if
    finally:
        relay.IDENTITY = orig_identity
        relay.lock_process_memory = orig_lock
        relay.BOOT_ID = orig_boot


if __name__ == "__main__":
    test_selected_record()
    test_dstate_format()
    test_auth_handshake()
    test_serve_build_identity()
    print("All salami-kernel-relay unit tests PASSED")
