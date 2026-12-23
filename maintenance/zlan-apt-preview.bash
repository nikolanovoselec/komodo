#!/usr/bin/env bash
# Temporary signed APT simulation. Run only in the named Komodo server terminal.
# The inherited stdin is vendor APT auth.conf, never process arguments.
set -Eeuo pipefail
export LC_ALL=C
umask 077
host=${1:?expected guest hostname}
mode=${2:-preview}
[[ $mode = preview || $mode = install-disabled ]]
case "$host" in
  middleware) ip=192.168.5.148; os=ubuntu:24.04 ;;
  mediaservers) ip=192.168.2.205; os=debian:13 ;;
  *) exit 20 ;;
esac
[[ $(id -u) = 0 && $(hostname -s) = "$host" ]]
ip -4 -o addr show dev eth0 | awk -v ip="$ip" '$4~("^"ip"/"){yes=1} END{exit !yes}'
. /etc/os-release
[[ "$ID:$VERSION_ID" = "$os" ]]
[[ $(df -B1 --output=avail / | tail -1) -ge 21474836480 ]]
for p in zlan-firewall zlan-router ziti-firewall filebeat suricata isc-dhcp-server; do
  ! dpkg-query -W -f='${db:Status-Abbrev}\n' "$p" 2>/dev/null | grep -q '^ii'
done
base=$(mktemp -d /var/tmp/zlan-apt-preview.XXXXXXXX)
auth=$(mktemp /run/zlan-apt-auth.XXXXXXXX)
trap 'rm -rf -- "$base"; rm -f -- "$auth"' EXIT
chmod 0755 "$base"
mkdir -p "$base/lists/partial" "$base/cache/archives/partial" "$base/sources" "$base/preferences"
chmod 0755 "$base/lists" "$base/cache" "$base/cache/archives" "$base/sources" "$base/preferences"
chown _apt:root "$base/lists/partial" "$base/cache/archives/partial"
chmod 0700 "$base/lists/partial" "$base/cache/archives/partial"
install -m 0600 /dev/stdin "$auth"
[[ -s "$auth" ]]
# Vendor PGP key arrives over authenticated TLS from its published repository key endpoint.
python3 - "$auth" "$base/netfoundry.asc" <<'PY'
import base64, pathlib, sys, urllib.request
from urllib.parse import urlsplit
p=pathlib.Path(sys.argv[1]); a=p.read_text().splitlines()
assert a[0]=='machine netfoundry.jfrog.io/artifactory/nfpax-private-deb-stable'
a={x.split(None,1)[0]:x.split(None,1)[1] for x in a[1:]}
class SameHost(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,req,fp,code,msg,headers,url):
        if urlsplit(url).netloc != 'netfoundry.jfrog.io' or urlsplit(url).scheme!='https':
            raise ValueError('unsafe vendor redirect')
        return super().redirect_request(req,fp,code,msg,headers,url)
url='https://netfoundry.jfrog.io/artifactory/api/security/keypair/public/repositories/nfpax-private-deb-stable'
request=urllib.request.Request(url,headers={'Authorization':'Basic '+base64.b64encode((a['login']+':'+a['password']).encode()).decode()})
with urllib.request.build_opener(SameHost).open(request,timeout=12) as reply: data=reply.read(65536)
assert data.startswith(b'-----BEGIN PGP PUBLIC KEY BLOCK-----')
out=pathlib.Path(sys.argv[2]);out.write_bytes(data);out.chmod(0o644)
PY
shopt -s nullglob
for f in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do ln -s "$f" "$base/sources/$(basename "$f")"; done
cat > "$base/sources/zlan-vendor.sources" <<SRC
Types: deb
URIs: https://netfoundry.jfrog.io/artifactory/nfpax-private-deb-stable
Suites: debian stable
Components: main
Architectures: amd64
Signed-By: $base/netfoundry.asc
SRC
if [[ $host = middleware ]]; then
  fpr=121504ADE276E141AD704A75AC10378CF205C960
  curl --fail --silent --show-error --proto '=https' --max-time 15 "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$fpr" -o "$base/oisf.asc"
  got=$(gpg --batch --show-keys --with-colons "$base/oisf.asc" | awk -F: '$1=="fpr" && !n++ {print $10}')
  [[ $got = "$fpr" ]]
  chmod 0644 "$base/oisf.asc"
  cat > "$base/sources/zlan-inspection.sources" <<SRC
Types: deb
URIs: https://ppa.launchpadcontent.net/oisf/suricata-stable/ubuntu/
Suites: noble
Components: main
Architectures: amd64
Signed-By: $base/oisf.asc
SRC
else
  cat > "$base/sources/zlan-inspection.sources" <<SRC
Types: deb
URIs: https://deb.debian.org/debian/
Suites: trixie-backports
Components: main
Architectures: amd64
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
SRC
fi
cat > "$base/preferences/zlan.pref" <<PREF
Package: zlan-firewall zlan-router zfw filebeat
Pin: origin "netfoundry.jfrog.io"
Pin-Priority: 505

