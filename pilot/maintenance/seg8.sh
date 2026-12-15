#!/bin/bash
# Temporary, manually invoked agentless gateway test on the two approved guests only.
set -euo pipefail
umask 077
case $(hostname -s) in
 docker-vii) addr=192.168.9.212; gw=192.168.9.167; normal=192.168.9.1;;
 docker-viii) addr=192.168.11.202; gw=192.168.11.142; normal=192.168.11.1;;
 *) exit 61;;
esac
[[ $(id -u) == 0 ]]
ip -o -4 a show eth0 | grep -Fq " $addr/24 "
d=/opt/seg8-test
cl=s8client; rt=s8router; br=s8br
net=198.18.84; pool=100.96.0.0/16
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
  for spec in 18081:18080 15201:5201; do
    systemd-run --quiet --collect --unit="s8-back-${spec%:*}" -p RuntimeMaxSec=3600 -p NoNewPrivileges=yes -p User=nobody /usr/bin/socat "TCP4-LISTEN:${spec%:*},bind=$addr,reuseaddr,fork,range=$gw/32" "TCP4:127.0.0.1:${spec#*:}"
  done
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
printf 'S8_OK %s\n' "$1"
