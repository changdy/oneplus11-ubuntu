#!/usr/bin/env bash
# Shared by the QEMU release checks and the temporary isolated Docker daemon.
# The caller prepares a local image, a private working directory and BusyBox.
dual_stack_transfer() {
    local bb=$1
    ip netns add wan
    ip link add uplink type veth peer name lan netns wan
    ip addr add 198.18.0.1/30 dev uplink
    ip -6 addr add fd42:11::1/64 dev uplink nodad
    ip link set uplink up
    ip -n wan link set lo up
    ip -n wan addr add 198.18.0.2/30 dev lan
    ip -n wan -6 addr add fd42:11::2/64 dev lan nodad
    ip -n wan link set lan up
    mkdir site
    echo salami-out > site/index.html
    ip netns exec wan "$bb" httpd -f -p 18081 -h "$PWD/site" &
    local httpd=$!
    cat > compose.yaml <<'COMPOSE'
services:
  web:
    image: salami-check:local
    pull_policy: never
    command: ["/bin/busybox", "sh", "-ec", "echo salami-in >/index.html; exec /bin/busybox httpd -f -p 8080 -h /"]
    ports:
      - "198.18.0.1:18080:8080"
      - "[fd42:11::1]:18080:8080"
networks:
  default:
    enable_ipv6: true
    ipam:
      config:
        - subnet: 172.30.10.0/24
        - subnet: fd42:22::/64
COMPOSE
    docker compose -p salami up -d
    docker run --rm --pull never --network salami_default salami-check:local /bin/busybox sh -ec '
        for url in http://web:8080/ http://198.18.0.2:18081/ http://[fd42:11::2]:18081/; do
            /bin/busybox wget -T 8 -qO- "$url"
        done' > responses
    printf 'salami-in\nsalami-out\nsalami-out\n' | cmp - responses
    for host in 198.18.0.1 '[fd42:11::1]'; do
        ip netns exec wan curl --noproxy '*' -gfsS --max-time 8 "http://$host:18080/" | grep -Fx salami-in
    done
    for tool in iptables-nft ip6tables-nft; do
        "$tool" -t nat -nvxL POSTROUTING | awk '$1>0 && $3=="MASQUERADE" {print; hit=1} END {exit !hit}'
        "$tool" -t nat -nvxL DOCKER | awk '$1>0 && $3=="DNAT" {print; hit=1} END {exit !hit}'
    done
    docker compose -p salami down
    kill "$httpd"
    ip netns del wan
}
