#!/bin/sh
# Exercise IPv4, IPv6 and inet netfilter transactions in a private network namespace.
set -eu
namespace=salami-nat-$$
ip netns add "$namespace"
trap 'ip netns del "$namespace"' EXIT

ip netns exec "$namespace" nft -f - <<'NFT'
add table inet salami_test
add chain inet salami_test inbound { type filter hook input priority filter; policy accept; }
add rule inet salami_test inbound ct state established,related counter accept
add table ip salami_test
add chain ip salami_test pre { type nat hook prerouting priority dstnat; policy accept; }
add rule ip salami_test pre fib daddr type local tcp dport 18080 counter dnat to 198.18.0.2:8080
add chain ip salami_test post { type nat hook postrouting priority srcnat; policy accept; }
add rule ip salami_test post ip saddr 198.18.0.0/30 counter masquerade
add table ip6 salami_test
add chain ip6 salami_test pre { type nat hook prerouting priority dstnat; policy accept; }
add rule ip6 salami_test pre fib daddr type local tcp dport 18080 counter dnat to [fd00::2]:8080
add chain ip6 salami_test post { type nat hook postrouting priority srcnat; policy accept; }
add rule ip6 salami_test post ip6 saddr fd00::/64 counter masquerade
NFT
ip netns exec "$namespace" nft list ruleset
for command in iptables-nft ip6tables-nft; do
    case "$command" in
        iptables-nft) destination=198.18.0.2:8080 ;;
        ip6tables-nft) destination='[fd00::2]:8080' ;;
    esac
    ip netns exec "$namespace" "$command" -t nat -A PREROUTING -m addrtype --dst-type LOCAL \
        -p tcp --dport 18080 -j DNAT --to-destination "$destination"
    ip netns exec "$namespace" "$command" -t nat -A POSTROUTING -j MASQUERADE
    ip netns exec "$namespace" "$command" -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
    ip netns exec "$namespace" "$command" -t nat -S
    ip netns exec "$namespace" "$command" -S FORWARD
done
for command in iptables-legacy ip6tables-legacy; do
    if ip netns exec "$namespace" "$command" -t nat -S; then
        echo "$command: legacy NAT is available"
    else
        echo "$command: legacy NAT is unavailable"
    fi
done
echo SALAMI_NETFILTER_TRANSACTIONS_PASS
