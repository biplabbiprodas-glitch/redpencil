#!/usr/bin/env bash
# Redpencil Phone gateway — one-command setup for a fresh Ubuntu 22.04 / 24.04 server.
#
#   curl -fsSL https://raw.githubusercontent.com/biplabbiprodas-glitch/redpencil/main/gateway/install.sh -o rp-gw.sh
#   sudo bash rp-gw.sh            # install, or update after changes (keeps passwords)
#   sudo bash rp-gw.sh --line     # enter / change the Amber IT (SIP provider) line details
#   sudo bash rp-gw.sh --show     # show the gateway address and staff extensions again
#
# What it sets up:
#   * Asterisk: lets Redpencil Phone (browser / desktop / Android, WebRTC over wss://) call outside
#     numbers through your Amber IT SIP line, and rings staff on incoming calls.
#   * coturn: a relay (TURN) server so voice gets through mobile data and strict office networks.
#   * Caddy: free HTTPS certificate for the gateway address (wss:// and the relay key service).
#   * Firewall rules and fail2ban. Outside calls are limited to Bangladeshi numbers (no international).
set -euo pipefail

MODE="${1:-install}"
STATE=/etc/redpencil-gateway
ENVF=$STATE/gateway.env
EXTF=$STATE/extensions.csv
SUMMARY=/root/redpencil-gateway.txt
FIRST_EXT=201
STAFF_COUNT="${STAFF_COUNT:-20}"

