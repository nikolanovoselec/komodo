#!/usr/bin/env bash
# Enroll the Mediaservers identity and start only the isolated control plane.
# The unique JWT is supplied on stdin via the protected Komodo handoff.
set -Eeuo pipefail
export LC_ALL=C
umask 077
[[ $(id -u) = 0 && $(hostname -s) = mediaservers ]]
ip -4 -o addr show dev eth0 | grep -Eq ' 192\.168\.2\.205/'
[[ $(df -B1 --output=avail / | tail -1) -ge 21474836480 ]]
[[ -z $(ss -Hln '( sport = :18443 or sport = :8081 )' 2>/dev/null) ]]
[[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
for service in zlan-router ziti-firewall filebeat suricata isc-dhcp-server; do ! systemctl is-active --quiet "$service"; done
base=/opt/openziti/zlan
setup=$base/zlan-firewall-setup.sh
conf=$base/etc/config.yml
[[ ! -e $conf && ! -e $base/certs/edge-router.key.pem ]]
[[ $(sha256sum "$setup" | cut -d ' ' -f1) = e2006c71047533330919f521ccded9fcfa1fec2f116a0117f916c61228bf4501 ]]
[[ ! -e /etc/systemd/system/zlan-router.service.d/10-discovery-staging.conf ]]
work=$(mktemp -d /run/zlan-register-media.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
install -m 0600 /dev/stdin "$work/jwt"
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
write_config 192.168.2.205 eth0 127.0.0.1 18443 127.0.0.1 18443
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
python3 - "$conf" <<'PY'
import pathlib,sys
p=pathlib.Path(sys.argv[1]);text=p.read_text();assert text.count('  - binding: tunnel\n')==1
start=text.index('  - binding: tunnel\n'); end=text.index('  - binding: edge\n',start)
p.write_text(text[:start]+'  - binding: tunnel\n    options:\n      mode: host\n'+text[end:]);p.chmod(0o600)
PY
install -d -m 0755 /etc/systemd/system/zlan-router.service.d
cat > /etc/systemd/system/zlan-router.service.d/10-discovery-staging.conf <<'DROPIN'
[Unit]
StartLimitIntervalSec=100
StartLimitBurst=3
[Service]
CapabilityBoundingSet=~CAP_NET_ADMIN CAP_NET_RAW CAP_SYS_ADMIN CAP_BPF CAP_PERFMON
NoNewPrivileges=yes
DROPIN
systemctl daemon-reload
systemctl start zlan-router.service
for ((i=0;i<15;i++)); do
 if curl -fsS --max-time 2 --cacert "$CERTS_DIR/edge-router-ca-chain.cert.pem" -o /dev/null https://127.0.0.1:8081/health-checks; then
  systemctl is-active --quiet zlan-router.service
  ! systemctl is-active --quiet ziti-firewall.service
  [[ -z $(tc filter show dev eth0 ingress) && -z $(tc filter show dev eth0 egress) ]]
  printf 'ZLAN_MEDIA_CONTROL_HEALTHY\n'; exit 0
 fi
 sleep 1
done
exit 27
