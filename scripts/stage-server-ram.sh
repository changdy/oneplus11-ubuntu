#!/usr/bin/env bash
# Stage only static program files from the verified ARM64 delivery into a
# throwaway overlay. Never import its accounts, keys, machine-id or databases.
set -euo pipefail
umask 022
project=$(cd "$(dirname "$0")/.." && pwd)
art=$(realpath -e "${1:?Phosh server build}/artifacts")
payload=$(realpath -e "${2:?RAM trial upper layer}")
out=$(realpath -e "${3:?new RAM trial output}")
units=$payload/etc/systemd/system
[[ -L $units/timers.target.wants/salami-rpmh-trial-return.timer ]]
case ${4:-} in
    --split)
        [[ $payload == "$out"/payload && ! -e $units/rmtfs.service && ! -L $units/rmtfs.service ]] ;;
    '')
        [[ $payload == */rpmh-ram-pack.*/payload && $(readlink "$units/rmtfs.service") == /dev/null ]] ;;
    *) exit 2 ;;
esac
(cd "$art"; sha256sum --strict --quiet -c SHA256SUMS)
cmp "$1/work/kernel-package/kernel.config" "$art/kernel.config"
cmp "$1/work/kernel-package/boot.img" "$art/boot-phosh-usb.img"
cp "$art/server-packages.tsv" "$out/"
# Ubuntu revisions of the public Samba libraries reference revision-specific
# private symbols. Never mix either half with the installed root's version.
tar -xJf "$art/rootfs.tar.xz" -C "$payload" --wildcards \
    -T "$project/config/phosh-server/samba-ram.files" \
    ./usr/bin/{wg,wg-quick,cockpit-bridge,ping} ./usr/sbin/nft \
    './usr/lib/aarch64-linux-gnu/libnftables.so.1*' './usr/lib/aarch64-linux-gnu/libnftnl.so.11*' \
    './usr/lib/aarch64-linux-gnu/libnetfilter_conntrack.so.3*' './usr/lib/aarch64-linux-gnu/libnfnetlink.so.0*' \
    ./usr/sbin/mount.cifs ./usr/share/samba/{is-configured,update-apparmor-samba-profile} \
    ./usr/lib/systemd/system/smbd.service ./etc/pam.d/samba \
    ./etc/pam.d/cockpit ./etc/cockpit/disallowed-users \
    ./etc/systemd/system/cockpit.socket.d/90-salami.conf \
    ./usr/lib/aarch64-linux-gnu/security/pam_ssh_add.so \
    ./etc/nsswitch.conf ./usr/lib/aarch64-linux-gnu/libnss_systemd.so.2 \
    './usr/lib/systemd/system/cockpit*' ./usr/lib/systemd/system/system-cockpithttps.slice \
    ./usr/lib/tmpfiles.d/cockpit-ws.conf './usr/lib/cockpit/*' \
    './usr/share/cockpit/*' './usr/lib/python3/dist-packages/cockpit/*' \
    ./usr/lib/modules-load.d/20-zram-generator.conf ./usr/lib/systemd/system-generators/zram-generator \
    ./usr/lib/systemd/system/systemd-zram-setup@.service ./etc/systemd/zram-generator.conf.d/90-salami.conf
cmp "$payload/etc/systemd/zram-generator.conf.d/90-salami.conf" "$project/config/phosh-server/zram.conf"
cmp "$payload/etc/systemd/system/cockpit.socket.d/90-salami.conf" "$project/config/phosh-server/cockpit-local.conf"
cmp "$payload/etc/samba/smb.conf" "$project/config/phosh-server/smb.conf"
# Cockpit sockets use systemd DynamicUser groups, absent on the minimal base.
for database in passwd group; do
    grep -Eq "^$database:[[:space:]]+files systemd$" "$payload/etc/nsswitch.conf"
done
sed -i 's|path = /srv/salami$|path = /run/salami-server/share|' "$payload/etc/samba/smb.conf"
cat > "$payload/usr/lib/tmpfiles.d/salami-server.conf" <<'EOF'
d /run/salami-server 0755 root root -
d /run/salami-server/share 0700 salami salami -
d /run/samba 0755 root root -
EOF
chmod 0755 "$payload/usr/sbin/mount.cifs"
install -d -m0755 "$payload"/{etc/cockpit/ws-certs.d,var/lib/samba,var/log/samba,var/cache/samba} \
    "$units"/{containerd.service.d,docker.service.d,sockets.target.wants}
install -d -m0700 "$payload/var/lib/samba/private"
# Only the old, unpaired RAM boot needs a headless target.
if [[ ${4:-} != --split ]]; then
    ln -s /usr/lib/systemd/system/multi-user.target "$units/default.target"
    install -d -m0755 "$payload/etc/modprobe.d"
    printf 'blacklist msm\nblacklist qcom_iris\n' > "$payload/etc/modprobe.d/90-salami-server.conf"
fi
ln -s /usr/lib/systemd/system/cockpit.socket "$units/sockets.target.wants/cockpit.socket"
# Use only empty, private RAM stores. Do not start the owner's containers or
# put container overlay layers inside the read-only trial's overlay root.
printf '{}\n' > "$payload/etc/salami-server-docker.json"
cat > "$units/containerd.service.d/99-salami-server.conf" <<'UNIT'
[Unit]
ConditionPathExists=/run/salami-userdata-trial/boot-id
[Service]
ExecStart=
ExecStart=/usr/bin/containerd --root /run/salami-server/containerd
UNIT
cat > "$units/docker.service.d/99-salami-server.conf" <<'UNIT'
[Unit]
ConditionPathExists=/run/salami-userdata-trial/boot-id
[Service]
ExecStart=
ExecStart=/usr/bin/dockerd -H fd:// --containerd=/run/containerd/containerd.sock --config-file=/etc/salami-server-docker.json --data-root=/run/salami-server/docker
UNIT
if [[ ${4:-} == --split ]]; then
    sed -i s/salami-userdata-trial/salami-server-trial/ "$units"/{containerd,docker}.service.d/99-salami-server.conf
fi