Package: *
Pin: origin "netfoundry.jfrog.io"
Pin-Priority: -1
PREF
cat > "$base/preview.conf" <<'CONF'
#clear APT::Update::Post-Invoke;
#clear APT::Update::Post-Invoke-Success;
#clear DPkg::Post-Invoke;
CONF
options=(-c "$base/preview.conf" -o "Dir::Etc::SourceParts=$base/sources" -o "Dir::Etc::PreferencesParts=$base/preferences" -o "Dir::Etc::Netrc=$auth" -o "Dir::State::Lists=$base/lists" -o "Dir::Cache=$base/cache" -o Acquire::Retries=0 -o Acquire::AllowInsecureRepositories=false -o APT::Update::Error-Mode=any -o "DPkg::Lock::Timeout=0")
apt-get "${options[@]}" update -qq
if [[ $host = middleware ]]; then
  want=1:8.0.9-0ubuntu0
else
  want=1:8.0.8-1~bpo13+2
fi
apt-cache "${options[@]}" policy zlan-firewall zlan-router zfw filebeat suricata
selection=(zlan-firewall=1.0.25 zlan-router=0.1.1+2.0.6-1 zfw=0.18.2 filebeat=8.19.27 "suricata=$want")
apt-get "${options[@]}" -s --no-install-recommends --no-remove install "${selection[@]}" > "$base/plan"
if grep -Eq '^Remv |^Inst [^ ]+ \[' "$base/plan"; then
  sed -n -E '/^Remv |^Inst [^ ]+ \[/p' "$base/plan"
  exit 21
fi
awk '/^Inst /{n++;print $2,$3}END{print "ZLAN_APT_SIMULATION_OK",n+0}' "$base/plan"
[[ $mode = install-disabled ]] || exit 0
mapfile -t packages < <(awk '/^Inst /{print $2}' "$base/plan" | sort)
if [[ $host = middleware ]]; then
  expected=(filebeat isa-support isc-dhcp-server libevent-2.1-7t64 libevent-pthreads-2.1-7t64 libhiredis1.1.0 libhyperscan5 libluajit-5.1-common libnet1 libnetfilter-queue1 sse3-support suricata zfw zlan-firewall zlan-router)
  [[ "${packages[*]}" = "${expected[*]}" ]]
else
  [[ $(dpkg-query -W -f='${Version}' libevent-core-2.1-7t64) = '2.1.13-stable-1~deb13u1' ]]
  expected=(filebeat isa-support isc-dhcp-server libevent-2.1-7t64 libevent-pthreads-2.1-7t64 libfdt1 libhiredis1.1.0 libhwloc15 libhyperscan5 libnet1 libnetfilter-log1 libnetfilter-queue1 libpcap0.8t64 librte-bus-pci25 librte-bus-vdev25 librte-eal25 librte-ethdev25 librte-hash25 librte-ip-frag25 librte-kvargs25 librte-log25 librte-mbuf25 librte-mempool25 librte-meter25 librte-net25 librte-net-bond25 librte-pci25 librte-rcu25 librte-ring25 librte-sched25 librte-telemetry25 libunwind8 libxdp1 libyaml-0-2 sse3-support sse4.2-support suricata zfw zlan-firewall zlan-router)
  [[ "${packages[*]}" = "${expected[*]}" ]]
fi
[[ ! -e /usr/sbin/policy-rc.d && ! -L /usr/sbin/policy-rc.d ]]
[[ ! -e /opt/openziti/zlan/etc/config.yml ]]
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
# These are new dependency services only; keep them masked persistently for the
# visibility-only deployment. Keep package install scripts from starting units.
for u in filebeat.service isc-dhcp-server.service isc-dhcp-server6.service suricata.service zlan-suricata-update.timer; do
  [[ ! -e /etc/systemd/system/$u && ! -L /etc/systemd/system/$u ]]
  ! systemctl is-active --quiet "$u"
done
apt-get "${options[@]}" -y -d --no-install-recommends --no-remove install "${selection[@]}"
# Recheck after downloading and disallow any unnoticed config change.
apt-get "${options[@]}" -s --no-install-recommends --no-remove install "${selection[@]}" > "$base/plan2"
cmp -s "$base/plan" "$base/plan2"
systemctl mask filebeat.service isc-dhcp-server.service isc-dhcp-server6.service suricata.service zlan-suricata-update.timer
cat > /usr/sbin/policy-rc.d <<'POLICY'
#!/bin/sh
# owned by Komodo zLAN install-disabled maintenance
exit 101
POLICY
chmod 0755 /usr/sbin/policy-rc.d
trap 'if grep -qx "# owned by Komodo zLAN install-disabled maintenance" /usr/sbin/policy-rc.d 2>/dev/null; then rm -f /usr/sbin/policy-rc.d; fi; rm -rf -- "$base"; rm -f -- "$auth"' EXIT
NEEDRESTART_SUSPEND=1 DEBIAN_FRONTEND=noninteractive apt-get "${options[@]}" --no-download -y --no-install-recommends --no-remove install "${selection[@]}"
systemctl disable zlan-router.service
for u in zlan-router ziti-firewall filebeat suricata isc-dhcp-server isc-dhcp-server6 zlan-suricata-update.timer; do ! systemctl is-active --quiet "$u"; done
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
dpkg-query -W -f='${Package} ${Version}\n' zlan-firewall zlan-router zfw
printf 'ZLAN_PACKAGES_INSTALLED_INACTIVE\n'
