#!/bin/sh
set -eu

# Only in the collector's network namespace. Keep the native DNS answer for
# ICMP, 9898, 8120 and other callers. No resolver override or application hook.
install_rules() {
    nft -f - <<'NFT'
add table ip kuma_media
delete table ip kuma_media
table ip kuma_media {
    map issuer {
        type ipv4_addr : ipv4_addr
        flags timeout
    }
    chain select_port {
        type nat hook output priority dstnat; policy accept;
        ip daddr 192.168.2.205 tcp dport { 3000, 8096, 8181, 32400 } counter dnat to ip daddr map @issuer
    }
    chain guard {
        type filter hook output priority filter; policy accept;
        ip daddr 192.168.2.205 tcp dport { 3000, 8096, 8181, 32400 } counter reject with tcp reset
        ip daddr 100.81.32.0/20 tcp dport { 3000, 8096, 8181, 32400 } counter accept
        ip daddr 100.81.32.0/20 counter drop
    }
}
NFT
}

# Require one exact, positive, in-pool A record. Replace atomically; a lost
# query clears the map, and even a killed updater cannot leave a stale entry.
refresh() {
    entry=$(awk '
        NF { rows++ }
        NF == 5 && $1 == "mediaservers.lan." && $2 ~ /^[0-9]+$/ && $2 > 0 &&
        $3 == "IN" && $4 == "A" && $5 ~ /^100\.81\.(3[2-9]|4[0-7])\.[0-9]{1,3}$/ {
            split($5, a, ".")
            if (a[4]+0 < 256) { addr=$5; ttl=($2>5 ? 5 : $2) }
        }
        END { if (rows==1 && addr) printf "add element ip kuma_media issuer { 192.168.2.205 timeout %ds : %s }", ttl, addr }
    ')
    printf '%s\n' 'flush map ip kuma_media issuer' "$entry" | nft -f -
}

if [ "${1:-}" = run ]; then
    install_rules
    # Docker removes the bridge veth if Kuma restarts independently. Exit so
    # the restart policy rejoins the current namespace, not the detached one.
    while [ -e /sys/class/net/eth0 ]; do
        dig @198.18.121.1 -p 1053 mediaservers.lan. A +time=1 +tries=1 \
            +nocookie +ignore +notcp +noall +answer | refresh
        sleep 2
    done
fi
