#!/usr/bin/env bash
# Install Salami network, sharing, VNC, discovery, and server configs into a target rootfs.
# Safe both for offline chroot image builds (scripts/build-rootfs.sh) and in-place live deployment (target=/).
set -euo pipefail

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
target=$(realpath -e "${1:?target rootfs directory (e.g. / or \$work/rootfs)}")
cfg=$project/config/salami-net-suite
bin=$project/scripts/salami-net-suite

[[ $EUID == 0 ]] || { echo "Run as root." >&2; exit 1; }
[[ -d $target/etc && -d $target/usr ]] || { echo "Invalid target rootfs: $target" >&2; exit 1; }

install -d -m 0755 \
    "$target/etc/salami/webdav" \
    "$target/etc/exports.d" \
    "$target/etc/avahi/services" \
    "$target/etc/apparmor.d/local" \
    "$target/etc/systemd/system/cockpit.socket.d" \
    "$target/etc/systemd/zram-generator.conf.d" \
    "$target/usr/share/salami-net-suite/avahi" \
    "$target/usr/local/lib/salami-net-suite" \
    "$target/usr/local/sbin"
install -d -m 0750 "$target/etc/salami/secrets"

# Config files
install -m 0644 "$cfg/smb.conf" "$target/etc/samba/smb.conf"
install -m 0644 "$cfg/exports-salami.conf" "$target/usr/share/salami-net-suite/exports-salami.conf"
install -m 0644 "$cfg/webdav-apache.conf" "$target/etc/salami/webdav/apache2.conf"
install -m 0644 "$cfg/avahi-daemon-salami.conf" "$target/etc/avahi/avahi-daemon.conf"
install -m 0644 "$cfg/salami-net-guard.nft" "$target/etc/salami/net-guard.nft"
install -m 0644 "$cfg/cockpit-salami.conf" "$target/etc/systemd/system/cockpit.socket.d/90-salami.conf"
install -m 0644 "$project/config/phosh-server/zram.conf" "$target/etc/systemd/zram-generator.conf.d/90-salami.conf"
install -m 0644 "$cfg/apparmor-smbd.local" "$target/etc/apparmor.d/local/usr.sbin.smbd"

# Avahi service templates
for f in "$cfg"/avahi-services/*.service; do
    install -m 0644 "$f" "$target/usr/share/salami-net-suite/avahi/"
done

# systemd units
for u in salami-webdav.service salami-vnc.service salami-node-identity.service salami-wsdd.service salami-net-guard.service; do
    install -m 0644 "$cfg/$u" "$target/etc/systemd/system/$u"
done

# Runtime helpers
for h in vnc-xstartup vnc-start.sh salami-node-identity.sh salami-wsdd.sh; do
    install -m 0755 "$cfg/$h" "$target/usr/local/lib/salami-net-suite/$h"
done

# Admin CLI tools
for cli in salami-svc salami-passwd salami-hostname salami-net-init.sh; do
    install -m 0755 "$bin/$cli" "$target/usr/local/sbin/$cli"
done

# Ensure default symlinks/states in offline rootfs builds
if [[ $target != "/" ]]; then
    systemctl --root="$target" enable salami-node-identity.service salami-net-guard.service apparmor.service avahi-daemon.service smbd.service salami-wsdd.service
    for u in nmbd.service nfs-server.service rpcbind.service rpcbind.socket salami-webdav.service salami-vnc.service cockpit.socket apache2.service nfs-ganesha.service; do
        systemctl --root="$target" disable "$u" 2>/dev/null || true
        rm -f "$target/etc/systemd/system/multi-user.target.wants/$u" \
              "$target/etc/systemd/system/sockets.target.wants/$u" \
              "$target/etc/systemd/system/sysinit.target.wants/$u"
    done
    systemctl --root="$target" mask apache2.service 2>/dev/null || true
    ln -sf /usr/share/salami-net-suite/avahi/salami-ssh.service "$target/etc/avahi/services/salami-ssh.service"
    ln -sf /usr/share/salami-net-suite/avahi/salami-smb.service "$target/etc/avahi/services/salami-smb.service"
    rm -f "$target/etc/avahi/services/salami-nfs.service" "$target/etc/avahi/services/salami-webdav.service" "$target/etc/avahi/services/salami-vnc.service"
    # Pre-seed /etc/exports.d with standard UID/GID 1000 (salami-net-init.sh refreshes if different)
    sed -e 's/@SALAMI_UID@/1000/g' -e 's/@SALAMI_GID@/1000/g' \
        "$cfg/exports-salami.conf" > "$target/etc/exports.d/salami-share.exports"
    chmod 0644 "$target/etc/exports.d/salami-share.exports"
    if [[ -f $target/etc/nsswitch.conf ]] && ! grep -q 'mdns4_minimal' "$target/etc/nsswitch.conf"; then
        sed -i 's/^hosts:\(.*\) dns/hosts:\1 mdns4_minimal [NOTFOUND=return] dns/' "$target/etc/nsswitch.conf"
    fi
fi
echo "Staged Salami net-suite into $target"
