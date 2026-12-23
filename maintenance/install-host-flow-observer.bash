#!/usr/bin/env bash
# Install a passive observer using the pinned script delivered on stdin.
set -Eeuo pipefail
umask 077
target=${1:?}; expected=${2:?}
[[ $target = middleware || $target = mediaservers ]]
[[ $(id -u) = 0 && $(hostname -s) = "$target" && $expected =~ ^[0-9a-f]{64}$ ]]
test -e /sys/class/net/eth0/ifindex
unit=/etc/systemd/system/host-flow-observer.service
inst=/usr/local/libexec/host-flow-observer.py
[[ ! -e $unit && ! -L $unit && ! -e $inst && ! -L $inst && ! -e /var/lib/host-flow-observer ]]
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
x=$(mktemp -d /run/host-flow-observer.XXXXXXXX)
trap 'rm -rf -- "$x"' EXIT
install -m 0600 /dev/stdin "$x/observer"
[[ $(sha256sum "$x/observer" | cut -d ' ' -f1) = "$expected" ]]
python3 -B -c 'import sys;compile(open(sys.argv[1]).read(),sys.argv[1],"exec")' "$x/observer"
install -d -m 0755 /usr/local/libexec
install -m 0644 "$x/observer" "$inst"
cat > "$unit" <<'UNIT'
[Unit]
Description=Passive live IP traffic counters on eth0 (no firewall attachment)
After=network-online.target
StartLimitIntervalSec=90
StartLimitBurst=3

[Service]
Type=simple
ExecStart=/usr/bin/python3 -I -B /usr/local/libexec/host-flow-observer.py
DynamicUser=yes
StateDirectory=host-flow-observer
StateDirectoryMode=0700
UMask=0077
NoNewPrivileges=yes
CapabilityBoundingSet=CAP_NET_RAW
AmbientCapabilities=CAP_NET_RAW
RestrictAddressFamilies=AF_PACKET AF_UNIX
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
RestrictSUIDSGID=yes
MemoryMax=48M
CPUQuota=20%
Restart=on-failure
RestartSec=4

[Install]
WantedBy=multi-user.target
UNIT
chmod 0644 "$unit"
if ! systemctl daemon-reload || ! systemctl enable --now host-flow-observer.service; then
 systemctl disable --now host-flow-observer.service || :
 rm -f -- "$unit" "$inst"
 systemctl daemon-reload
 exit 24
fi
systemctl is-active --quiet host-flow-observer.service
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
printf 'ZLAN_RUN_STARTED\n'