say()  { printf '\n\033[1;31m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
rand() { openssl rand -base64 96 | tr -dc 'A-Za-z0-9' | cut -c1-"${1:-20}"; }

[ "$(id -u)" = 0 ] || die "Run with sudo:  sudo bash $0"
. /etc/os-release
[ "${ID:-}" = ubuntu ] || die "This script is for Ubuntu 22.04 or 24.04 (found ${PRETTY_NAME:-unknown})."

mkdir -p "$STATE"; chmod 700 "$STATE"
touch "$ENVF"; chmod 600 "$ENVF"
# shellcheck disable=SC1090
. "$ENVF"

save_env() {
  cat >"$ENVF" <<EOF
GW_HOST='${GW_HOST}'
PUBIP='${PUBIP}'
PRIVIP='${PRIVIP}'
TURN_SECRET='${TURN_SECRET}'
AMBER_SERVER='${AMBER_SERVER:-}'
AMBER_PORT='${AMBER_PORT:-5060}'
AMBER_TRANSPORT='${AMBER_TRANSPORT:-udp}'
AMBER_USER='${AMBER_USER:-}'
AMBER_AUTHUSER='${AMBER_AUTHUSER:-}'
AMBER_PASS='${AMBER_PASS:-}'
AMBER_NUMBER='${AMBER_NUMBER:-}'
EOF
  chmod 600 "$ENVF"
}

show_summary() { [ -f "$SUMMARY" ] && cat "$SUMMARY" || echo "Not installed yet."; }
[ "$MODE" = "--show" ] && { show_summary; exit 0; }

ask_line() {
  say "Amber IT SIP line (ask Amber IT support for these; press Enter to skip for now)"
  read -r -p "  SIP server / domain (e.g. sip.amberit.com.bd): " v; AMBER_SERVER="${v:-${AMBER_SERVER:-}}"
  [ -z "$AMBER_SERVER" ] && { echo "  Skipped — outside calls stay off until you run: sudo bash $0 --line"; return; }
  read -r -p "  Port [${AMBER_PORT:-5060}]: " v; AMBER_PORT="${v:-${AMBER_PORT:-5060}}"
  read -r -p "  Transport udp/tcp [${AMBER_TRANSPORT:-udp}]: " v; AMBER_TRANSPORT="$(echo "${v:-${AMBER_TRANSPORT:-udp}}" | tr 'A-Z' 'a-z')"
  [[ "$AMBER_TRANSPORT" =~ ^(udp|tcp)$ ]] || AMBER_TRANSPORT=udp
  read -r -p "  SIP username / phone number [${AMBER_USER:-}]: " v; AMBER_USER="${v:-${AMBER_USER:-}}"
  read -r -p "  Auth ID, if different [${AMBER_AUTHUSER:-$AMBER_USER}]: " v; AMBER_AUTHUSER="${v:-${AMBER_AUTHUSER:-$AMBER_USER}}"
  read -r -s -p "  SIP password (hidden; Enter keeps the saved one): " v; echo; AMBER_PASS="${v:-${AMBER_PASS:-}}"
  read -r -p "  Your Amber phone number shown to people you call [${AMBER_NUMBER:-$AMBER_USER}]: " v; AMBER_NUMBER="${v:-${AMBER_NUMBER:-$AMBER_USER}}"
  [ -n "$AMBER_USER" ] && [ -n "$AMBER_PASS" ] || die "Username and password are needed for the SIP line."
}

# ---------------------------------------------------------------- addresses & secrets
say "Finding this server's addresses"
PUBIP="$(curl -4 -fsS --max-time 10 https://api.ipify.org || curl -4 -fsS --max-time 10 https://ifconfig.me || true)"
[[ "$PUBIP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Could not find the public IPv4 address. The server needs a public IPv4."
PRIVIP="$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<NF;i++) if($i=="src") print $(i+1)}')"
GW_HOST="${GW_HOST_OVERRIDE:-${GW_HOST:-$(echo "$PUBIP" | tr . -).sslip.io}}"
TURN_SECRET="${TURN_SECRET:-$(rand 40)}"
echo "  Public IP: $PUBIP   Private IP: $PRIVIP   Gateway address: $GW_HOST"

if [ "$MODE" = "--line" ] || [ -z "${AMBER_SERVER:-}" ]; then ask_line; fi
save_env

# ---------------------------------------------------------------- packages
say "Installing Asterisk, coturn, Caddy and fail2ban (a few minutes)"
export DEBIAN_FRONTEND=noninteractive
grep -rqs '^deb.* universe' /etc/apt/sources.list /etc/apt/sources.list.d/ || grep -rqs 'Components:.*universe' /etc/apt/sources.list.d/ || add-apt-repository -y universe
apt-get update -q
apt-get install -y -q curl gnupg debian-keyring debian-archive-keyring apt-transport-https ca-certificates python3 fail2ban asterisk coturn >/dev/null
if ! command -v caddy >/dev/null; then
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' >/etc/apt/sources.list.d/caddy-stable.list
  apt-get update -q && apt-get install -y -q caddy >/dev/null
fi
asterisk -V

# ---------------------------------------------------------------- staff extensions
if [ ! -s "$EXTF" ]; then
  for i in $(seq 0 $((STAFF_COUNT - 1))); do echo "$((FIRST_EXT + i)),$(rand 16)"; done >"$EXTF"
fi
chmod 600 "$EXTF"

# ---------------------------------------------------------------- Asterisk
say "Configuring Asterisk"
A=/etc/asterisk
[ -d $A/redpencil-original ] || { mkdir -p $A/redpencil-original; cp -a $A/*.conf $A/redpencil-original/ 2>/dev/null || true; }

cat >$A/http.conf <<EOF
[general]
enabled=yes
bindaddr=127.0.0.1
bindport=8088
EOF

NATLINES=""
if [ "$PRIVIP" != "$PUBIP" ]; then
  NATLINES="local_net=${PRIVIP}/32
local_net=10.0.0.0/8
local_net=172.16.0.0/12
local_net=192.168.0.0/16
external_media_address=${PUBIP}
external_signaling_address=${PUBIP}"
fi

cat >$A/rtp.conf <<EOF
[general]
rtpstart=10000
rtpend=20000
icesupport=yes
stunaddr=stun.l.google.com:19302
EOF
[ "$PRIVIP" != "$PUBIP" ] && printf '\n[ice_host_candidates]\n%s => %s\n' "$PRIVIP" "$PUBIP" >>$A/rtp.conf

{
cat <<EOF
; Redpencil gateway — generated by install.sh; re-run the script instead of editing.
[global]
type=global
user_agent=Redpencil Gateway
endpoint_identifier_order=ip,username

[transport-udp]
type=transport
protocol=udp
bind=0.0.0.0:5060
${NATLINES}

[transport-tcp]
type=transport
protocol=tcp
bind=0.0.0.0:5060
${NATLINES}

[transport-ws]
type=transport
protocol=ws
bind=0.0.0.0

[staff](!)
type=endpoint
context=from-staff
disallow=all
allow=ulaw,alaw
webrtc=yes
direct_media=no
dtmf_mode=rfc4733
device_state_busy_at=1

[staff-aor](!)
type=aor
max_contacts=3
remove_existing=yes
EOF
while IFS=, read -r ext pw; do
cat <<EOF

[${ext}](staff)
auth=${ext}
aors=${ext}
callerid="Redpencil ${ext}" <${ext}>
[${ext}]
type=auth
auth_type=userpass
username=${ext}
password=${pw}
[${ext}](staff-aor)
EOF
done <"$EXTF"
if [ -n "${AMBER_SERVER:-}" ]; then
cat <<EOF

; ---- Amber IT line ----
[amber-auth]
type=auth
auth_type=userpass
username=${AMBER_AUTHUSER}
password=${AMBER_PASS}

[amber]
type=registration
transport=transport-${AMBER_TRANSPORT}
outbound_auth=amber-auth
server_uri=sip:${AMBER_SERVER}:${AMBER_PORT}
client_uri=sip:${AMBER_USER}@${AMBER_SERVER}
contact_user=${AMBER_USER}
retry_interval=60
forbidden_retry_interval=600
max_retries=10000
expiration=300
line=yes
endpoint=amber

[amber]
type=aor
contact=sip:${AMBER_SERVER}:${AMBER_PORT}
qualify_frequency=60

[amber]
type=endpoint
transport=transport-${AMBER_TRANSPORT}
context=from-amber
disallow=all
allow=alaw,ulaw
outbound_auth=amber-auth
aors=amber
from_user=${AMBER_USER}
from_domain=${AMBER_SERVER}
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
dtmf_mode=rfc4733

[amber]
type=identify
endpoint=amber
EOF
AMBER_IPS="$(getent ahostsv4 "$AMBER_SERVER" | awk '{print $1}' | sort -u)"
for ip in ${AMBER_IPS:-$AMBER_SERVER}; do echo "match=${ip}"; done
fi
} >$A/pjsip.conf

STAFF_DIAL="$(cut -d, -f1 "$EXTF" | sed 's/^/PJSIP\//' | paste -sd'&')"
cat >$A/extensions.conf <<EOF
; Redpencil gateway dial plan — generated by install.sh
[general]
static=yes
writeprotect=yes

[globals]
STAFF=${STAFF_DIAL}
LINE_NUMBER=${AMBER_NUMBER:-}
MAX_OUTSIDE_CALLS=4

[from-staff]
; gateway extensions call each other
exten => _2XX,1,Dial(PJSIP/\${EXTEN},30)
 same => n,Hangup()
; Bangladesh mobiles, 09 numbers, landlines, hotlines and 999 only (no international calls)
exten => _01[3-9]XXXXXXXX,1,Goto(out,\${EXTEN},1)
exten => _+8801[3-9]XXXXXXXX,1,Goto(out,0\${EXTEN:4},1)
exten => _8801[3-9]XXXXXXXX,1,Goto(out,0\${EXTEN:3},1)
exten => _09XXXXXXXXX,1,Goto(out,\${EXTEN},1)
exten => _0[2-8]XXXXXX.,1,Goto(out,\${EXTEN},1)
exten => _16XXX,1,Goto(out,\${EXTEN},1)
exten => 999,1,Goto(out,999,1)
exten => _X.,1,NoOp(Blocked number \${EXTEN})
 same => n,Playback(ss-noservice)
 same => n,Hangup(21)

[out]
exten => _X.,1,GotoIf(\$["\${PJSIP_ENDPOINT(amber,aors)}" = ""]?noline)
 same => n,Set(GROUP()=outside)
 same => n,GotoIf(\$[\${GROUP_COUNT(outside)} > \${MAX_OUTSIDE_CALLS}]?busy)
 same => n,Set(CALLERID(num)=\${LINE_NUMBER})
 same => n,Dial(PJSIP/\${EXTEN}@amber,90)
 same => n,Hangup()
 same => n(busy),Busy(5)
 same => n(noline),Congestion(5)

[from-amber]
exten => _[0-9a-zA-Z+*#].,1,Goto(in,s,1)
exten => s,1,Goto(in,s,1)

[in]
exten => s,1,NoOp(Outside call from \${CALLERID(num)})
 same => n,Dial(\${STAFF},45)
 same => n,Hangup()
EOF

cat >$A/logger.conf <<EOF
[general]
dateformat=%F %T
[logfiles]
console => notice,warning,error
messages => notice,warning,error,security
EOF

# modules: keep the standard set but switch off the old SIP driver (it would fight over port 5060) and unused extras
NOLOAD="chan_sip res_config_ldap pbx_dundi chan_unistim cel_pgsql cel_tds cdr_pgsql cdr_tds res_phoneprov chan_skinny chan_mgcp app_voicemail_odbc app_voicemail_imap"
for m in $NOLOAD; do
  sed -i "/^noload => ${m}\.so/d" $A/modules.conf
  sed -i "/^\[modules\]/a noload => ${m}.so" $A/modules.conf
done
chown -R asterisk:asterisk $A 2>/dev/null || true
chmod 640 $A/pjsip.conf
systemctl enable asterisk >/dev/null 2>&1 || true
systemctl restart asterisk

# ---------------------------------------------------------------- coturn (relay)
say "Configuring the relay (TURN) server"
EXTERNAL="$PUBIP"; [ "$PRIVIP" != "$PUBIP" ] && EXTERNAL="$PUBIP/$PRIVIP"
cat >/etc/turnserver.conf <<EOF
listening-port=3478
fingerprint
use-auth-secret
static-auth-secret=${TURN_SECRET}
realm=${GW_HOST}
server-name=${GW_HOST}
external-ip=${EXTERNAL}
min-port=49160
max-port=59999
no-cli
no-tls
no-dtls
no-multicast-peers
stale-nonce=600
user-quota=12
total-quota=200
denied-peer-ip=0.0.0.0-0.255.255.255
denied-peer-ip=10.0.0.0-10.255.255.255
denied-peer-ip=100.64.0.0-100.127.255.255
denied-peer-ip=127.0.0.0-127.255.255.255
denied-peer-ip=169.254.0.0-169.254.255.255
denied-peer-ip=172.16.0.0-172.31.255.255
denied-peer-ip=192.168.0.0-192.168.255.255
allowed-peer-ip=${PRIVIP}
syslog
EOF
[ -f /etc/default/coturn ] && sed -i 's/^#\?TURNSERVER_ENABLED=.*/TURNSERVER_ENABLED=1/' /etc/default/coturn
systemctl enable coturn >/dev/null 2>&1 || true
systemctl restart coturn

# relay key service: hands the app short-lived relay passwords (valid 48 h)
mkdir -p /opt/redpencil-gateway
echo "$TURN_SECRET" >$STATE/turn-secret; chmod 600 $STATE/turn-secret
cat >/opt/redpencil-gateway/turnkeys.py <<'EOF'
#!/usr/bin/env python3
import base64, hashlib, hmac, json, os, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
SECRET = open(os.path.join(os.environ['CREDENTIALS_DIRECTORY'], 'secret')).read().strip().encode()
HOST = os.environ['GW_HOST']
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        if not self.path.startswith('/turn'):
            self.send_response(404); self.end_headers(); return
        user = '%d:redpencil' % (time.time() + 48 * 3600)
        cred = base64.b64encode(hmac.new(SECRET, user.encode(), hashlib.sha1).digest()).decode()
        body = json.dumps([{'urls': ['turn:%s:3478?transport=udp' % HOST, 'turn:%s:3478?transport=tcp' % HOST],
                            'username': user, 'credential': cred}]).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
ThreadingHTTPServer(('127.0.0.1', 8090), H).serve_forever()
EOF
cat >/etc/systemd/system/rp-turnkeys.service <<EOF
[Unit]
Description=Redpencil relay key service
After=network.target
[Service]
Environment=GW_HOST=${GW_HOST}
ExecStart=/usr/bin/python3 /opt/redpencil-gateway/turnkeys.py
Restart=always
DynamicUser=yes
ReadOnlyPaths=/
LoadCredential=secret:$STATE/turn-secret
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable rp-turnkeys >/dev/null 2>&1
systemctl restart rp-turnkeys

# ---------------------------------------------------------------- Caddy (HTTPS)
say "Setting up HTTPS for $GW_HOST"
cat >/etc/caddy/Caddyfile <<EOF
${GW_HOST} {
	handle /ws {
		reverse_proxy 127.0.0.1:8088
	}
	handle /turn {
		reverse_proxy 127.0.0.1:8090
	}
	handle {
		respond "Redpencil gateway is running" 200
	}
}
EOF
systemctl enable caddy >/dev/null 2>&1 || true
systemctl restart caddy

# ---------------------------------------------------------------- firewall
say "Opening firewall ports"
open_port() { # proto port [source]
  local rule=(-p "$1" --dport "$2" -j ACCEPT); [ -n "${3:-}" ] && rule=(-p "$1" -s "$3" --dport "$2" -j ACCEPT)
  iptables -C INPUT "${rule[@]}" 2>/dev/null || iptables -I INPUT 1 "${rule[@]}"
  if command -v ufw >/dev/null && ufw status | grep -q 'Status: active'; then
    if [ -n "${3:-}" ]; then ufw allow proto "$1" from "$3" to any port "$2" >/dev/null; else ufw allow "${2}/$1" >/dev/null; fi
  fi
}
open_port tcp 80; open_port tcp 443
open_port udp 3478; open_port tcp 3478; open_port udp 49160:59999
open_port udp 10000:20000
if [ -n "${AMBER_SERVER:-}" ]; then
  for ip in $(getent ahostsv4 "$AMBER_SERVER" | awk '{print $1}' | sort -u); do
    open_port udp 5060 "$ip"; open_port tcp 5060 "$ip"
  done
fi
command -v netfilter-persistent >/dev/null && netfilter-persistent save >/dev/null 2>&1 || true

cat >/etc/fail2ban/jail.d/redpencil.local <<EOF
[asterisk]
enabled = true
maxretry = 5
bantime = 86400
EOF
systemctl restart fail2ban || true

# ---------------------------------------------------------------- checks & summary
say "Checking"
sleep 6
LINE_STATE="not set up"
if [ -n "${AMBER_SERVER:-}" ]; then
  LINE_STATE="$(asterisk -rx 'pjsip show registrations' | grep amber | grep -oE 'Registered|Rejected|Unregistered|Trying|Stopped' | head -1 || true)"
  LINE_STATE="${LINE_STATE:-checking…}"
fi
HTTPS_OK="no"; curl -fsS --max-time 20 "https://$GW_HOST/turn" >/dev/null 2>&1 && HTTPS_OK="yes"

{
echo "=================== Redpencil gateway — KEEP PRIVATE ==================="
echo "Gateway address : $GW_HOST        (give this to Claude for the app)"
echo "SIP WebSocket   : wss://$GW_HOST/ws"
echo "Relay keys      : https://$GW_HOST/turn   (HTTPS working: $HTTPS_OK)"
echo "Amber line      : ${AMBER_SERVER:-not set}  user ${AMBER_USER:-—}  status: $LINE_STATE"
echo
echo "Staff extensions — give one to each person. In Redpencil Phone:"
echo "Settings → SIP line → Enable, type the extension and password, Save."
echo
printf '  %-6s %s\n' EXT PASSWORD
while IFS=, read -r e p; do printf '  %-6s %s\n' "$e" "$p"; done <"$EXTF"
echo
echo "Show again: sudo bash $0 --show      Change Amber line: sudo bash $0 --line"
echo "========================================================================="
} >"$SUMMARY"
chmod 600 "$SUMMARY"
cat "$SUMMARY"
[ "$HTTPS_OK" = yes ] || echo "
NOTE: HTTPS isn't answering yet. If this is an Oracle Cloud server, add the ingress rules in the
Oracle console (see the instructions), wait 2 minutes, then run:  sudo systemctl restart caddy"
