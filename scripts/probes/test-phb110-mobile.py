#!/usr/bin/env python3
"""Exercise upgrade preflight offline with the actual two boot images."""
from pathlib import Path
import runpy
import sys
from unittest.mock import patch


def test_preflight(artifacts, split, k2):
    mobile = artifacts / "mobile"
    upgrade = runpy.run_path(str(mobile / "upgrade.py"))
    ssc = runpy.run_path(str(mobile / "bin/run-salami-ssc-once.py"))
    _, profiles = upgrade["verify_bundle"](mobile)
    ssc["adsp_running"] = lambda: True
    for name, source, other in (("split1", split, "k2"), ("k2", k2, "split1")):
        def verify_board(notes, pair):
            assert f"{notes} {pair}" == (source / "combined/pair").read_text().strip()

        ssc["verify_board"] = verify_board
        notes = (source / "kernel.notes").read_bytes()
        with patch.object(Path, "read_bytes", return_value=notes):
            ssc["boot_device"] = lambda: artifacts / f"{name}.img"
            device, digest = upgrade["identify"](ssc, profiles)
            assert ssc["boot_digest"](device) == digest
            ssc["boot_device"] = lambda: artifacts / f"{other}.img"
            try:
                upgrade["identify"](ssc, profiles)
            except RuntimeError as exc:
                assert "Wrong boot_a kernel page" in str(exc)
            else:
                raise AssertionError("Preflight accepted the other boot partition")
    with patch.object(Path, "read_bytes", return_value=b"unknown kernel"):
        try:
            upgrade["identify"](ssc, profiles)
        except RuntimeError as exc:
            assert "Unsupported kernel" in str(exc)
        else:
            raise AssertionError("Preflight accepted an unknown kernel")
    print("PASS both boot images, wrong boot page and unknown kernel")


if __name__ == "__main__":
    test_preflight(*(Path(arg).resolve(strict=True) for arg in sys.argv[1:]))
