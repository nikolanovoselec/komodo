#!/usr/bin/env bash
# Temporary signed APT simulation. Run only in the named Komodo server terminal.
# The inherited stdin is vendor APT auth.conf, never process arguments.
set -Eeuo pipefail
export LC_ALL=C
umask 077
host=${1:?expected guest hostname}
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
apt-get "${options[@]}" -s --no-install-recommends --no-remove install zlan-firewall=1.0.25 zlan-router=0.1.1+2.0.6-1 zfw=0.18.2 "suricata=$want" > "$base/plan"
if grep -Eq '^Remv |^Inst [^ ]+ \[' "$base/plan"; then
  sed -n -E '/^Remv |^Inst [^ ]+ \[/p' "$base/plan"
  exit 21
fi
awk '/^Inst /{n++;print $2,$3}END{print "ZLAN_APT_SIMULATION_OK",n+0}' "$base/plan"
