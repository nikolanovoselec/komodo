#!/bin/sh
set -eu
# Only the adjacent split resolver can query the native Ziti resolver.
iptables -w -C INPUT -d 172.30.252.4 -p udp --dport 1053 ! -s 172.30.252.3 -j DROP 2>/dev/null || \
    iptables -w -I INPUT -d 172.30.252.4 -p udp --dport 1053 ! -s 172.30.252.3 -j DROP
test -s /identity/identity.json
exec ziti tunnel tproxy -i /identity/identity.json --lanIf intercept0 --resolver udp://172.30.252.4:1053 --dnsSvcIpRange 100.96.42.1/24 --dnsUnanswerable servfail --dnsUpstream udp://127.0.0.1:1054 --cli-agent=false
