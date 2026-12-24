#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Extract the verified liblp reader from import-gpu-firmware without firmware install code."""
import ast
import hashlib
from pathlib import Path
import sys

EXPECTED_SHA256 = "204a8736a20a547313b4df542975b1c617d5cd036c431f2031ed26141c49672c"
CUT_MARKER = "\ndef copy_missing_from_mount("


def extract(source: Path, dest: Path) -> None:
    raw = source.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if digest != EXPECTED_SHA256:
        raise ValueError(f"Unexpected import-gpu-firmware SHA-256: {digest}")
    text = raw.decode("utf-8").replace("\r\n", "\n")
    idx = text.find(CUT_MARKER)
    if idx < 0:
        raise ValueError("Missing copy_missing_from_mount boundary in import-gpu-firmware")
    head = text[:idx + 1]
    replacements = (
        ("read_vendor_table(source)", "read_stock_table(source, label)"),
        ('== b"vendor_a"', '== label.encode("ascii")'),
        ("vendor_a", "stock"),
    )
    for old, new in replacements:
        if old not in head:
            raise ValueError(f"Expected pattern not found: {old}")
        head = head.replace(old, new)
    tree = ast.parse(head, filename=str(dest))
    funcs = {node.name for node in tree.body if isinstance(node, ast.FunctionDef)}
    if "read_stock_table" not in funcs:
        raise ValueError("read_stock_table missing from extracted output")
    if "copy_missing_from_mount" in funcs or "main" in funcs:
        raise ValueError("Unexpected firmware installation code remained")
    dest.write_text(head, encoding="utf-8", newline="\n")


def main() -> int:
    if len(sys.argv) != 3:
        sys.stderr.write(f"Usage: {sys.argv[0]} IMPORT_GPU_FIRMWARE DEST_PY\n")
        return 2
    extract(Path(sys.argv[1]), Path(sys.argv[2]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
