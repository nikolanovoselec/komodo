#!/bin/sh
set -eu
# Runs in NPM's network namespace. NPM itself never gets NET_ADMIN.
apply() {
    ip -4 route get 172.30.252.4 | grep -q ' dev intercept0 ' || return 1
    iptables -w -C OUTPUT -p tcp -d 192.168.2.205 -m multiport --dports 3000,8095,8096,8181,32400 -j REJECT 2>/dev/null || \
        iptables -w -I OUTPUT -p tcp -d 192.168.2.205 -m multiport --dports 3000,8095,8096,8181,32400 -j REJECT
    ip -4 route replace 100.96.42.0/24 via 172.30.252.4 dev intercept0
}
apply
while sleep 30; do apply; done
