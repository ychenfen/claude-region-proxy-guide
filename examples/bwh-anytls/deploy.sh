#!/usr/bin/env bash
set -euo pipefail
umask 027

# Public reproduction template. This is the version used on 2026-10-26, not a latest-version selector.
# Set these in a private root session; never commit the resulting config or credentials.
if test "${BWH_DEPLOY_APPLY:-}" != YES; then
  echo 'Review the template, then explicitly set BWH_DEPLOY_APPLY=YES.' >&2
  exit 2
fi
export BWH_ALLOWED_SOCKS_IPV4 BWH_ALLOWED_SOCKS_PORT
python3 - <<'VALIDATE'
import ipaddress, os
address = ipaddress.ip_address(os.environ.get("BWH_ALLOWED_SOCKS_IPV4", ""))
port = int(os.environ.get("BWH_ALLOWED_SOCKS_PORT", "0"))
if address.version != 4 or not address.is_global or not 1 <= port <= 65535:
    raise SystemExit("Supply your public SOCKS5 IPv4 and TCP port; documentation addresses are rejected.")
VALIDATE
test "$(id -u)" = 0
if test -e /etc/bwh-anytls/config.json; then
  echo 'Existing deployment found; refusing to replace credentials.' >&2
  exit 10
fi
if test -n "$(ss -H -ltn 'sport = :443')"; then
  echo 'TCP 443 is already in use; no changes applied.' >&2
  exit 11
fi
command -v python3 >/dev/null
command -v curl >/dev/null
command -v openssl >/dev/null
backup_dir="/root/bwh-anytls-before-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -m 700 "$backup_dir"
ss -ltnp > "$backup_dir/listeners.txt"
systemctl list-unit-files > "$backup_dir/services.txt"
if command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
  firewall-cmd --list-all > "$backup_dir/firewall.txt"
fi
download_dir=$(mktemp -d /var/tmp/bwh-anytls.XXXXXXXX)
curl --fail --location --proto '=https' --tlsv1.2 --retry 3 \
  'https://github.com/SagerNet/sing-box/releases/download/v1.14.4/sing-box-1.14.4-linux-amd64.tar.gz' \
  --output "$download_dir/sing-box.tar.gz"
printf '%s  %s\n' '699a1b510aa4396b2176d32d1181920399ebf1e267835da6f3b598d0f7c24968' "$download_dir/sing-box.tar.gz" | sha256sum --check -
tar -xzf "$download_dir/sing-box.tar.gz" -C "$download_dir" 'sing-box-1.14.4-linux-amd64/sing-box'
install -m 0755 "$download_dir/sing-box-1.14.4-linux-amd64/sing-box" /usr/local/bin/bwh-sing-box
if ! id bwh-anytls >/dev/null 2>&1; then
  useradd --system --home-dir /var/lib/bwh-anytls --create-home --shell /sbin/nologin bwh-anytls
fi
install -d -m 0750 -o root -g bwh-anytls /etc/bwh-anytls
openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:P-256 -sha256 -days 825 \
  -subj '/CN=bwh-front.local' -addext 'subjectAltName=DNS:bwh-front.local' \
  -keyout /etc/bwh-anytls/server.key -out /etc/bwh-anytls/server.crt
python3 - <<'PY'
import json,secrets,pathlib,os
config={
 'log':{'level':'warn','timestamp':True},
 'inbounds':[{'type':'anytls','tag':'bwh-front','listen':'0.0.0.0','listen_port':443,
   'users':[{'name':'this-pc','password':secrets.token_urlsafe(48)}],
   'tls':{'enabled':True,'min_version':'1.3','certificate_path':'/etc/bwh-anytls/server.crt','key_path':'/etc/bwh-anytls/server.key'}}],
 'outbounds':[{'type':'direct','tag':'to-fixed-socks'}],
 'route':{'rules':[
   {'inbound':['bwh-front'],'network':'tcp','ip_cidr':[os.environ['BWH_ALLOWED_SOCKS_IPV4']+'/32'],'port':[int(os.environ['BWH_ALLOWED_SOCKS_PORT'])],'action':'route','outbound':'to-fixed-socks'},
   {'action':'reject'}]}}
pathlib.Path('/etc/bwh-anytls/config.json').write_text(json.dumps(config,indent=2)+'\n')
PY
chown -R root:bwh-anytls /etc/bwh-anytls
chmod 0750 /etc/bwh-anytls
chmod 0640 /etc/bwh-anytls/server.key /etc/bwh-anytls/config.json
chmod 0644 /etc/bwh-anytls/server.crt
cat > /etc/systemd/system/bwh-anytls.service <<'UNIT'
[Unit]
Description=Private AnyTLS front to fixed SOCKS5 exit
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=bwh-anytls
Group=bwh-anytls
ExecStartPre=/usr/local/bin/bwh-sing-box check -c /etc/bwh-anytls/config.json
ExecStart=/usr/local/bin/bwh-sing-box run -c /etc/bwh-anytls/config.json
Restart=on-failure
RestartSec=3
LimitNOFILE=65536
NoNewPrivileges=yes
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK

[Install]
WantedBy=multi-user.target
UNIT
/usr/local/bin/bwh-sing-box check -c /etc/bwh-anytls/config.json
systemctl daemon-reload
if command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
  firewall-cmd --add-port=443/tcp
  firewall-cmd --permanent --add-port=443/tcp
fi
systemctl enable --now bwh-anytls.service
systemctl is-enabled bwh-anytls.service
systemctl is-active bwh-anytls.service
ss -ltnp 'sport = :443'
openssl x509 -in /etc/bwh-anytls/server.crt -noout -fingerprint -sha256 -enddate
printf 'Server backup: %s\n' "$backup_dir"
