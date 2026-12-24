#!/usr/bin/env bash
# Finalize AppArmor in the offline ARM64 root before archiving it.
set -euo pipefail
project=$(cd "$(dirname "$0")/.." && pwd)
work=$(realpath -e "${1:?Phosh build work directory}")
root=$(realpath -e "$work/rootfs")
[[ $EUID == 0 && $root == "$work/rootfs" && -f $root/etc/salami-phosh-release ]]
while IFS= read -r setting; do
    [[ $setting == CONFIG_*=* ]] || continue
    grep -Fxq "$setting" "$work/kernel-package/kernel.config" || {
        echo "Missing AppArmor kernel setting: $setting" >&2
        exit 1
    }
done < "$project/config/phosh-apparmor.config"

chroot "$root" dpkg-query -W -f '${db:Status-Status}\t${Package}\t${Version}\t${Architecture}\n' apparmor libapparmor1 |
    awk -F '\t' '$1 != "installed" || $4 != "arm64" {exit 1}
        {print $2 "\t" $3 "\t" $4} END {if (NR != 2) exit 1}' > "$work/delivery/apparmor-packages.tsv"
systemctl --root="$root" enable apparmor.service
systemctl --root="$root" is-enabled --quiet apparmor.service
install -Dm755 "$project/scripts/verify-apparmor.sh" "$root/usr/lib/salami/verify-apparmor"
(
    cd "$root"
    tools=(usr/bin/aa-enabled usr/bin/aa-exec usr/sbin/aa-status usr/sbin/apparmor_parser
           usr/lib/apparmor/apparmor.systemd usr/lib/salami/verify-apparmor)
    for tool in "${tools[@]}"; do test -x "$tool"; done
    # Require at least one top-level profile, not just tunables and abstractions.
    find etc/apparmor.d -maxdepth 1 -type f -size +0c -print -quit | grep -q .
    sha256sum "${tools[@]}" usr/lib/systemd/system/apparmor.service
    find etc/apparmor.d -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum
) > "$work/delivery/apparmor-files.sha256"
