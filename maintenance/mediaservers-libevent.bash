#!/usr/bin/env bash
# Upgrade exactly the authorized Debian libevent dependency, without service restarts.
set -Eeuo pipefail
umask 077
export LC_ALL=C
[[ $(id -u) = 0 && $(hostname -s) = mediaservers ]]
. /etc/os-release
[[ "$ID:$VERSION_ID" = debian:13 ]]
ip -4 -o addr show dev eth0 | grep -Eq ' 192\.168\.2\.205/'
pkg=libevent-core-2.1-7t64
previous=2.1.12-stable-10+b1
wanted=2.1.13-stable-1~deb13u1
[[ $(dpkg-query -W -f='${Version}' "$pkg") = "$previous" ]]
[[ ! -e /usr/sbin/policy-rc.d && ! -L /usr/sbin/policy-rc.d ]]
d=$(mktemp -d /var/tmp/mediaservers-libevent.XXXXXXXX)
cleanup(){
 if [[ -f /usr/sbin/policy-rc.d ]] && grep -qx '# owned by mediaservers libevent maintenance' /usr/sbin/policy-rc.d; then rm -f -- /usr/sbin/policy-rc.d; fi
 rm -rf -- "$d"
}
trap cleanup EXIT
chmod 0755 "$d"
mkdir -p "$d/list/partial" "$d/cache/archives/partial" "$d/sourceparts"
chmod 0755 "$d/list" "$d/cache" "$d/cache/archives" "$d/sourceparts"
chown _apt:root "$d/list/partial" "$d/cache/archives/partial"
cat > "$d/debian.list" <<'SOURCES'
deb [arch=amd64 signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://deb.debian.org/debian-security trixie-security main
deb [arch=amd64 signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://deb.debian.org/debian trixie main
SOURCES
cat > "$d/no-hooks.conf" <<'CONF'
#clear APT::Update::Post-Invoke;
#clear APT::Update::Post-Invoke-Success;
#clear DPkg::Post-Invoke;
CONF
opt=(-c "$d/no-hooks.conf" -o "Dir::Etc::SourceList=$d/debian.list" -o "Dir::Etc::SourceParts=$d/sourceparts" -o "Dir::State::Lists=$d/list" -o "Dir::Cache=$d/cache" -o Acquire::Retries=0 -o Acquire::AllowInsecureRepositories=false -o APT::Update::Error-Mode=any -o DPkg::Lock::Timeout=0)
apt-get "${opt[@]}" update -qq
plan(){ apt-get "${opt[@]}" -s --no-install-recommends --no-remove --only-upgrade install "$pkg=$wanted" | awk '/^(Inst|Remv) /'; }
p=$(plan)
[[ $(wc -l <<< "$p") = 1 && $p == "Inst $pkg [$previous] ($wanted "* ]]
printf 'MEDIASERVERS_LIBEVENT_PLAN %s %s\n' "$previous" "$wanted"
apt-get "${opt[@]}" -y -d --no-install-recommends --no-remove --only-upgrade install "$pkg=$wanted"
[[ $(plan) = "$p" ]]
(set -o noclobber; printf '#!/bin/sh\n# owned by mediaservers libevent maintenance\nexit 101\n' > /usr/sbin/policy-rc.d)
chmod 0755 /usr/sbin/policy-rc.d
NEEDRESTART_SUSPEND=1 DEBIAN_FRONTEND=noninteractive apt-get "${opt[@]}" --no-download -y --no-install-recommends --no-remove --only-upgrade install "$pkg=$wanted"
[[ $(dpkg-query -W -f='${db:Status-Abbrev} ${Version}' "$pkg") = "ii  $wanted" ]]
printf 'MEDIASERVERS_LIBEVENT_UPDATED %s\n' "$wanted"
