#!/bin/sh
set -eu

if [ "$#" -ne 1 ] || [ "$(id -u)" -ne 0 ]; then
    echo 'Usage (root): verify-netfilter.sh /absolute/path/to/nft' >&2
    exit 2
fi
nft=$(realpath -e "$1")
test -x "$nft"

# A fresh network namespace contains every test rule, including the nat chains.
unshare --net -- sh -eu -s -- "$nft" <<'SH'
nft=$1
ip link set lo up
"$nft" -f - <<'RULES'
table inet salami_verify {
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "lo" masquerade
    }
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        iifname "lo" tcp dport 32117 dnat ip to 127.0.0.1:32118
    }
    chain forward {
        type filter hook forward priority filter; policy accept;
        ct state established,related accept
    }
}
RULES
"$nft" list table inet salami_verify

iptables --version | grep -F '(nf_tables)'
ip6tables --version | grep -F '(nf_tables)'
for ipt in iptables ip6tables; do
    "$ipt" -w 5 -t nat -A PREROUTING -m addrtype --dst-type LOCAL -j RETURN
    "$ipt" -w 5 -t nat -A POSTROUTING -o lo -j MASQUERADE
    "$ipt" -w 5 -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    "$ipt" -w 5 -t nat -S
    "$ipt" -w 5 -S FORWARD
done
echo SALAMI_NETFILTER_RULES_OK
SH
