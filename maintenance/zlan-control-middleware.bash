#!/usr/bin/env bash
# Complete control-plane-only startup on the already enrolled Middleware VM.
set -Eeuo pipefail
umask 077
[[ $(id -u) = 0 && $(hostname -s) = middleware ]]
f=/opt/openziti/zlan/etc/config.yml
d=/etc/systemd/system/zlan-router.service.d/10-discovery-staging.conf
[[ -s /opt/openziti/zlan/certs/edge-router-client.cert.pem && -s $f && -s $d ]]
grep -qx 'CapabilityBoundingSet=~CAP_NET_ADMIN CAP_NET_RAW CAP_SYS_ADMIN CAP_BPF CAP_PERFMON' "$d"
! systemctl is-active --quiet ziti-firewall
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
[[ -z $(ss -Hln '( sport = :18443 or sport = :8081 )') ]]
[[ ${1:-} =~ ^[0-9a-f]{64}$ && $(sha256sum "$f" | cut -d ' ' -f1) = "$1" ]]
systemctl stop zlan-router
python3 - "$f" <<'PY'
import pathlib,sys
f=pathlib.Path(sys.argv[1]);s=f.read_text();assert s.count('\nlisteners:\n')==s.count('\nweb:\n')==1
listeners=s.split('\nlisteners:\n',1)[1].split('\nweb:\n',1)[0]
if '  - binding: tunnel\n' in listeners:
    i=listeners.index('  - binding: tunnel\n')
    assert '      mode: none\n' in listeners[i:] and 'address: tls:127.0.0.1:18443\n' in listeners[i:]
    s=s[:s.index('\nlisteners:\n')+len('\nlisteners:\n')+i]+s[s.index('\nweb:\n'):]
elif '  - binding: edge\n' in listeners:
    i=listeners.index('  - binding: edge\n')
    assert 'address: tls:127.0.0.1:18443\n' in listeners[i:]
    s=s[:s.index('\nlisteners:\n')+len('\nlisteners:\n')+i]+s[s.index('\nweb:\n'):]
# The vendor build accepts hosting mode without client interception. This
# staging router has no application hosting roles or services assigned.
edge='''  - binding: tunnel
    options:
      mode: host
  - binding: edge
    address: tls:127.0.0.1:18443
    options:
      advertise: 127.0.0.1:18443
      lookupApiSessionTimeout: 5s
      lookupSessionTimeout: 5s
'''
f.write_text(s.replace('\nweb:\n','\n'+edge+'\nweb:\n'));f.chmod(0o600)
PY
if ! grep -qx 'StartLimitBurst=3' "$d"; then
cat >> "$d" <<'DROPIN'
[Unit]
StartLimitIntervalSec=100
StartLimitBurst=3
DROPIN
fi
systemctl daemon-reload
systemctl reset-failed zlan-router || :
systemctl start zlan-router
printf 'ZLAN_ACTIVATE_STARTED\n'
