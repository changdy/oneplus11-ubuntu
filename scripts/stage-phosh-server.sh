#!/usr/bin/env bash
# Configure a freshly bootstrapped Phosh image, never the running host.
set -euo pipefail
project=$(cd "$(dirname "$0")/.." && pwd)
work=$(realpath -e "${1:?Phosh build work directory}")
root=$(realpath -e "$work/rootfs")
[[ $EUID == 0 && $root == "$work/rootfs" && -f $root/etc/salami-phosh-release ]]
grep -Fxq VERSION_CODENAME=resolute "$root/etc/os-release"
[[ $(chroot "$root" dpkg --print-architecture) == arm64 ]]
release=$(<"$work/kernel-build/include/config/kernel.release")
[[ $release == 7.3.5-salami-phosh*-server && -d $root/usr/lib/modules/$release ]]
config=$project/config/phosh-server
mapfile -t packages < <(awk '!/^#/ && NF {print $1}' "$project/config/phosh-server-packages.txt")
chroot "$root" dpkg-query -W -f '${db:Status-Status}\t${Package}\t${Version}\n' "${packages[@]}" |
    awk -F '\t' '$1 != "installed" {exit 1} {print $2 "\t" $3}' > "$work/delivery/server-packages.tsv"

# No shared passwords, peers, tunnels or routes in the image. Enable sharing
# only after the owner provisions a Samba account and selects an interface.
chroot "$root" install -d -o salami -g salami -m 0700 /srv/salami
install -m 0644 "$config/smb.conf" "$root/etc/samba/smb.conf"
chroot "$root" testparm -s /etc/samba/smb.conf >/dev/null
systemctl --root="$root" disable smbd.service nmbd.service
install -Dm 0644 "$config/cockpit-local.conf" "$root/etc/systemd/system/cockpit.socket.d/90-salami.conf"
install -Dm 0644 "$config/zram.conf" "$root/etc/systemd/zram-generator.conf.d/90-salami.conf"
systemctl --root="$root" enable docker.service containerd.service cockpit.socket
for module in cifs nls_utf8 wireguard zram overlay br_netfilter veth nf_nat nf_tables; do
    modprobe -d "$root" -S "$release" --show-depends "$module" >/dev/null
done
(cd "$project" && sha256sum scripts/stage-phosh-server.sh config/phosh-server/*.conf) > "$work/delivery/server-inputs.sha256"
