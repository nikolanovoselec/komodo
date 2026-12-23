#!/usr/bin/env bash
# Reconcile the exact previous isolated-test records; keep Discovery configured.
set -Eeuo pipefail
export LC_ALL=C
umask 077
host=${1:?exact host required}
[[ $host = mediaservers || $host = middleware ]]
[[ $(id -u) = 0 && $(hostname -s) = "$host" ]]
systemctl is-active --quiet zlan-router
! systemctl is-active --quiet ziti-firewall
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
[[ -z $(ls -A /sys/fs/bpf) ]]
python3 - "$host" <<'PY'
import sqlite3,sys
host=sys.argv[1]
p=sqlite3.connect('file:/opt/openziti/etc/ziti-firewall.db?mode=rw',uri=True,timeout=3)
p.row_factory=sqlite3.Row
p.execute('begin immediate')
try:
    if p.execute("select count(*) from sqlite_master where name='rules'").fetchone()[0]:
        test=dict(accept=1,ifname='eth0',daddr='198.18.0.1',dplen=32,saddr='198.18.0.2',splen=32,
                  low_port=18765,high_port=18765,tproxy_port=0,direction=0,route=0,protocol=6,diode=0)
        where=' and '.join(k+'=?' for k in test)
        scenario=p.execute('select id,rule_id,service_id from rules where '+where,list(test.values())).fetchall()
        assert ((host=='mediaservers' and len(scenario)==1) or
                (host=='middleware' and len(scenario)==0))
        if scenario:
            assert not scenario[0]['rule_id'] and not scenario[0]['service_id']
            assert p.execute('delete from rules where id=? and '+where,[scenario[0]['id'],*test.values()]).rowcount==1
    state=[dict(r) for r in p.execute('select * from interfaces')]
    assert len(state)==1
    row=state[0]; pk=row.pop('id'); assert row.pop('ifname')=='eth0'
    assert row.pop('tc_ingress_filter')==row.pop('tc_egress_filter')==1
    assert all(v in (0,None) for v in row.values())
    # At this point the table entry can only be the fixture's default attachment.
    assert p.execute('delete from interfaces where id=? and ifname=?',(pk,'eth0')).rowcount==1
    p.commit()
except BaseException:
    p.rollback()
    raise
PY
if [[ $host = mediaservers ]]; then
 d=/etc/systemd/system/zlan-router.service.d/10-discovery-staging.conf
 grep -qx 'CapabilityBoundingSet=~CAP_NET_ADMIN CAP_NET_RAW CAP_SYS_ADMIN CAP_BPF CAP_PERFMON' "$d"
 grep -qx 'NoNewPrivileges=yes' "$d"
 grep -qx '      mode: host' /opt/openziti/zlan/etc/config.yml
 grep -qx '    address: tls:127.0.0.1:18443' /opt/openziti/zlan/etc/config.yml
 curl -fsS --max-time 4 --cacert /opt/openziti/zlan/certs/edge-router-ca-chain.cert.pem -o /dev/null https://127.0.0.1:8081/health-checks
 systemctl enable zlan-router.service
fi
printf 'ZLAN_RUN_CLEAN\n'
