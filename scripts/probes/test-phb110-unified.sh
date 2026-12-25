#!/usr/bin/env bash
# Inside-QEMU end-to-end verification for the PHB110 unified kernel + net-suite + AppArmor + Server 8.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C

echo "=== [Q1] Kernel modules check ==="
rel=$(uname -r)
test "$rel" = "7.3.5-salami-phosh-adsp-rpmh-trial"
for mod in cifs nls_utf8 nfsd wireguard zram overlay br_netfilter nf_nat nf_tables \
    rfcomm uhid dm_crypt xfs exfat system_heap cma_heap i2c-qcom-cci imx890 qcom-camss \
    phb110-aux phb110-vcm; do
    modprobe -n "$mod" >/dev/null
done
for mod in cifs nls_utf8 nfsd wireguard zram rfcomm uhid dm_crypt xfs exfat \
    nf_tables nf_nat nft_nat nft_fib_ipv4 nft_fib_ipv6 nft_masq nf_conntrack_netlink bridge veth; do
    modprobe "$mod"
    test -d "/sys/module/$mod" || test -d "/sys/module/${mod//-/_}"
done
echo "PASS UNIFIED_MODULES"

echo "=== [Q2] AppArmor enforcing check ==="
systemctl is-active --quiet apparmor.service
test -f /sys/kernel/security/apparmor/profiles
grep -q 'enforce' /sys/kernel/security/apparmor/profiles
bash /usr/local/sbin/verify-apparmor.sh 2>/dev/null || {
    # Fallback inline enforce check if helper script is not staged
    python3 - <<'PY'
import os, subprocess
prof = r"""
#include <tunables/global>
profile salami-qa /bin/cat {
  /bin/cat mr,
  /etc/hostname r,
  deny /etc/passwd r,
  /lib/** mr,
  /usr/lib/** mr,
  /etc/ld.so.cache r,
}
"""
p = "/tmp/salami-qa.profile"
open(p, "w").write(prof)
subprocess.run(["apparmor_parser", "-r", p], check=True)
try:
    r_ok = subprocess.run(["aa-exec", "-p", "salami-qa", "/bin/cat", "/etc/hostname"], capture_output=True)
    r_deny = subprocess.run(["aa-exec", "-p", "salami-qa", "/bin/cat", "/etc/passwd"], capture_output=True)
    assert r_ok.returncode == 0, f"hostname read failed: {r_ok}"
    assert r_deny.returncode != 0, "passwd read was NOT denied by AppArmor!"
finally:
    subprocess.run(["apparmor_parser", "-R", p], check=False)
    os.unlink(p)
print("PASS INLINE_APPARMOR_ENFORCE")
PY
}
echo "PASS UNIFIED_APPARMOR"

echo "=== [Q3] Server 8 kernel features check ==="
# CPU quota (cpu.max)
test -f /sys/fs/cgroup/cgroup.controllers
grep -qw cpu /sys/fs/cgroup/cgroup.controllers
grep -qw io /sys/fs/cgroup/cgroup.controllers
# ZRAM active (2 GiB LZ4)
swapon --show | grep -q zram0
test "$(cat /sys/block/zram0/comp_algorithm | grep -o '\[[^]]*\]')" = "[lz4]"
# Block I/O throttle rule syntax check on zram0
majmin=$(cat /sys/block/zram0/dev)
mkdir -p /sys/fs/cgroup/salami-io-test
echo "$majmin rbps=1048576 wbps=1048576" > /sys/fs/cgroup/salami-io-test/io.max
grep -q "rbps=1048576" /sys/fs/cgroup/salami-io-test/io.max
rmdir /sys/fs/cgroup/salami-io-test
# Dual-stack policy routing table 101
ip link set lo up
ip -4 addr add 198.18.0.1/32 dev lo
ip -6 addr add fd99::1/128 dev lo nodad
ip -4 rule add from 198.18.0.1/32 table 101
ip -6 rule add from fd99::1/128 table 101
ip -4 route add 198.18.1.0/24 dev lo table 101
ip -6 route add fd99:1::/64 dev lo table 101
ip -4 route get 198.18.1.1 from 198.18.0.1 | grep -q 'table 101'
ip -6 route get fd99:1::1 from fd99::1 | grep -q 'table 101'
ip -4 route flush table 101
ip -6 route flush table 101
ip -4 rule del from 198.18.0.1/32 table 101
ip -6 rule del from fd99::1/128 table 101
ip -4 addr del 198.18.0.1/32 dev lo
ip -6 addr del fd99::1/128 dev lo
# WireGuard dual-netns handshake (keys under /etc/wireguard to honor Ubuntu AppArmor profile)
mkdir -p /etc/wireguard/qa
chmod 0700 /etc/wireguard/qa
wg genkey > /etc/wireguard/qa/a.key; wg pubkey < /etc/wireguard/qa/a.key > /etc/wireguard/qa/a.pub
wg genkey > /etc/wireguard/qa/b.key; wg pubkey < /etc/wireguard/qa/b.key > /etc/wireguard/qa/b.pub
ip netns add wg-a; ip netns add wg-b
ip link add veth-wga type veth peer name veth-wgb
ip link set veth-wga netns wg-a; ip link set veth-wgb netns wg-b
ip -n wg-a addr add 10.200.0.1/24 dev veth-wga; ip -n wg-a link set veth-wga up
ip -n wg-b addr add 10.200.0.2/24 dev veth-wgb; ip -n wg-b link set veth-wgb up
ip -n wg-a link add wg0 type wireguard; ip -n wg-b link add wg0 type wireguard
ip -n wg-a addr add 10.201.0.1/24 dev wg0; ip -n wg-b addr add 10.201.0.2/24 dev wg0
ip netns exec wg-a wg set wg0 listen-port 51820 private-key /etc/wireguard/qa/a.key peer "$(cat /etc/wireguard/qa/b.pub)" allowed-ips 10.201.0.2/32 endpoint 10.200.0.2:51820
ip netns exec wg-b wg set wg0 listen-port 51820 private-key /etc/wireguard/qa/b.key peer "$(cat /etc/wireguard/qa/a.pub)" allowed-ips 10.201.0.1/32 endpoint 10.200.0.1:51820
ip -n wg-a link set wg0 up; ip -n wg-b link set wg0 up
ip netns exec wg-a ping -c 2 -W 3 10.201.0.2 >/dev/null
ip netns exec wg-a wg show wg0 latest-handshakes | awk '$2>0 {ok=1} END{exit !ok}'
ip netns del wg-a; ip netns del wg-b
rm -rf /etc/wireguard/qa
echo "PASS UNIFIED_SERVER8"

