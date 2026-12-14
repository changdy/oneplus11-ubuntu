#!/usr/bin/env python3
"""Verify the PHB110 source index without checking out branches or running archived code."""
import argparse
from collections import Counter, defaultdict
import csv
import hashlib
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
INDEX = ROOT / "docs/source-archive.tsv"
LAB = "archive/phb110-lab-20261214"
SCOPES = Counter(docs=71, usb=2, support=262, match=42)


def git(*args):
    return subprocess.check_output(["git", "--no-replace-objects", *args], cwd=ROOT)


def check_path(value, roots):
    path = PurePosixPath(value)
    if (len(path.parts) < 2 or path.parts[0] not in roots or ".." in path.parts
            or path.as_posix() != value or "\\" in value or ":" in value):
        raise ValueError(f"unexpected path {value!r}")


def read_index():
    rows = defaultdict(list)
    scopes = Counter()
    seen = set()
    with INDEX.open(encoding="utf-8", newline="") as stream:
        for item in csv.DictReader(stream, delimiter="\t"):
            src, ref = item["original"], item["branch"]
            check_path(src, {"build"})
            check_path(item["path"], {"scripts", "patches", "config"} if ref == "main" else {"experiments"})
            if src in seen or ref not in ("main", LAB) or item["change"] not in ("same", "eol", "adapted"):
                raise ValueError(f"duplicate or invalid record for {src}")
            for key, length in (("commit", 40), ("blob", 40), ("sha256", 64)):
                if not re.fullmatch("[0-9a-f]{%d}" % length, item[key]):
                    raise ValueError(f"invalid {key} for {src}")
            seen.add(src)
            scopes[item["scope"]] += 1
            rows[ref, item["commit"]].append(item)
    if scopes != SCOPES or len(rows) != 2 or {ref for ref, _ in rows} != {"main", LAB}:
        raise ValueError("incomplete source index")
    return rows


def check_original(item):
    name = item["original"]
    path = (ROOT / name).resolve(strict=True)
    if not path.is_relative_to((ROOT / "build").resolve()):
        raise ValueError(f"outside build directory: {name}")
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != item["sha256"]:
        raise ValueError(f"original changed: {name}")
    if item["change"] != "adapted":
        if item["change"] == "eol":
            data = data.replace(b"\r\n", b"\n")
        oid = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
        if oid != item["blob"]:
            raise ValueError(f"original differs from Git: {name}")


def verify(args):
    total = 0
    for (ref, commit), items in sorted(read_index().items()):
        if args.main_only and ref != "main":
            continue
        paths = {}
        for entry in git("ls-tree", "-r", "-z", commit, "--", "scripts", "patches",
                         "config", "experiments").decode().split("\0"):
            if entry:
                header, path = entry.split("\t", 1)
                mode, kind, oid = header.split()
                if kind == "blob" and mode in ("100644", "100755"):
                    paths[path] = oid
        for item in items:
            if paths.get(item["path"]) != item["blob"]:
                raise ValueError(f"missing or different Git file: {ref} {item['path']}")
            if args.check_originals:
                check_original(item)
        if ref == LAB:
            expected = {p for p in paths if p.startswith("experiments/") and p != "experiments/README.md"}
            if expected != {row["path"] for row in items}:
                raise ValueError("incomplete experiments coverage")
        total += len(items)
        print(f"PASS {ref} {commit[:12]}: {len(items)} original paths, "
              f"{len({row['path'] for row in items})} Git files")
    print(f"PASS {total} records" + (" including local SHA-256" if args.check_originals else ""))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--main-only", action="store_true", help="skip the lab commit if unavailable")
    parser.add_argument("--check-originals", action="store_true", help="also compare local build files")
    try:
        verify(parser.parse_args())
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
        sys.exit(f"FAIL {error}")
