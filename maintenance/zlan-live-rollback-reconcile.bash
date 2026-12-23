#!/usr/bin/env bash
# Finish a reverted Discovery canary without touching central policy.
set -Eeuo pipefail
umask 077
[[ $(hostname -s) = mediaservers && $(id -u) = 0 ]]
[[ $(< /run/zlan-live-discovery/status) = ROLLED_BACK ]]
! systemctl is-active --quiet ziti-firewall.service
! systemctl is-active --quiet zlan-live-discovery-rollback.timer
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
! ip link show dev zlan-preload0 2>/dev/null
python3 - <<'PY'
import sqlite3
p=sqlite3.connect('file:/opt/openziti/etc/ziti-firewall.db?mode=rw',uri=True,timeout=3)
p.execute('begin immediate')
try:
    mask='ifname=? and accept=1 and daddr=? and dplen=0 and saddr=? and splen=0 and low_port=1 and high_port=65535 and tproxy_port=0 and direction=0 and route=0 and diode=0 and protocol in (6,17)'
    args=('eth0','0.0.0.0','0.0.0.0')
    a=p.execute('select protocol from rules where '+mask,args).fetchall()
    assert sorted(a)==[(6,),(17,)],a
    assert p.execute('delete from rules where '+mask,args).rowcount==2
    assert 0<=p.execute('delete from interfaces where ifname=?',('zlan-preload0',)).rowcount<=1
    assert 0<=p.execute('update interfaces set tc_ingress_filter=0,tc_egress_filter=0 where ifname=?',('eth0',)).rowcount<=1
    p.commit()
except BaseException:
    p.rollback()
    raise
PY
systemctl reset-failed ziti-firewall.service || :
printf 'ZLAN_ACTION_OK\n'
