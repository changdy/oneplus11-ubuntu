#!/usr/bin/env bash
# Validate SMB3 on an ARM64 Ubuntu machine even if its kernel lacks CIFS.
# The caller supplies a trusted archive digest and streams the matching
# server binaries and config from the Phosh build on stdin.
set -euo pipefail
[[ $EUID == 0 && $(uname -m) == aarch64 && $(cat /proc/1/comm) == systemd ]]
[[ $# == 1 && $1 =~ ^[a-f0-9]{64}$ ]]

isolated_samba() {
    set -Eeuo pipefail
    umask 077
    trap 'echo "SMB_PRIVATE_ERROR line=$LINENO status=$?"' ERR
    [[ $$ == 1 && $(readlink /proc/self/ns/net) != "$1" && $(readlink /proc/self/ns/mnt) != "$2" ]]
    [[ $(ip -o link show | awk -F ': ' '{print $2}') == lo ]]
    [[ ,$(findmnt -rn -o VFS-OPTIONS -T /), == *,ro,* ]]
    mount -t tmpfs -o size=128m,nosuid,nodev,mode=0755 tmpfs /run
    mount -t tmpfs -o size=16m,nosuid,nodev,mode=1777 tmpfs /tmp
    [[ $(stat -fc %T /run) == tmpfs && $(stat -fc %T /tmp) == tmpfs ]]
    cd /run
    # Early daemon initialization may consult the distribution paths
    # before applying the settings from the temporary smb.conf.
    local path
    for path in /var/log /var/lib /var/cache; do
        mount -t tmpfs -o size=16m,nosuid,nodev,noexec tmpfs "$path"
        mkdir -m0755 "$path/samba"
    done
    mkdir -m0755 /run/samba state cache locks pid
    mkdir -m700 private logs /var/lib/samba/private
    install -d -m700 -o salami -g salami /run/share
    cat > program.tar.gz
    printf '%s  program.tar.gz\n' "$3" | sha256sum --strict --quiet -c -
    tar -mxzf program.tar.gz --no-same-owner
    local lib=/usr/lib/aarch64-linux-gnu
    mount --bind "/run$lib/samba" "$lib/samba"
    export LD_LIBRARY_PATH="/run$lib:/run$lib/samba" HOME=/run
    sed -e 's|path = /srv/salami$|path = /run/share|' -e '/^\[global\]/a\
    private dir = /run/private\
    passdb backend = tdbsam:/run/private/passdb.tdb\
    state directory = /run/state\
    cache directory = /run/cache\
    lock directory = /run/locks\
    pid directory = /run/pid\
    log file = /run/logs/samba.log\
    unix password sync = no\
    pam password change = no' etc/samba/smb.conf > test.conf
    usr/bin/testparm -s --parameter-name=interfaces test.conf 2>/dev/null | grep -Fxq lo
    grep -Fq 'path = /run/share' test.conf
    ip link set lo up
    python3 -IB - <<'PY'
import ctypes as c
import os
import secrets
import socket
import subprocess
import time
from pathlib import Path

# Only the temporary Samba database in tmpfs receives this test account.
pw = secrets.token_hex(20).encode()
subprocess.run(["/run/usr/bin/smbpasswd", "-s", "-c", "/run/test.conf", "-a", "salami"],
               input=(pw + b"\n") * 2, check=True, stdout=subprocess.DEVNULL)
assert Path("/run/private/passdb.tdb").is_file()
proc = subprocess.Popen(["/run/usr/sbin/smbd", "--foreground", "--no-process-group",
                         "--debug-stdout", "--configfile=/run/test.conf",
                         "--option=server min protocol=SMB3_11"],
                        stdin=subprocess.DEVNULL, start_new_session=True)
try:
    for _ in range(80):
        if proc.poll() is not None:
            raise RuntimeError(f"temporary smbd exited with status {proc.returncode}")
        try:
            with socket.create_connection(("127.0.0.1", 445), timeout=0.3):
                break
        except OSError:
            time.sleep(0.2)
    else:
        raise RuntimeError("SMB listener timeout")
    print("SMB_PRIVATE_READY", flush=True)
    smb = c.CDLL("libsmbclient.so.0", use_errno=True)
    ptr, num = c.c_void_p, c.c_int

    @c.CFUNCTYPE(None, ptr, ptr, ptr, num, ptr, num, ptr, num)
    def auth(server, share, group, glen, user, ulen, password, plen):
        for buf, size, value in ((group, glen, b"WORKGROUP"), (user, ulen, b"salami"), (password, plen, pw)):
            if size > len(value):
                c.memmove(buf, value + b"\0", len(value) + 1)

    assert smb.smbc_init(auth, 0) == 0
    url = "smb://127.0.0.1/salami/测试.bin".encode()
    payload = os.urandom(65536)
    fd = smb.smbc_open(url, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    if fd < 0:
        raise OSError(c.get_errno(), "SMB create")
    assert smb.smbc_write(fd, payload, len(payload)) == len(payload)
    assert smb.smbc_close(fd) == 0
    assert Path("/run/share/测试.bin").read_bytes() == payload
    fd = smb.smbc_open(url, os.O_RDONLY, 0)
    assert fd >= 0
    buf = c.create_string_buffer(len(payload))
    assert smb.smbc_read(fd, buf, len(payload)) == len(payload) and buf.raw == payload
    assert smb.smbc_close(fd) == 0
    assert smb.smbc_unlink(url) == 0
    assert not Path("/run/share/测试.bin").exists()
    print("SMB_PRIVATE_PASS SMB3_11 authenticated 65536 bytes write read unlink", flush=True)
finally:
    proc.terminate()
    proc.wait(timeout=12)
PY
}

program="$(declare -f isolated_samba)"$'\nisolated_samba "$@"'
exec systemd-run --quiet --wait --pipe --collect --expand-environment=no \
    -p ProtectSystem=strict -p RuntimeMaxSec=90 -p TimeoutStopSec=10 -p MemoryMax=512M \
    unshare --mount --propagation private --net --ipc --uts --pid --fork --kill-child --mount-proc \
    env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 bash -c "$program" samba-test \
    "$(readlink /proc/self/ns/net)" "$(readlink /proc/self/ns/mnt)" "$1"
