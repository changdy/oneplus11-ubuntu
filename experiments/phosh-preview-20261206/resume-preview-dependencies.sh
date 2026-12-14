set -euo pipefail
out=$(cd -- "$(dirname -- "$0")" && pwd)
trial=$(cat "$out/linux-workdir.txt")
base=/opt/salami-build/chatty-timeout-arm64.4EiQ9BU9/root
[[ $trial == /opt/salami-build/phosh-preview.* && -d "$trial/upper" ]]
root="$trial/root"
mount -t overlay overlay -o "lowerdir=$base,upperdir=$trial/upper,workdir=$trial/work" "$root"
mount --rbind /dev "$root/dev"
mount -t proc proc "$root/proc"
for package in phoc phosh; do
    install -m 644 "$out/../gapless-20261206/""${package}_0.54.0.orig.tar.xz" \
        "$out/${package}_0.54.0-1.debian.tar.xz" "$root/tmp/preview/"
done
chroot "$root" /bin/bash -s <<'CHROOT'
set -euo pipefail
export LC_ALL=C DEBIAN_FRONTEND=noninteractive
apt_options=(-o Dir::Etc::sourcelist=/etc/apt/sources.list.d/salami-preview.sources -o Dir::Etc::sourceparts=- -o Acquire::Retries=2 -o Acquire::http::Timeout=20)
cd /tmp/preview
dpkg --configure -a
if ! apt-get "${apt_options[@]}" -y --no-download --no-install-recommends build-dep phoc=0.54.0-1 phosh=0.54.0-1; then
    apt-get "${apt_options[@]}" -y --no-install-recommends build-dep phoc=0.54.0-1 phosh=0.54.0-1
fi
apt-get "${apt_options[@]}" source phoc=0.54.0-1 phosh=0.54.0-1
apt-get "${apt_options[@]}" download phoc=0.54.0-1 phosh=0.54.0-1
touch /tmp/preview/dependencies-ready
CHROOT
