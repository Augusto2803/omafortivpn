#!/usr/bin/env bash
# Overlap detection between the tunnel's routes, local networks and Docker pools.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

check "identical /16s overlap" cidrs_overlap 172.19.0.0/16 172.19.0.0/16
check "/24 inside a /16 overlaps" cidrs_overlap 172.18.10.0/24 172.18.0.0/16
check "/16 around a /24 overlaps" cidrs_overlap 172.16.0.0/12 172.18.10.0/24
check "bare host inside a /24 overlaps" cidrs_overlap 10.0.0.15 10.0.0.0/24
check "/0 overlaps anything" cidrs_overlap 0.0.0.0/0 203.0.113.7/32
check "zero-padded octet is decimal" cidrs_overlap 10.0.0.08 10.0.0.8/32
refute "adjacent /16s do not overlap" cidrs_overlap 172.17.0.0/16 172.18.0.0/16
refute "/20 next to a /22 does not overlap" cidrs_overlap 192.168.240.0/20 192.168.200.0/22
refute "last address outside the /24" cidrs_overlap 10.0.1.0 10.0.0.0/24

DOCKER_DAEMON_JSON=$TMP/daemon.json

echo '{"default-address-pools":[{"base":"192.168.240.0/20","size":24}]}' >"$DOCKER_DAEMON_JSON"
check "configured pools are read" [ "$(docker_pools)" = 192.168.240.0/20 ]

echo '{"bip":"172.17.0.1/16"}' >"$DOCKER_DAEMON_JSON"
check "no pools configured: Docker's defaults" [ "$(docker_pools | tr '\n' ' ')" = "${DOCKER_DEFAULT_POOLS[*]} " ]

echo '{ not json' >"$DOCKER_DAEMON_JSON"
check "unparseable daemon.json: no pools claimed" [ -z "$(docker_pools)" ]

# The routing table as `ip -4 -o route show` prints it, on a tunnel that pushes
# a Docker-style /16 and a /22 next to a moved pool.
ip() {
  case "$*" in
    "-4 -o route show dev $IFNAME")
      printf '%s\n' '172.19.0.0/16 scope link' '192.168.200.0/22 scope link' \
        '10.38.0.233 proto kernel scope link src 10.212.134.4' ;;
    "-4 -o route show")
      printf '%s\n' \
        'default via 192.168.0.1 dev wlp0s20f3 proto dhcp src 192.168.0.51 metric 600' \
        '10.38.0.233 dev fortivpn0 proto kernel scope link src 10.212.134.4' \
        '172.19.0.0/16 dev fortivpn0 scope link' \
        '172.19.0.0/16 dev br-0123abcd proto kernel scope link src 172.19.0.1' \
        '192.168.200.0/22 dev fortivpn0 scope link' \
        '192.168.201.10 via 192.168.0.1 dev wlp0s20f3' \
        'unreachable 192.168.200.0/24' \
        '192.168.0.0/24 dev wlp0s20f3 proto kernel scope link src 192.168.0.51 metric 600' ;;
  esac
}

echo '{"default-address-pools":[{"base":"192.168.240.0/20","size":24}]}' >"$DOCKER_DAEMON_JSON"
got=$(route_conflicts)
check "Docker bridge on a VPN /16 is reported" grep -qx '172.19.0.0/16 172.19.0.0/16 br-0123abcd' <<<"$got"
check "only the bridge conflicts with moved pools" [ "$(wc -l <<<"$got")" -eq 1 ]

echo '{}' >"$DOCKER_DAEMON_JSON"
got=$(route_conflicts)
check "default pools collide with the VPN /16" grep -qx '172.19.0.0/16 172.18.0.0/15 docker-pool' <<<"$got"
check "default pools collide with the VPN /22" grep -qx '192.168.200.0/22 192.168.0.0/16 docker-pool' <<<"$got"
refute "routes via a gateway are ignored" grep -q '192.168.201.10' <<<"$got"
refute "the tunnel never conflicts with itself" grep -q ' fortivpn0$' <<<"$got"

notify() { :; }
refute "conflicts make the warning fail" warn_route_conflicts 2>/dev/null
echo '{"default-address-pools":[{"base":"192.168.240.0/20","size":24}]}' >"$DOCKER_DAEMON_JSON"
ip() { [[ $* == *"dev $IFNAME"* ]] && echo '172.30.5.0/24 scope link'; }
check "no overlap, no warning" warn_route_conflicts

summary
