#!/usr/bin/env python3
"""Check, install, update or remove the inspected PHB110 files. Never reload or reboot."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

PREVIOUS = "34d73c0316260c7ca7d94b273e7351edd9fbf3947780af3aab7a0a750ce09d61"
MANIFEST = "3ce37a362c07898ec50892b4ba9714434ffd220997a10e671a09cd50da908a04"
UNIT = "salami-iris-boot.service"
SERVICE = Path("etc/systemd/system") / UNIT
LINK = SERVICE.parent / "sysinit.target.wants" / UNIT
TARGET = "../" + UNIT
BASE = Path("usr/local/lib/salami-iris-boot")
RECEIPT = BASE / "SHA256SUMS"
DIRS = (BASE, Path("etc/systemd/system/user@100.service.d"), Path("etc/systemd/user/wireplumber.service.d"))


def need(ok, message):
    if not ok:
        raise RuntimeError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def parse(data):
    digest = sha(data)
    need(digest in (PREVIOUS, MANIFEST), "unknown manifest")
    entries = {Path(line[66:]): line[:64] for line in data.decode("ascii").splitlines()}
    entries[RECEIPT] = digest
    return entries


def mode(path):
    return 0o755 if path.name in ("stage", "identify") else 0o644


def checked(root, path, expected=None):
    file = root / path
    need(not file.is_symlink() and file.is_file() and file.resolve() == file, f"unexpected file {file}")
    data = file.read_bytes()
    if expected is not None:
        need(sha(data) == expected, f"modified file {file}")
    return data


def sync_dir(directory):
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def check(root):
    entries = parse(checked(root, RECEIPT))
    for path, digest in entries.items():
        checked(root, path, digest)
        stat = (root / path).stat()
        need(stat.st_uid == 0 and stat.st_mode & 0o7777 == mode(path), f"wrong ownership or mode {path}")
    need((root / LINK).is_symlink() and os.readlink(root / LINK) == TARGET, "unexpected enablement")
    need((root / LINK).resolve() == root / SERVICE, "wrong service target")
    return entries


def install(root, payload, verify):
    entries = parse(payload[RECEIPT])
    need(entries.keys() == payload.keys(), "unexpected package files")
    for path in (*DIRS, SERVICE, LINK):
        dest = root / path
        need(dest.parent.is_dir() and dest.parent.resolve() == dest.parent, f"unsafe parent {dest}")
        need(not os.path.lexists(dest), f"would overwrite {dest}")
    for path, digest in entries.items():
        need(sha(payload[path]) == digest, f"bad input {path}")
    created, files = [], []
    try:
        for path in DIRS:
            (root / path).mkdir(mode=0o755)
            created.append(root / path)
            sync_dir((root / path).parent)
        for path in entries:
            dest = root / path
            with dest.open("xb") as stream:
                files.append(dest)
                stream.write(payload[path])
                stream.flush()
                os.fchmod(stream.fileno(), mode(path))
                os.fsync(stream.fileno())
            sync_dir(dest.parent)
            checked(root, path, entries[path])
        verify(root)
        (root / LINK).symlink_to(TARGET)
        files.append(root / LINK)
        sync_dir((root / LINK).parent)
        check(root)
    except BaseException:
        for path in reversed(files):
            path.unlink()
        for path in reversed(created):
            path.rmdir()
        raise


def replace_file(root, path, data):
    dest = root / path
    with tempfile.NamedTemporaryFile(dir=dest.parent, delete=False) as stream:
        temp = Path(stream.name)
        try:
            stream.write(data)
            stream.flush()
            os.fchmod(stream.fileno(), mode(path))
            os.fsync(stream.fileno())
            os.replace(temp, dest)
        finally:
            temp.unlink(missing_ok=True)
    sync_dir(dest.parent)


def update(root, payload, verify):
    old = check(root)
    new = parse(payload[RECEIPT])
    need(old[RECEIPT] == PREVIOUS and new[RECEIPT] == MANIFEST, "unexpected revision")
    need(old.keys() == new.keys() == payload.keys(), "unexpected package files")
    paths = (BASE / "stage", SERVICE, RECEIPT)
    need({p for p in old if old[p] != new[p]} == set(paths), "unexpected changes")
    for path, digest in new.items():
        need(sha(payload[path]) == digest, f"bad input {path}")
    backup = {p: checked(root, p, old[p]) for p in paths}
    try:
        for path in paths:
            checked(root, path, old[path])
            replace_file(root, path, payload[path])
        need(check(root) == new, "invalid updated installation")
        verify(root)
    except BaseException:
        for path in reversed(paths):
            if checked(root, path) == payload[path]:
                replace_file(root, path, backup[path])
        need(check(root) == old, "invalid restored installation")
        raise


def rollback(root):
    entries = check(root)
    (root / LINK).unlink()
    sync_dir((root / LINK).parent)
    for path in entries:
        (root / path).unlink()
        sync_dir((root / path).parent)
    for path in DIRS:
        directory = root / path
        if not any(directory.iterdir()):
            directory.rmdir()
            sync_dir(directory.parent)
    return entries


def verify_unit(root):
    subprocess.run(["systemd-analyze", f"--root={root}", "--generators=no", "--man=no",
                    "verify", UNIT], check=True, timeout=12)


def package(src):
    src = src.resolve(strict=True)
    entries = parse((src / "SHA256SUMS").read_bytes())
    return {path: checked(src, path if path != RECEIPT else Path("SHA256SUMS"), digest)
            for path, digest in entries.items()}


def test(payload, previous=None):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        for path in (*DIRS, LINK):
            (root / path).parent.mkdir(parents=True, exist_ok=True)
        def fail(_):
            raise ValueError("simulated unit error")
        try:
            install(root, payload, fail)
        except ValueError:
            need(not any(os.path.lexists(root / p) for p in (*DIRS, LINK, SERVICE)), "partial install")
        else:
            raise AssertionError("missed injected error")
        if previous is not None:
            install(root, previous, lambda _: None)
            try:
                update(root, payload, fail)
            except ValueError:
                need(check(root)[RECEIPT] == PREVIOUS, "failed update rollback")
            else:
                raise AssertionError("missed verification error")
            update(root, payload, lambda _: None)
            need(check(root)[RECEIPT] == MANIFEST, "update failed")
        else:
            install(root, payload, lambda _: None)
        try:
            install(root, payload, lambda _: None)
        except RuntimeError:
            check(root)
        else:
            raise AssertionError("overwrote an installation")
        file = root / BASE / "stage"
        file.write_bytes(b"changed")
        try:
            rollback(root)
        except RuntimeError:
            need((root / LINK).is_symlink(), "partial removal")
        else:
            raise AssertionError("removed a modified file")
        file.write_bytes(payload[BASE / "stage"])
        other = root / DIRS[1] / "unrelated.conf"
        other.write_bytes(b"untouched")
        rollback(root)
        need(not os.path.lexists(root / LINK) and not (root / SERVICE).exists(), "still enabled")
        need(other.read_bytes() == b"untouched", "removed an unrelated file")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["install", "update", "check", "rollback", "test"])
    parser.add_argument("package", nargs="?", type=Path)
    parser.add_argument("--previous", type=Path, help="exercise update and recovery in test")
    args = parser.parse_args()
    need(os.geteuid() == 0, "root required")
    os.umask(0o022)
    root = Path("/")
    if args.action == "test":
        payload = package(args.package)
        test(payload, package(args.previous) if args.previous else None)
        entries = parse(payload[RECEIPT])
    else:
        need(Path("/sys/firmware/devicetree/base/compatible").read_bytes() ==
             b"oneplus,salami\0qcom,sm8550\0", "wrong platform")
        need(Path("/sys/firmware/devicetree/base/chosen/fdt-handoff/stock-bootargs").read_bytes() ==
             b"oplusboot.prjname=22811\0", "wrong project")
        if args.action in ("install", "update"):
            payload = package(args.package)
            need(sha(payload[RECEIPT]) == MANIFEST, "obsolete package")
            action = install if args.action == "install" else update
            action(root, payload, verify_unit)
            entries = check(root)
        elif args.action == "check":
            entries = check(root)
        else:
            entries = rollback(root)
    print("PASS", args.action, entries[RECEIPT])


if __name__ == "__main__":
    main()
