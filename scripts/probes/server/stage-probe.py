"""Stage the diskless PHB110 probe for build-rpmh-ram-trial.sh."""
from datetime import datetime, timezone
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


def run(*args, **kw):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE, **kw).stdout


def need(ok, what):
    if not ok:
        raise SystemExit(what)


def main(base, tmp, out):
    here = Path(__file__).resolve().parent
    work, art = base / "work", base / "artifacts"
    release = (work / "kernel-build/include/config/kernel.release").read_text().strip()
    need(tmp.name.startswith("rpmh-ram-pack.") and tmp.parent == base.parent and
         release == "7.3.5-salami-phosh-adsp-rpmh-trial-server" and not any(out.iterdir()), "bad input")
    run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=art)
    run("cmp", work / "kernel-package/kernel.config", art / "kernel.config")
    run("cmp", work / "kernel-package/boot.img", art / "boot-phosh-usb.img")
    run("grep", "-Fxq", "CONFIG_PHY_QCOM_QMP_UFS=m", art / "kernel.config")
    shutil.copyfile(art / "server-packages.tsv", out / "server-packages.tsv")
    build = datetime.now(timezone.utc).strftime("server-probe-%Y%m%dT%H%M%SZ")
    for file, value in (("build-id.txt", build), ("trial-modem.txt", "off"), ("trial-reset.txt", "8min")):
        (out / file).write_text(value + "\n")

    root = work / "rootfs"
    payload = tmp / "payload"
    payload.mkdir(mode=0o755)
    os.umask(0o022)

    def install(src, dest, mode=0o644):
        dest = payload / dest
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, dest)
        dest.chmod(mode)

    lib = Path("usr/lib/aarch64-linux-gnu")
    pending = [Path("usr/bin") / p for p in ("bash", "ip", "ping", "wg", "smbpasswd")]
    pending += [Path("usr/sbin") / p for p in ("smbd", "mount.cifs", "swapon")]
    pending += [lib / "ld-linux-aarch64.so.1", lib / "libnss_files.so.2"]
    for d in ("usr/libexec/samba", lib / "samba"):
        pending.extend(p.relative_to(root) for p in (root / d).rglob("*") if p.is_file())
    copied = set()
    while pending:
        path = pending.pop()
        if path in copied:
            continue
        src = (root / path).resolve(strict=True)
        need(src.is_relative_to(root) and src.is_file(), "unexpected ELF source")
        with src.open("rb") as f:
            if f.read(4) != b"\x7fELF":
                continue
        install(src, path, 0o755)
        copied.add(path)
        dyn = run("aarch64-linux-gnu-readelf", "-d", src)
        for soname in re.findall(r"\(NEEDED\).*?\[([^\]]+)\]", dyn):
            dep = next((d / soname for d in (lib, lib / "samba") if (root / d / soname).is_file()), None)
            need(dep is not None, "Missing dependency " + soname)
            pending.append(dep)
    install(root / lib / "ld-linux-aarch64.so.1", "lib/ld-linux-aarch64.so.1", 0o755)
    conf = here.parents[2] / "config/phosh-server/smb.conf"
    run("cmp", conf, root / "etc/samba/smb.conf")
    install(conf, "etc/samba/smb.conf")
    for name, content in {
        "passwd": "root:x:0:0::/run:/bin/sh\nsalami:x:1000:1000::/srv/salami:/bin/false\nnobody:x:65534:65534::/:/bin/false\n",
        "group": "root:x:0:\nsalami:x:1000:\nnogroup:x:65534:\n",
        "nsswitch.conf": "passwd: files\ngroup: files\nhosts: files\n",
        "hosts": "127.0.0.1 localhost salami-probe\n::1 localhost\n",
    }.items():
        (payload / "etc" / name).write_text(content)
    install(here / "probe-tests.sh", "probe/tests.sh")
    install(here / "kernel-checks.sh", "probe/kernel-checks.sh")
    run("aarch64-linux-gnu-gcc", "-Wall", "-Wextra", "-Werror", "-Os", "-s", "-static",
        here / "probe-io.c", "-o", payload / "probe/io")
    run("bash", "-n", here / "probe-tests.sh")
    run("sh", "-n", here / "probe-init.sh")

    deb = tmp / "deb"
    run("dpkg-deb", "-x", work / f"kernel-package/linux-image-{release}.deb", deb)
    run("depmod", "-b", deb, release)
    names = []
    for mod in ("zram", "wireguard", "cifs", "nls_utf8", "veth", "ctr", "ccm", "gcm", "md5"):
        for line in run("modprobe", "-C", "/dev/null", "-d", deb, "-S", release, "--show-depends", mod).splitlines():
            if line.startswith("builtin "):
                continue
            op, file = line.split()
            path = Path(file).resolve(strict=True)
            need(op == "insmod" and path.is_relative_to(deb) and path.suffix == ".ko" and
                 "ufs" not in path.name and run("modinfo", "-F", "vermagic", path).startswith(release + " "),
                 "unexpected module " + path.name)
            if path.name not in names:
                names.append(path.name)
                install(path, "modules/" + path.name)
    (payload / "modules/order").write_text("".join(n + "\n" for n in names))
    shutil.copyfile(payload / "modules/order", out / "modules.txt")
    with (out / "payload.sha256").open("w") as dest:
        for p in sorted(payload.rglob("*")):
            if p.is_file():
                dest.write(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(payload)}\n")
    run("tar", "--numeric-owner", "--owner=0", "--group=0", "--mtime=@0", "--sort=name",
        "-cf", tmp / "payload.tar", "-C", payload, "etc", "usr", "lib", "modules", "probe")
    lines = []
    for row in (work / "initramfs/rootfs.list").read_text().splitlines():
        field = row.split()
        if field[1] in ("/etc/root-partlabel", "/bin/salami-usb-evidence"):
            continue
        if field[1] == "/init":
            field[2] = str(here / "probe-init.sh")
        if field[1] == "/etc/build-id":
            field[2] = str(out / "build-id.txt")
        if field[0] == "file":
            need(field[1] in ("/init", "/etc/build-id", "/bin/busybox", "/bin/salami-usb-gadget") or
                 field[1].startswith("/lib/firmware/qcom/sm8550/oneplus/salami/adsp"), "unexpected RAM file")
        lines.append(" ".join(field))
    lines.append(f"file /payload.tar {tmp}/payload.tar 0400 0 0")
    (tmp / "ramfs.list").write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(*(Path(p).resolve(strict=True) for p in sys.argv[1:]))
