#!/usr/bin/env bash
# Register the new Middleware identity without attaching a production firewall.
# The input is a unique enrollment JWT file, passed on stdin over protected IPC.
set -Eeuo pipefail
export LC_ALL=C
umask 077
[[ $(id -u) = 0 && $(hostname -s) = middleware ]]
ip -4 -o addr show dev eth0 | grep -Eq ' 192\.168\.5\.148/'
[[ $(df -B1 --output=avail / | tail -1) -ge 21474836480 ]]
[[ -z $(ss -Hln '( sport = :18443 or sport = :8081 )') ]]
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
for service in zlan-router ziti-firewall; do ! systemctl is-active --quiet "$service"; done
base=/opt/openziti/zlan
setup=$base/zlan-firewall-setup.sh
conf=$base/etc/config.yml
[[ ! -e $base/certs/edge-router-client.cert.pem && ! -e $base/certs/edge-router.key.pem ]]
if [[ -e $conf ]]; then
  [[ ${1:-} =~ ^[0-9a-f]{64}$ && $(sha256sum "$conf" | cut -d ' ' -f1) = "$1" && $(stat -c %a "$conf") = 600 ]]
  ! grep -q 'binding: tunnel' "$conf"
fi
[[ $(sha256sum "$setup" | cut -d ' ' -f1) = e2006c71047533330919f521ccded9fcfa1fec2f116a0117f916c61228bf4501 ]]
[[ ! -e /etc/systemd/system/zlan-router.service.d/10-discovery-staging.conf ]]
work=$(mktemp -d /run/zlan-register.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
install -m 0600 /dev/stdin "$work/jwt"
# Extract digest-pinned official config functions, not the setup entrypoint.
# No log initializer, DNS, sysctl, dependency service, or firewall call.
awk 'NR>=271 && NR<=423' "$setup" > "$work/vendor-config-functions.bash"
source "$work/vendor-config-functions.bash"
log_info() { :; }
log_error() { printf 'Vendor config helper error\n' >&2; }
CONFIG_DIR=$base/etc
CERTS_DIR=$base/certs
CONFIG_FILE=$conf
material=$(<"$work/jwt")
[[ $material =~ ^eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$ ]]
parse_jwt "$material"
unset material
[[ $CONTROLLER_ENDPOINT =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]+\.(netfoundry\.pub|netfoundry\.io|cloudziti\.io)$ ]]
[[ $CONTROLLER_PORT =~ ^[0-9]{1,5}$ ]]
write_config 192.168.5.148 eth0 192.168.5.148 18443 192.168.5.148 18443
cd "$base"
if ! /opt/openziti/zlan/bin/zlan router enroll "$conf" --jwt "$work/jwt" >"$work/enroll.log" 2>&1; then
  python3 - "$work/enroll.log" <<'PY'
import pathlib,re,sys
s=pathlib.Path(sys.argv[1]).read_text(errors='replace').lower()
for label,pattern in {'panic':'panic:', 'parse':'yaml|unmarshal|no edge',
    'pinning':'certificate|tls|x509', 'transport':'timeout|connection refused|no such host',
    'expired':'expir', 'denied':'401|403|not authorized', 'missing-listener':'edge listener|advertise'}.items():
    if re.search(pattern,s): print('ZLAN_ENROLL_CLASS',label)
PY
  exit 26
fi
rm -f "$work/jwt"
[[ -s $base/certs/edge-router-client.cert.pem && -s $base/certs/edge-router-server.cert.pem ]]
# The first run has no edge listener and no tunnel or tproxy listener. The
# zLAN control binding remains, but Linux denies it the privileges to attach.
python3 - "$conf" <<'PY'
import pathlib,re,sys
p=pathlib.Path(sys.argv[1]); s=p.read_text()
assert s.count('  - binding: tunnel\n')==1
start=s.index('  - binding: tunnel\n'); stop=s.index('\nweb:\n',start)
assert '  - binding: edge\n' in s[start:stop]
p.write_text(s[:start]+s[stop:]); p.chmod(0o600)
PY
install -d -m 0755 /etc/systemd/system/zlan-router.service.d
cat > /etc/systemd/system/zlan-router.service.d/10-discovery-staging.conf <<'DROPIN'
[Service]
CapabilityBoundingSet=~CAP_NET_ADMIN CAP_NET_RAW CAP_SYS_ADMIN CAP_BPF CAP_PERFMON
NoNewPrivileges=yes
DROPIN
systemctl daemon-reload
systemctl start zlan-router.service
systemctl is-active --quiet zlan-router.service
! systemctl is-active --quiet ziti-firewall.service
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
printf 'ZLAN_REGISTRATION_ONLY_RUNNING\n'
