#!/usr/bin/env bash
# Exercise the packaged zfw engine away from any production network or maps.
set -Eeuo pipefail
target=${1:-middleware}
[[ $target = middleware || $target = mediaservers ]]
[[ $(id -u) = 0 && $(hostname -s) = "$target" ]]
exec unshare --mount --propagation private --net bash -Eeuo pipefail -c '
[[ $(readlink /proc/self/ns/net) != $(readlink /proc/1/ns/net) ]]
[[ $(readlink /proc/self/ns/mnt) != $(readlink /proc/1/ns/mnt) ]]
mount -t bpf -o nosuid,nodev,noexec bpf /sys/fs/bpf
mount -t tmpfs -o mode=0700,nosuid,nodev,noexec,size=16M tmpfs /opt/openziti/etc
mount -t tmpfs -o mode=1777,nosuid,nodev,noexec,size=16M tmpfs /tmp
[[ $(stat -fc %T /sys/fs/bpf) = bpf_fs && -z $(ls -A /sys/fs/bpf) ]]
[[ $(stat -fc %T /opt/openziti/etc) = tmpfs && -z $(ls -A /opt/openziti/etc) ]]
ip link set lo up
ip link add eth0 type veth peer name probepeer
ip address add 198.18.0.1/30 dev eth0
ip link set eth0 up
unshare --net sleep 175 &
peer=$!
trap "kill $peer 2>/dev/null || :" EXIT
for ((j=0;j<20;j++)); do
 [[ $(readlink /proc/$peer/ns/net) != $(readlink /proc/self/ns/net) ]] && break
 sleep .05
done
[[ $(readlink /proc/$peer/ns/net) != $(readlink /proc/self/ns/net) ]]
ip link set probepeer netns "$peer"
nsenter -t "$peer" -n -- ip link set lo up
nsenter -t "$peer" -n -- ip address add 198.18.0.2/30 dev probepeer
nsenter -t "$peer" -n -- ip link set probepeer up
python3 -m http.server 18765 --bind 198.18.0.1 >/dev/null 2>&1 &
web=$!
trap "kill $peer $web 2>/dev/null || :" EXIT
for ((j=0;j<20;j++)); do
 nsenter -t "$peer" -n -- curl --noproxy "*" -fSs --max-time 1 -o /dev/null http://198.18.0.1:18765/ 2>/dev/null && break
 sleep .05
done
nsenter -t "$peer" -n -- curl --noproxy "*" -fsS --max-time 2 -o /dev/null http://198.18.0.1:18765/
trace=$(mktemp -d /run/zfw-probe-trace.XXXXXXXX)
trap "kill $peer $web 2>/dev/null || :; rm -rf -- $trace" EXIT
rc=0
start=$(date +%s)
if command -v strace >/dev/null; then
 timeout -k 3s 150s strace -ff -tt -T -s 128 -o "$trace/sys" -e trace=bpf,sendto,sendmsg,recvmsg,recvfrom,connect,bind,execve,exit_group,wait4,ioctl /usr/sbin/zfw --init-tc eth0 >/dev/null || rc=$?
 for f in "$trace"/sys.*; do
  printf "trace endpoint (last 12 calls)\n"
  tail -12 "$f"
 done
else
 timeout -k 3s 150s /usr/sbin/zfw --init-tc eth0 >/dev/null || rc=$?
fi
printf "ZLAN_LOADER_SECONDS %s\n" "$(( $(date +%s) - start ))"
if [[ $rc != 0 ]]; then
  printf "ZLAN_ISOLATED_ATTACH_EXIT %s\n" "$rc"; exit "$rc"
fi
[[ -n $(tc filter show dev eth0 ingress) ]]
if nsenter -t "$peer" -n -- curl --noproxy "*" -fsS --max-time 2 -o /dev/null http://198.18.0.1:18765/ 2>/dev/null; then
 printf "ZLAN_ISOLATED_ATTACH_PASSED_CONNECTION\n"
else
 printf "ZLAN_ISOLATED_ATTACH_BLOCKED_CONNECTION\n"
fi
# Acceptance test for staged maps only, in the isolated peer subnet and test port.
/usr/sbin/zfw -I -c 198.18.0.1 -m 32 -o 198.18.0.2 -n 32 -l 18765 -h 18765 -t 0 -p tcp -N eth0 >/dev/null
nsenter -t "$peer" -n -- curl --noproxy "*" -fsS --max-time 2 -o /dev/null http://198.18.0.1:18765/
printf "ZLAN_ISOLATED_ALLOW_VERIFIED\n"
'
