#!/usr/bin/env python3
"""Extract boot identities after verifying both release manifests."""
import hashlib
from pathlib import Path
import runpy
import sys

ssc = runpy.run_path(str(Path(__file__).with_name("run-salami-ssc-once.py")))


def digest(path):
    with path.open("rb") as data:
        return hashlib.file_digest(data, "sha256").hexdigest()


def board(name, build):
    notes = digest(build / "kernel.notes")
    runtime = digest(build / "combined/runtime.sha256")
    pair = f"{notes} {runtime}".encode()
    image = build / "guard-trial/boot.img"
    dt = (build / "salami.dtb").read_bytes()
    if ((build / "combined/pair").read_bytes().strip() != pair
            or dt.count(pair + b"\0") != 1 or image.stat().st_size != 201326592):
        raise ValueError(f"Invalid kernel/DT pair for {name}")
    # split1 and k2 have identical first/last 64 KiB. Check the page with
    # the actual kernel notes too, without scanning 192 MiB on every boot.
    data = image.read_bytes()
    marker = (build / "kernel.notes").read_bytes()
    if not marker or data.count(marker) != 1:
        raise ValueError(f"Ambiguous kernel notes in {name}")
    block = data.index(marker) // 4096
    page = hashlib.sha256(data[block*4096:(block+1)*4096]).hexdigest()
    return f"{name} {notes} {runtime} {digest(image)} {ssc['boot_edges'](image)} {block} {page}"


if __name__ == "__main__":
    rows = [board(label, Path(directory))
            for label, directory in zip(("split1", "k2"), sys.argv[1:], strict=True)]
    if any(len({row.split()[i] for row in rows}) != len(rows) for i in (1, 3, 7)):
        raise ValueError("Indistinguishable mobile kernel releases")
    print(*rows, sep="\n")
