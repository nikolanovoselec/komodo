#!/usr/bin/env bash
# Test attachment order in throwaway namespaces, not on production links.
set -Eeuo pipefail
[[ $(id -u) = 0 && $(hostname -s) = mediaservers ]]
exec unshare --mount --propagation private --net bash -Eeuo pipefail -c '
[[ $(readlink /proc/self/ns/mnt) != $(readlink /proc/1/ns/mnt) ]]
[[ $(readlink /proc/self/ns/net) != $(readlink /proc/1/ns/net) ]]
mount -t bpf -o nosuid,nodev,noexec bpf /sys/fs/bpf
mount -t tmpfs -o mode=0700,nosuid,nodev,noexec,size=16M tmpfs /opt/openziti/etc
mount -t tmpfs -o mode=1777,nosuid,nodev,noexec,size=16M tmpfs /tmp
[[ -z $(ls -A /sys/fs/bpf) && -z $(ls -A /opt/openziti/etc) ]]
ip link set lo up
ip link add zlanprep type dummy
ip link set zlanprep up
ip link add eth0 type veth peer name testpeer
ip addr add 198.18.0.1/30 dev eth0
ip link set eth0 up
unshare --net sleep 85 &
peer=$!; trap "kill $peer 2>/dev/null || :" EXIT
for i in {1..30}; do [[ $(readlink /proc/$peer/ns/net) != $(readlink /proc/self/ns/net) ]] && break; sleep .08; done
[[ $(readlink /proc/$peer/ns/net) != $(readlink /proc/self/ns/net) ]]
ip link set testpeer netns "$peer"
nsenter -t "$peer" -n -- ip link set testpeer up
nsenter -t "$peer" -n -- ip addr add 198.18.0.2/30 dev testpeer
python3 -m http.server 18765 --bind 198.18.0.1 >/dev/null 2>&1 &
srv=$!; trap "kill $peer $srv 2>/dev/null || :" EXIT
one() { nsenter -t "$peer" -n -- curl --noproxy "*" -fsS --max-time 1 -o /dev/null http://198.18.0.1:18765/; }
for i in {1..10}; do one 2>/dev/null && break; sleep .12; done
one
timeout -k 2s 20s zfw --init-tc zlanprep >/dev/null
# Match the package rules model in a test network only. The probe peer is not a live host.
for proto in tcp udp; do
 zfw -I -c 0.0.0.0 -m 0 -o 0.0.0.0 -n 0 -l 1 -h 65535 -t 0 -p "$proto" -N eth0 >/dev/null
done
one
test -z "$(tc filter show dev eth0 ingress)"
(
 for i in {1..35}; do
  if one 2>/dev/null; then echo ok; else echo fail; fi
  sleep .08
 done
) >/tmp/zlan-probe-attempts &
sampler=$!
timeout -k 2s 20s zfw --init-tc eth0 >/dev/null
[[ -n $(tc filter show dev eth0 ingress) && -n $(tc filter show dev eth0 egress) ]]
one
wait "$sampler"
read -r count failed < <(awk '\''{n++;if($0!="ok")f++}END{print n+0,f+0}'\'' /tmp/zlan-probe-attempts)
printf "ZLAN_PRELOAD_FRESH_TCP %s %s\n" "$count" "$failed"
[[ $count = 35 && $failed = 0 ]]
printf "ZLAN_PRELOAD_CANARY_OK\n"
'