echo "=== [Q4] Identity, net-guard, Avahi, and default service states ==="
/usr/local/sbin/salami-net-init.sh
host=$(cat /etc/hostname)
echo "HOSTNAME=$host"
printf '%s' "$host" | grep -Eq '^node-[0-9a-f]{4}$'
test "$host" != "oneplus-11"
# Check .local resolves via NSS/Avahi
getent hosts "${host}.local" | grep -q .
# Verify default ON/OFF states
for u in smbd.service salami-wsdd.service avahi-daemon.service salami-net-guard.service apparmor.service; do
    systemctl is-active --quiet "$u" || { echo "Expected active: $u" >&2; exit 1; }
done
for u in nfs-server.service salami-webdav.service salami-vnc.service cockpit.socket apache2.service; do
    if systemctl is-active --quiet "$u" 2>/dev/null; then
        echo "Expected inactive by default: $u" >&2
        exit 1
    fi
done
test -e /etc/avahi/services/salami-ssh.service
test -e /etc/avahi/services/salami-smb.service
test ! -e /etc/avahi/services/salami-nfs.service
test ! -e /etc/avahi/services/salami-webdav.service
test ! -e /etc/avahi/services/salami-vnc.service
nft list table inet salami_net_guard | grep -q 'wwan'
echo "PASS UNIFIED_DEFAULTS_AND_DISCOVERY"

echo "=== [Q5] Cross-protocol SMB3 + NFSv4 + WebDAV (HTTP 8085 & HTTPS 8443) ==="
init_pw=/etc/salami/secrets/initial-password
test "$(stat -c %a "$init_pw")" = "600"
pw=$(cat "$init_pw")
test "${#pw}" -ge 12

# SMB: reject anonymous
if smbclient //127.0.0.1/share -N -c 'ls' >/dev/null 2>&1; then
    echo "ERROR: SMB allowed anonymous access!" >&2
    exit 1
fi
# SMB: mount via kernel cifs SMB3 and write
mkdir -p /mnt/qa-smb /mnt/qa-nfs
cred=/tmp/.qa-smb.cred
printf 'username=salami\npassword=%s\n' "$pw" > "$cred"
chmod 0600 "$cred"
mount -t cifs //127.0.0.1/share /mnt/qa-smb -o "credentials=$cred,vers=3.1.1,uid=1000,gid=1000"
echo "smb-data-123" > /mnt/qa-smb/from-smb.txt
echo "PASS SMB3_MOUNT_WRITE"

# Enable NFSv4
salami-svc enable nfs
test -e /etc/avahi/services/salami-nfs.service
mount -t nfs4 127.0.0.1:/srv/salami/share /mnt/qa-nfs
grep -Fxq "smb-data-123" /mnt/qa-nfs/from-smb.txt
echo "nfs-data-456" > /mnt/qa-nfs/from-nfs.txt
test "$(stat -c '%u:%g' /srv/salami/share/from-nfs.txt)" = "1000:1000"
grep -Fxq "nfs-data-456" /mnt/qa-smb/from-nfs.txt
echo "PASS NFSV4_CROSS_RW"

