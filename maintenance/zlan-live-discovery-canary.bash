#!/usr/bin/env bash
# One-host zLAN Discovery commissioning. Keep the external firewall unchanged.
set -Eeuo pipefail
export LC_ALL=C
umask 077
host=${1:?}; mode=${2:?}
iface=eth0; dummy=zlan-preload0; dir=/run/zlan-live-discovery
case $host in
  mediaservers) ip=192.168.2.205 ;;
  middleware) ip=192.168.5.148 ;;
  *) exit 20 ;;
esac
[[ $(id -u) = 0 && $(hostname -s) = "$host" ]]
exec 9>/run/lock/zlan-live-discovery.lock
# Don't let an enrollment worker prevent the independent timer from rolling back.
if [[ $mode != rollback ]]; then flock -n 9; fi
rollback() {
  [[ -f $dir/owned && $(<"$dir/owned") = "$host" ]]
  systemctl stop ziti-firewall.service zfw-interface-track.service 2>/dev/null || :
  tc qdisc del dev "$iface" clsact 2>/dev/null || :
  ip link del "$dummy" 2>/dev/null || :
  if [[ -f $dir/bpf-mounted ]] && [[ $(findmnt -n -M /sys/fs/bpf -o FSTYPE) = bpf ]]; then
    # A private LXC mount created by this run only.
    umount /sys/fs/bpf || :
  fi
  printf 'ROLLED_BACK\n' > "$dir/status"
}
if [[ $mode = rollback ]]; then rollback; exit; fi
[[ $mode = activate || $mode = attach-only ]]
[[ ! -e $dir && ! -L $dir ]]
ip -4 -o addr show dev "$iface" | grep -Fq " $ip/"
[[ -z $(tc filter show dev "$iface" ingress) && -z $(tc filter show dev "$iface" egress) ]]
! tc qdisc show dev "$iface" | grep -Eq '[[:space:]](clsact|ingress)[[:space:]]'
! ip link show dev "$dummy" 2>/dev/null
! systemctl is-active --quiet ziti-firewall.service
systemctl is-active --quiet zlan-router.service
[[ -z $(ls -A /sys/fs/bpf) ]]
router=/opt/openziti/zlan
curl -fsS --max-time 4 --cacert "$router/certs/edge-router-ca-chain.cert.pem" -o /dev/null https://127.0.0.1:8081/health-checks
python3 - <<'PY'
import json,pathlib
p=json.loads(pathlib.Path('/tmp/zfw.conf').read_text()); eth=p['interfaces']['eth0']
assert eth['outbound'] and not any(eth[k] for k in ('masquerade','dns_gleaning','mirror','disable_ssh'))
PY
install -d -m 0700 "$dir"
install -m 0700 "$0" "$dir/maintenance.bash"
printf '%s\n' "$host" > "$dir/owned"
systemd-run --quiet --unit=zlan-live-discovery-rollback --on-active=8min /bin/bash "$dir/maintenance.bash" "$host" rollback
trap 'rc=$?; trap - ERR; printf "FAILED %s\n" "$rc" > "$dir/result"; rollback; exit "$rc"' ERR
if [[ $(stat -fc %T /sys/fs/bpf) != bpf_fs ]]; then
  [[ $host = mediaservers && $(systemd-detect-virt) = lxc ]]
  mount -t bpf -o nosuid,nodev,noexec bpf /sys/fs/bpf
  [[ $(findmnt -n -M /sys/fs/bpf -o FSTYPE) = bpf ]]
  touch "$dir/bpf-mounted"
fi
ip link add "$dummy" type dummy
ip link set "$dummy" up
# The dummy prepares the same pinned maps without ever handling production frames.
timeout -k 4s 150s zfw --init-tc "$dummy"
[[ -n $(tc filter show dev "$dummy" ingress) ]]
# Match the operator-approved Discovery behavior for TCP/UDP; these host-local
# allows do not change the UDM, Docker or application authentication boundaries.
for proto in tcp udp; do
  zfw -I -c 0.0.0.0 -m 0 -o 0.0.0.0 -n 0 -l 1 -h 65535 -t 0 -p "$proto" -N "$iface"
done
# Add stable return/management connectivity before attachment; keep IPv6
# filtering off and allow echo during commissioning.
zfw --icmp-echo "$iface"
zfw --fragments-allow "$iface"
[[ -z $(tc filter show dev "$iface" ingress) && -z $(tc filter show dev "$iface" egress) ]]
# Fail closed before touching the live interface if both rules did not persist.
python3 - <<'PY'
import sqlite3
p=sqlite3.connect('file:/opt/openziti/etc/ziti-firewall.db?mode=ro',uri=True)
x=p.execute('select distinct protocol from rules where accept=1 and ifname=? and dplen=0 and splen=0 and low_port=1 and high_port=65535 and direction=0 and tproxy_port=0',('eth0',)).fetchall()
assert sorted(x)==[(6,),(17,)],x
PY
printf 'RULES_PRELOADED\n' > "$dir/status"
timeout -k 4s 150s zfw --init-tc "$iface"
[[ -n $(tc filter show dev "$iface" ingress) && -n $(tc filter show dev "$iface" egress) ]]
# Keep the inert dummy up until rollback to avoid vendor state hooks on deletion.
printf 'ATTACHED\n' > "$dir/status"
if [[ $mode = attach-only ]]; then exit 0; fi
systemctl start ziti-firewall.service
systemctl is-active --quiet ziti-firewall.service
curl -fsS --max-time 4 --cacert "$router/certs/edge-router-ca-chain.cert.pem" -o /dev/null https://127.0.0.1:8081/health-checks
printf 'NATIVE_RUNNING\n' > "$dir/status"
