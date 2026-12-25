#!/bin/sh
# Idempotent initializer for Salami unified networking, sharing, VNC, and discovery.
set -eu

[ "$(id -u)" -eq 0 ] || { echo "Run as root." >&2; exit 1; }
user=salami
uid=$(id -u "$user")
gid=$(id -g "$user")

# 1. Shared directory (consistent ownership across SMB, NFSv4, and WebDAV)
mkdir -p /srv/salami/share /etc/salami/secrets /etc/salami/webdav /var/lib/salami-webdav /var/log/salami-webdav
chown "$user:$user" /srv/salami /srv/salami/share
chmod 0755 /srv/salami
chmod 2770 /srv/salami/share
chown root:"$user" /etc/salami/secrets
chmod 0750 /etc/salami/secrets
chown "$user:$user" /var/lib/salami-webdav /var/log/salami-webdav
chmod 0750 /var/lib/salami-webdav /var/log/salami-webdav

# 2. Parameterize NFS exports with actual salami UID/GID
sed -e "s/@SALAMI_UID@/$uid/g" -e "s/@SALAMI_GID@/$gid/g" \
    /usr/share/salami-net-suite/exports-salami.conf > /etc/exports.d/salami-share.exports
chmod 0644 /etc/exports.d/salami-share.exports

# 3. Ensure node identity (node-xxxx or custom persisted name)
/usr/local/lib/salami-net-suite/salami-node-identity.sh
host=$(cat /etc/hostname)

# 4. Generate self-signed WebDAV TLS cert if absent
if [ ! -s /etc/salami/webdav/cert.pem ] || [ ! -s /etc/salami/webdav/key.pem ]; then
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
        -subj "/CN=${host}.local" \
        -addext "subjectAltName=DNS:${host}.local,DNS:${host},DNS:localhost,IP:127.0.0.1" \
        -keyout /etc/salami/webdav/key.pem -out /etc/salami/webdav/cert.pem >/dev/null 2>&1
    chown root:"$user" /etc/salami/webdav/key.pem /etc/salami/webdav/cert.pem
    chmod 0640 /etc/salami/webdav/key.pem
    chmod 0644 /etc/salami/webdav/cert.pem
fi

# 5. Provision strong local random initial password if not yet provisioned
init_pw=/etc/salami/secrets/initial-password
if [ ! -s "$init_pw" ]; then
    pw=$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | cut -c1-16)
    umask 077
    printf '%s\n' "$pw" > "$init_pw"
    chown root:root "$init_pw"
    chmod 0600 "$init_pw"
    printf '%s\n' "$pw" | /usr/local/sbin/salami-passwd --stdin
fi

# 6. Enable NSS mDNS resolution (.local) cleanly without duplicating entries
if [ -f /etc/nsswitch.conf ] && ! grep -q 'mdns4_minimal' /etc/nsswitch.conf; then
    sed -i 's/^hosts:\(.*\) dns/hosts:\1 mdns4_minimal [NOTFOUND=return] dns/' /etc/nsswitch.conf
fi

# 7. Populate default Avahi announcements (SSH + SMB only; NFS/WebDAV/VNC off by default)
mkdir -p /etc/avahi/services
ln -sf /usr/share/salami-net-suite/avahi/salami-ssh.service /etc/avahi/services/salami-ssh.service
ln -sf /usr/share/salami-net-suite/avahi/salami-smb.service /etc/avahi/services/salami-smb.service
rm -f /etc/avahi/services/salami-nfs.service /etc/avahi/services/salami-webdav.service /etc/avahi/services/salami-vnc.service

# 8. Configure default service states (safe for offline chroot with --root or live systemd)
if [ -d /run/systemd/system ]; then
    systemctl daemon-reload
    systemctl disable --now apache2.service nfs-ganesha.service nfs-server.service rpcbind.service rpcbind.socket salami-webdav.service salami-vnc.service cockpit.socket 2>/dev/null || true
    systemctl enable --now salami-node-identity.service salami-net-guard.service apparmor.service avahi-daemon.service smbd.service salami-wsdd.service
    systemctl disable nmbd.service 2>/dev/null || true
    if systemctl is-active --quiet apparmor.service 2>/dev/null && [ -f /etc/apparmor.d/usr.sbin.smbd ]; then
        apparmor_parser -r /etc/apparmor.d/usr.sbin.smbd 2>/dev/null || true
    fi
fi
echo "Salami net-suite initialized (hostname=${host}.local)."
