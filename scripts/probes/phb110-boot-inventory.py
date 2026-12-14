#!/usr/bin/env python3
"""Read only boot-related system files. Emit metadata and SHA-256, no file bodies."""
import argparse
import hashlib
import os
import stat
import sys
import tarfile
from pathlib import Path

trees = (
    "etc/modules-load.d", "etc/modprobe.d", "etc/systemd/system", "etc/systemd/user",
    "etc/udev/rules.d", "etc/init.d", "etc/sysctl.d", "etc/ld.so.conf.d",
    "usr/lib/systemd/system", "usr/lib/systemd/user", "usr/lib/udev",
    "usr/lib/modules-load.d", "usr/lib/modprobe.d", "usr/lib/sysctl.d",
    "usr/local/sbin", "usr/local/bin", "usr/lib/salami",
    "usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial", "usr/lib/firmware/qcom/sm8550",
)
individual = (
    "etc/fstab", "etc/modules", "etc/docker/daemon.json", "etc/ld.so.preload",
    "usr/sbin/ModemManager", "usr/bin/mmcli", "usr/bin/phosh", "usr/bin/phoc",
    "usr/libexec/gnome-session-init-worker", "usr/lib/systemd/systemd",
)


def selected(name):
    if any(s in name.lower() for s in (".key", ".pem", "secret", "password", "credential", "token")):
        return False
    return name in individual or any(name.startswith(p + "/") for p in trees)


def entry(path, mode, uid, gid, kind, value):
    if kind == "file":
        digest = hashlib.file_digest(value, "sha256").hexdigest()
    else:
        digest = hashlib.sha256(os.fsencode(value)).hexdigest()
    print(path, oct(stat.S_IMODE(mode)), uid, gid, kind, digest, sep="\t")


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("mode", choices=("backup", "running"),
                    help="read a tar stream on stdin or inspect the running Linux system")
args = parser.parse_args()
if args.mode == "backup":
    with tarfile.open(fileobj=sys.stdin.buffer, mode="r|", ignore_zeros=True) as archive:
        for member in archive:
            name = member.name.removeprefix("./").lstrip("/")
            if not selected(name) or ".." in Path(name).parts or any(t in name for t in "\t\r\n"):
                continue
            if member.issym() or member.islnk():
                entry(name, member.mode, member.uid, member.gid,
                      "link" if member.issym() else "hardlink", member.linkname)
            elif member.isfile():
                with archive.extractfile(member) as handle:
                    entry(name, member.mode, member.uid, member.gid, "file", handle)
else:
    os.nice(15)
    def names():
        yield from individual
        for prefix in trees:
            for p in (Path("/") / prefix).rglob("*"):
                yield p.relative_to("/").as_posix()

    for name in names():
        if not selected(name):
            continue
        path = Path("/") / name
        try:
            s = path.lstat()
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(s.st_mode):
            entry(name, s.st_mode, s.st_uid, s.st_gid, "link", os.readlink(path))
        elif stat.S_ISREG(s.st_mode):
            with open(os.open(path, os.O_RDONLY | os.O_NOATIME | os.O_NOFOLLOW), "rb") as handle:
                entry(name, s.st_mode, s.st_uid, s.st_gid, "file", handle)
