#!/bin/bash
# Run install through Komodo on the two demo hosts only. Native selective
# routing stays active independently of the optional isolated A/B/C client.
set -euo pipefail
umask 077
host=$(hostname -s)
if [[ ${1:-} == plan ]]; then host=${2:-}; fi
case $host in
 docker-vii) addr=192.168.9.212; gw=192.168.9.167; normal=192.168.9.1; peer=docker-viii; enrolled=docker-v;;
 docker-viii) addr=192.168.11.202; gw=192.168.11.142; normal=192.168.11.1; peer=docker-vii; enrolled=docker-i;;
 *) exit 61;;
esac
pool=100.96.0.0/16
resolver(){ printf '[Resolve]\nDNS=%s\nDomains=~%s.lan ~%s.lan\n' "$gw" "$enrolled" "$peer"; }
routeconf(){ printf '[Route]\nDestination=%s\nGateway=%s\n' "$pool" "$gw"; }
backend(){
 cat <<UNIT
[Unit]
Description=Agentless demo TCP $1 via local hosting gateway only
After=network-online.target docker.service
Wants=network-online.target
StartLimitIntervalSec=0
[Service]
User=nobody
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
Restart=on-failure
RestartSec=5
ExecStart=/usr/bin/socat TCP4-LISTEN:$1,bind=$addr,reuseaddr,fork,range=$gw/32 TCP4:127.0.0.1:$2
[Install]
WantedBy=multi-user.target
UNIT
}
if [[ ${1:-} == plan ]]; then resolver; routeconf; backend 18081 18080; backend 15201 5201; exit; fi
[[ $(id -u) == 0 ]]
ip -o -4 a show eth0 | grep -Fq " $addr/24 "
if [[ ${1:-} == install ]]; then
  rd=/etc/systemd/resolved.conf.d
  nd=/etc/systemd/network/10-netplan-eth0.network.d
  unit=/etc/systemd/system/seg8-back
  cli=/usr/local/sbin/seg8
  [[ -f /run/systemd/network/10-netplan-eth0.network && -x /usr/bin/socat ]]
  systemctl is-active --quiet systemd-resolved
  ip route show default dev eth0 | grep -Fq "default via $normal "
  [[ ! -e $cli && ! -e $rd/80-seg8.conf && ! -e $nd/80-seg8.conf ]]
  [[ ! -e $unit-18081.service && ! -e $unit-15201.service ]]
  [[ -z $(ip route show "$pool") && -z $(ss -Hlnpt '( sport = :18081 or sport = :15201 )') ]]
  [[ $(curl --noproxy '*' -fsS --max-time 3 http://127.0.0.1:18080/) == "$host" ]]
  [[ $(dig +short +time=2 +tries=1 "@$gw" "$enrolled.lan" A) == 100.96.* ]]
  install -m 0755 "$0" "$cli"
  install -d -m 0755 "$rd" "$nd"
  backend 18081 18080 > "$unit-18081.service"
  backend 15201 5201 > "$unit-15201.service"
  routeconf > "$nd/80-seg8.conf"
  resolver > "$rd/80-seg8.conf"
  chmod 0644 "$unit-18081.service" "$unit-15201.service" "$nd/80-seg8.conf" "$rd/80-seg8.conf"
  systemd-analyze verify "$unit-18081.service" "$unit-15201.service"
  systemctl daemon-reload
  systemctl enable --now seg8-back-18081.service seg8-back-15201.service
  # Do not bounce eth0 or renew the management lease during installation.
  ip route add "$pool" via "$gw" dev eth0 proto static
  systemctl reload systemd-resolved
  resolvectl flush-caches
  echo SEG8_INSTALLED
  exit 0
fi
d=/opt/seg8-test
cl=s8client; rt=s8router; br=s8br
net=198.18.84
x(){ ip netns exec "$cl" "$@"; }
y(){ ip netns exec "$rt" "$@"; }
fw(){
 iptables -w 4 "$1" DOCKER-USER -i "$br" -o eth0 -s "$net.10/32" -d "$2" -p "$3" -m multiport --dports "$4" -j ACCEPT
}
back(){ iptables -w 4 "$1" DOCKER-USER -i eth0 -o "$br" -d "$net.10/32" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT; }
snat(){ iptables -w 4 -t nat "$1" POSTROUTING -s "$net.10/32" -o eth0 -j SNAT --to-source "$addr"; }
rules(){
 fw "$1" "$pool" tcp 22,80,5201
 fw "$1" "$gw" udp 53
 fw "$1" "$gw" tcp 53
 fw "$1" 192.168.5.162 udp 53
 back "$1"; snat "$1"
}
stopmode(){
 for unit in s8dhcp-client s8dhcp-server; do systemctl stop "$unit.service" 2>/dev/null || :; done
 ip link del s8c 2>/dev/null || :; ip link del s8r 2>/dev/null || :
 ip netns del "$cl" 2>/dev/null || :; ip netns del "$rt" 2>/dev/null || :
 ip -4 rule del pref 18842 iif "$br" lookup 18842 2>/dev/null || :
 ip -4 route flush table 18842 2>/dev/null || :
}
# Select a fresh isolated lease without changing the native host default.
if [[ ${1:-} =~ ^[ABC]$ && ! -e $d && -x /usr/local/sbin/seg8 ]]; then
  /usr/local/sbin/seg8 setup
fi
if [[ ${1:-} == show ]]; then
  echo "Native: $host -> $peer.lan via $gw"
  ip route show "$pool"; ip route show default
  getent ahostsv4 "$peer.lan" | awk 'NR==1 {print $1}'
  systemctl is-active seg8-back-18081 seg8-back-15201
  if [[ -e /run/netns/$cl ]]; then echo 'Isolated client:'; x ip -4 route; echo 'Isolated router:'; y ip -4 route; fi
  exit 0
fi
case ${1:-} in
 setup)
  [[ ! -e $d && ! -e /etc/netns/$cl && ! -e /run/netns/$rt && ! -e /run/netns/$cl ]]
  ! ip link show "$br" >/dev/null 2>&1 || exit 62
  [[ -z $(ip -4 route show table 18842 2>/dev/null) && -z $(ip rule show pref 18842) ]]
  [[ ! -e /var/lib/dhcpcd/s8nic.lease ]]
  [[ -z $(ip -4 route show "$net.0/24") && $(sysctl -n net.ipv4.ip_forward) == 1 ]]
  [[ $(iptables -S FORWARD | head -1) == '-P FORWARD DROP' ]]
  install -d -m 0700 "$d" /etc/netns/"$cl"
  cd "$d"; apt-get -q download dnsmasq-base >/dev/null 2>&1
  dpkg-deb -x dnsmasq-base_*.deb .; ./usr/sbin/dnsmasq --version | head -1
  printf 'hosts: dns files\n' > /etc/netns/$cl/nsswitch.conf
  touch /etc/netns/$cl/resolv.conf
  printf '%s\n' '#!/bin/sh' 'case "$reason" in BOUND|RENEW|REBIND|REBOOT) echo "$new_domain_name_servers" > /opt/seg8-test/dns ;; esac' > "$d/hook"
  chmod 700 "$d/hook"; printf 'option classless_static_routes,routers,domain_name_servers\n' > "$d/dhcpcd.conf"
  chmod 644 /etc/netns/$cl/{resolv.conf,nsswitch.conf}
  ip link add "$br" type bridge; ip addr add "$net.2/24" dev "$br"; ip link set "$br" up
  rules -I
  sysctl -qw net.ipv4.conf.s8br.send_redirects=0
  if ! systemctl is-active --quiet seg8-back-18081; then
    for spec in 18081:18080 15201:5201; do
      systemd-run --quiet --collect --unit="s8-back-${spec%:*}" -p RuntimeMaxSec=3600 -p NoNewPrivileges=yes -p User=nobody /usr/bin/socat "TCP4-LISTEN:${spec%:*},bind=$addr,reuseaddr,fork,range=$gw/32" "TCP4:127.0.0.1:${spec#*:}"
    done
  fi
  ;;
 A|B|C|missing)
  test -x "$d/usr/sbin/dnsmasq"; stopmode
  rm -f "$d/dns" "$d/leases" /var/lib/dhcpcd/s8nic.lease
  ip netns add "$cl"; ip netns add "$rt"
  for e in c r; do
    ns=$cl; if [[ $e = r ]]; then ns=$rt; fi
    ip link add "s8$e" type veth peer name s8nic netns "$ns"
    ip link set "s8$e" master "$br"; ip link set "s8$e" up
    ip -n "$ns" link set lo up; ip -n "$ns" link set s8nic up
  done
  y ip addr add "$net.1/24" dev s8nic
  y sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.send_redirects=0 net.ipv4.conf.s8nic.send_redirects=0
  x sysctl -qw net.ipv4.conf.all.accept_redirects=0 net.ipv4.conf.s8nic.accept_redirects=0
  y ip route add "$gw/32" via "$net.2"; y ip route add 192.168.5.162/32 via "$net.2"
  args=(); router=$net.1
  case $1 in
   A) args+=("--dhcp-option=121,$pool,$net.2,0.0.0.0/0,$net.1");;
   B) y ip route add "$pool" via "$net.2";;
   C) router=$net.2;;
   missing) args+=("--dhcp-option=121,$pool,$net.2");;
  esac
  ip route add table 18842 "$gw/32" dev eth0 scope link
  if [[ $1 = C ]]; then ip route add table 18842 default via "$gw" dev eth0 onlink
  else ip route add table 18842 "$pool" via "$gw" dev eth0 onlink; ip route add table 18842 default via "$normal" dev eth0 onlink; fi
  ip rule add pref 18842 iif "$br" lookup 18842
  # Server has only loopback and the isolated veth. No DHCP on the physical interface.
  systemd-run --quiet --collect --unit=s8dhcp-server -p RuntimeMaxSec=2100 /usr/sbin/ip netns exec "$rt" "$d/usr/sbin/dnsmasq" -k --conf-file=/dev/null --port=0 --interface=s8nic --bind-interfaces --dhcp-authoritative --dhcp-range="$net.10,$net.10,255.255.255.0,1h" --dhcp-option="3,$router" --dhcp-option="6,$gw" "${args[@]}" --dhcp-leasefile="$d/leases" --log-dhcp --log-facility=- --no-ping --user=root
  sleep .5
  systemd-run --quiet --collect --unit=s8dhcp-client -p RuntimeMaxSec=2100 /usr/sbin/ip netns exec "$cl" /usr/sbin/dhcpcd -B -4 -f "$d/dhcpcd.conf" -c "$d/hook" -t 18 s8nic
  for i in {1..45}; do [[ -s $d/dns ]] && break; sleep .5; done
  [[ $(cat "$d/dns") == "$gw" ]] || exit 77
  printf 'nameserver %s\noptions attempts:1 timeout:2\n' "$(cat "$d/dns")" > /etc/netns/$cl/resolv.conf
  x ip -4 route; x cat /etc/resolv.conf; y ip -4 route; ip route show table 18842
  ;;
 clean)
  [[ -d $d && ! -L $d ]]; stopmode
  systemctl stop s8-back-18081 s8-back-15201 2>/dev/null || :
  set +e; rules -D; set -e
  ip link del "$br" 2>/dev/null || :
  rm -f /etc/netns/$cl/{resolv.conf,nsswitch.conf} /var/lib/dhcpcd/s8nic.lease
  rmdir /etc/netns/$cl; rm -rf -- "$d"
  ;;
 *) exit 64;;
esac
if [[ ${1:-} =~ ^[ABC]$ ]]; then
  echo "Mode $1: $host to $peer.lan"
  x curl --noproxy '*' -4fsS --max-time 4 -w 'HTTP %{http_code} via %{remote_ip}\n' "http://$peer.lan/"
fi
printf 'S8_OK %s\n' "$1"
