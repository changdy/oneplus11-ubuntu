#!/usr/bin/env bash
set -euo pipefail

build=$(realpath -e -- "${1:?standard Phosh build directory}")
out=$(realpath -m -- "${2:?new package verification directory}")
repo=$(cd -- "$(dirname -- "$0")/../../.." && pwd)
mkdir -- "$out"

obj=$build/work/kernel-build
packaging=$build/work/kernel-package
release=$(<"$obj/include/config/kernel.release")
deb=$packaging/linux-image-$release.deb
(cd "$packaging" && sha256sum --check --strict --quiet SHA256SUMS)
dpkg-deb -f "$deb" Package Version Architecture
test "$(dpkg-deb -f "$deb" Architecture)" = arm64
dpkg-deb -x "$deb" "$out/package"
cmp "$packaging/kernel.config" "$obj/.config"
cmp "$out/package/boot/config-$release" "$obj/.config"
grep '^CONFIG_' "$repo/config/docker-netfilter.config" > "$out/expected-config.txt"
grep -Fxf "$out/expected-config.txt" "$obj/.config" | sort > "$out/resolved-config.txt"
diff -u <(sort "$out/expected-config.txt") "$out/resolved-config.txt"

depmod -b "$out/package" "$release"
modules=(bridge br_netfilter veth nf_conntrack nf_conntrack_netlink nf_nat nf_tables
    nft_ct nft_chain_nat nft_nat nft_masq nft_fib nft_fib_ipv4 nft_fib_ipv6 nft_compat
    x_tables xt_addrtype xt_conntrack xt_nat xt_MASQUERADE)
for module in "${modules[@]}"; do
    path=$(modinfo -b "$out/package" -k "$release" -F filename "$module")
    version=$(modinfo -F vermagic "$path")
    [[ $version == "$release "* ]]
    (cd "$out/package" && sha256sum "${path#"$out/package/"}")
done > "$out/module-sha256.txt"
for module in nf_tables nft_chain_nat nft_nat nft_masq nft_fib_ipv4 nft_fib_ipv6 nft_compat xt_nat xt_MASQUERADE; do
    modprobe --config /dev/null --show-depends -d "$out/package" -S "$release" "$module"
done > "$out/dependencies.txt"
sha256sum "$deb" "$packaging/boot.img" "$obj/.config" | tee "$out/artifact-sha256.txt"
cat "$out/module-sha256.txt"
