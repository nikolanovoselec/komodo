#!/bin/sh
set -eu
# Same netns as NPM. Keep the fail-closed route independent of intercept0:
# the preferred route disappears with the link, cached A records do not.
pool=100.96.42.0/24
# For a tracked helper-only rollback, never withdraw the backup unless
# the original issuer route is present. Keep the direct-LAN deny intact.
case ${1:-install} in
    rollback)
        ip -4 route show exact "$pool" | grep -Fq "$pool via 172.30.252.4 dev intercept0 "
        iptables -w -D OUTPUT -d "$pool" ! -o intercept0 -j REJECT
        ip -4 route del unreachable "$pool" metric 42760
        exit 0 ;;
    install) ;;
    *) exit 2 ;;
esac
ip -4 route replace unreachable "$pool" metric 42760
# Reject stray, more-specific routes even while the intended link is up.
iptables -w -C OUTPUT -d "$pool" ! -o intercept0 -j REJECT 2>/dev/null || \
    iptables -w -I OUTPUT -d "$pool" ! -o intercept0 -j REJECT
