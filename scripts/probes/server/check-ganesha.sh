#!/usr/bin/env bash
# Run on the installed phone. The server and mount live only in private namespaces.
set -euo pipefail
export LC_ALL=C
[[ $EUID == 0 && $# == 0 && -f /etc/salami-userdata-build ]]
[[ $(findmnt -n -o FSTYPE -T /srv) == ext4 ]]
test ! -e /usr/sbin/policy-rc.d
work=$(mktemp -d /run/salami-nfs.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
test -z "$(ss -H -lntu '( sport = :111 or sport = :2049 )')"
timeout -k 5 170 unshare --mount --net --pid --fork --kill-child --mount-proc bash -se <<'INNER'
set -euo pipefail
trap 'echo ERROR-line-$LINENO; grep -Ei "CRIT|FATAL|MAJ" server.log | tail -5' ERR
ip link set lo up
ip link add vtest type veth peer name vpeer
ip addr add 192.0.2.1/24 dev vtest
ip link set vtest up
ip link set vpeer up
test -z "$(ip route show default)"
share=$(mktemp -d /srv/nfs-check.XXXXXXXX)
client=$(mktemp -d "$PWD/client.XXXXXXXX")
cleanup() {
    if mountpoint -q "$client"; then umount "$client" || umount -l "$client"; fi
    if [[ -n ${pid:-} ]]; then kill -TERM "$pid" 2>/dev/null || true; fi
    rm -f -- "$share/original" "$share/result"
    rmdir "$share" "$client"
}
trap cleanup EXIT
chown nobody:nogroup "$share"
chmod 0755 "$share"
dd if=/dev/urandom of="$share/original" bs=1M count=4 status=none
chmod 644 "$share/original"
cat >trial.conf <<EOF
NFS_CORE_PARAM { Enable_RQUOTA = false; Protocols = 4; }
NFSv4 { Grace_Period = 10; Lease_Lifetime = 10; }
EXPORT {
 Export_Id = 1; Path = $share; Pseudo = /share;
 Protocols = 4; Access_Type = None; Squash = Root_Squash; Anonymous_uid = 65534; Anonymous_gid = 65534;
 CLIENT { Clients = 127.0.0.1; Protocols = 4; Access_Type = RW; }
 FSAL { Name = VFS; }
}
EOF
ganesha.nfsd -F -L "$PWD/server.log" -p "$PWD/test.pid" -f "$PWD/trial.conf" >output.log 2>&1 &
pid=$!
for i in {1..30}; do
    kill -0 "$pid"
    if ss -H -lnt 'sport = :2049' | grep -q .; then break; fi
    sleep 1
done
echo isolated-server-started
timeout 40 mount -t nfs -o vers=4.1,rw,soft,timeo=30,retrans=3,retry=0 127.0.0.1:/share "$client"
findmnt -n -o FSTYPE "$client"
findmnt -n -o OPTIONS "$client" | tr ',' '\n' | grep -E '^vers=|^rw$'
cmp "$share/original" "$client/original"
echo read-4MiB-pass
dd if="$client/original" of="$client/result" bs=1M conv=fsync status=none
cmp "$share/original" "$share/result"
stat -c 'write-size=%s owner=%U' "$share/result"
test "$(stat -c %u "$share/result")" = 65534
umount "$client"
INNER
test -z "$(ss -H -lntu '( sport = :111 or sport = :2049 )')"
echo NFS_PHONE_PASS
