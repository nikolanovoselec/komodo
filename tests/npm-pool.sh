#!/bin/sh
# Run from the repo root. No host interface or route changes.
set -eu
exec unshare -n -- sh -eu -c '
    ip link set lo up
    for dev in eth0 intercept0; do
        ip link add "$dev" type dummy
        ip link set "$dev" up
    done
    ip address add 172.30.252.2/29 dev intercept0
    ip address add 172.18.0.3/16 dev eth0
    ip route add default via 172.18.0.1
    # Existing route and a cached answer, as on a warm helper replacement.
    ip route add 100.96.42.0/24 via 172.30.252.4 dev intercept0
    guard=middleware/npm/pool-guard.sh
    sh "$guard"
    sh "$guard"
    sh "$guard" rollback
    if ip route show | grep -q "unreachable 100.96.42.0/24" || iptables -S OUTPUT | grep -q "100.96.42.0/24"; then
        echo "rollback did not remove the guard" >&2
        exit 1
    fi
    sh "$guard"
    ip route get 100.96.42.2 | grep -q "via 172.30.252.4 dev intercept0"
    # A more-specific misroute must not bypass the issuer either.
    ip route add 100.96.42.2/32 via 172.18.0.1
    iptables -w -C OUTPUT -d 100.96.42.0/24 ! -o intercept0 -j REJECT
    python3 -c "import socket; socket.socket(socket.AF_INET,socket.SOCK_DGRAM).sendto(b\"x\",(\"100.96.42.2\",8096))" 2>/dev/null || :
    iptables -vnxL OUTPUT | grep -Eq "^ *1 +[0-9]+ +REJECT .*100[.]96[.]42[.]0/24"
    ip route del 100.96.42.2/32
    ip link del intercept0
    if ip route get 100.96.42.2 2>/dev/null; then
        echo "cached service address escaped via the default route" >&2
        exit 1
    fi
    ip route get 192.168.5.162 | grep -q "via 172.18.0.1 dev eth0"
    ip route get 100.80.48.1 | grep -q "via 172.18.0.1 dev eth0"
    echo "issuer loss blocks the pilot pool only"
'
