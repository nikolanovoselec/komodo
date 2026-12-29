#!/bin/sh
# Run as root in an empty, disposable network namespace, never on the collector.
set -eu
cd "$(dirname "$0")/../middleware/uptime_kuma/network"
test "$(ls /sys/class/net | xargs)" = lo
ip link set lo up
ip addr add 192.168.2.205/32 dev lo
ip addr add 100.81.32.1/32 dev lo
ip addr add 100.81.47.254/32 dev lo
. ./steer.sh
install_rules
install_rules
answer() { printf 'mediaservers.lan. %s IN A %s\n' "$1" "$2"; }
probe() {
    python3 - "$1" <<'PY'
import socket,sys
for port in (3000,8096,8181,32400,9898,8120,8095):
    expected=sys.argv[1] if port in (3000,8096,8181,32400) else '192.168.2.205'
    with socket.socket() as listener:
        listener.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
        listener.bind(('0.0.0.0', port))
        listener.listen()
        try: client=socket.create_connection(('192.168.2.205',port),timeout=.4)
        except OSError:
            assert expected=='blocked', (expected,port)
            continue
        with client, listener.accept()[0] as peer:
            assert peer.getsockname()==(expected,port),(expected,peer.getsockname())
PY
}
probe blocked
answer 5 100.81.32.1 | refresh
probe 100.81.32.1
answer 5 100.81.47.254 | refresh
probe 100.81.47.254
for addr in 100.81.48.0 192.168.2.205 100.81.31.255; do
    answer 5 "$addr" | refresh
    probe blocked
done
{ answer 5 100.81.32.1; answer 5 100.81.32.2; } | refresh
probe blocked
answer 1 100.81.32.1 | refresh
probe 100.81.32.1
sleep 2
probe blocked
answer 5 100.81.32.1 | refresh
refresh </dev/null
probe blocked
ping -c1 -W1 192.168.2.205 >/dev/null
echo 'PASS: protected TCP, rotation, rejection, TTL, native TCP and ICMP'