# Enable WebDAV (HTTP 8085 + self-signed HTTPS 8443)
salami-svc enable webdav
test -e /etc/avahi/services/salami-webdav.service
sleep 1
# Reject anonymous
test "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8085/from-smb.txt)" = "401"
test "$(curl -sk -o /dev/null -w '%{http_code}' https://127.0.0.1:8443/from-smb.txt)" = "401"
# Cert SAN includes node-xxxx.local
openssl x509 -in /etc/salami/webdav/cert.pem -noout -ext subjectAltName | grep -q "DNS:${host}.local"
# Authenticated GET / PUT / DELETE over both HTTP and HTTPS
test "$(curl -sf -u "salami:${pw}" http://127.0.0.1:8085/from-smb.txt)" = "smb-data-123"
test "$(curl -skf -u "salami:${pw}" https://127.0.0.1:8443/from-nfs.txt)" = "nfs-data-456"
printf 'webdav-data-789\n' | curl -sf -u "salami:${pw}" -T - http://127.0.0.1:8085/from-webdav.txt
test "$(stat -c '%u:%g' /srv/salami/share/from-webdav.txt)" = "1000:1000"
grep -Fxq "webdav-data-789" /mnt/qa-smb/from-webdav.txt
grep -Fxq "webdav-data-789" /mnt/qa-nfs/from-webdav.txt
curl -skf -u "salami:${pw}" -X DELETE https://127.0.0.1:8443/from-smb.txt
test ! -e /srv/salami/share/from-smb.txt
echo "PASS WEBDAV_HTTP_HTTPS_CROSS_RW"

umount /mnt/qa-nfs
umount /mnt/qa-smb
rm -f "$cred"
salami-svc disable nfs
salami-svc disable webdav
test ! -e /etc/avahi/services/salami-nfs.service
test ! -e /etc/avahi/services/salami-webdav.service
echo "PASS SHARE_SERVICES_DISABLE_CLEAN"

echo "=== [Q6] VNC 1080p headless virtual desktop & Cockpit toggle ==="
salami-svc enable vnc
test -e /etc/avahi/services/salami-vnc.service
sleep 2
systemctl is-active --quiet salami-vnc.service
ss -tln | grep -q ':5901 '
# Verify RFB 003.x banner & VncAuth offered (type 2) + X11 geometry 1920x1080
python3 - <<'PY'
import socket, struct
s = socket.create_connection(("127.0.0.1", 5901), timeout=5)
banner = s.recv(12)
assert banner.startswith(b"RFB 003."), f"bad RFB banner: {banner!r}"
s.sendall(b"RFB 003.008\n")
n = s.recv(1)[0]
assert n > 0
types = list(s.recv(n))
assert 2 in types, f"VncAuth (2) missing from security types: {types}"
s.close()
print("PASS VNC_RFB_VNCAUTH", banner.decode().strip(), types)
PY
# Verify Xtigervnc command line carries 1920x1080
ps -eo args= | grep -F 'Xtigervnc' | grep -q -- '-geometry 1920x1080'
salami-svc disable vnc
test ! -e /etc/avahi/services/salami-vnc.service

salami-svc enable cockpit
sleep 1
ss -tln | grep -q ':9090 '
salami-svc disable cockpit
echo "PASS VNC_AND_COCKPIT_TOGGLE"

echo "=== [Q7] Unified password rotation & custom hostname persistence ==="
new_pw="NewQaPass987654"
printf '%s\n' "$new_pw" | /usr/local/sbin/salami-passwd --stdin
salami-svc enable webdav
sleep 1
# Old password rejected, new password accepted on WebDAV & SMB
test "$(curl -s -o /dev/null -w '%{http_code}' -u "salami:${pw}" http://127.0.0.1:8085/from-nfs.txt)" = "401"
test "$(curl -sf -u "salami:${new_pw}" http://127.0.0.1:8085/from-nfs.txt)" = "nfs-data-456"
if smbclient //127.0.0.1/share -U "salami%${pw}" -c 'ls' >/dev/null 2>&1; then
    echo "ERROR: Old SMB password still accepted!" >&2
    exit 1
fi
smbclient //127.0.0.1/share -U "salami%${new_pw}" -c 'ls' >/dev/null
salami-svc disable webdav

/usr/local/sbin/salami-hostname my-test-node
test "$(cat /etc/salami/hostname)" = "my-test-node"
test "$(cat /etc/hostname)" = "my-test-node"
openssl x509 -in /etc/salami/webdav/cert.pem -noout -ext subjectAltName | grep -q "DNS:my-test-node.local"
echo "PASS PASSWD_AND_HOSTNAME_PERSIST"

# Clean QA files
rm -f /srv/salami/share/from-nfs.txt /srv/salami/share/from-webdav.txt
echo "SALAMI_UNIFIED_NETSUITE_QEMU_PASS"
