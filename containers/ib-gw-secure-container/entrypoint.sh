#! /bin/sh

# Started by docker's init (compose `init: true`), which forwards docker stop signals.
# Process tree once everything runs:
#   PID 1  docker-init (tini)
#   ibgateway (java)            <- was this script, replaced by exec
#     Xvfb, x11vnc, jwm loop, xterm loop, sshd loop

set -e   # abort if any setup command fails: without the firewall nothing may start

# ── Step 1: firewall ─────────────────────────────────────────────────────
# The Gateway listens on all interfaces and only checks the client's address after
# accepting the connection. These rules make its ports reachable from localhost only:
# from outside the container, new connections are accepted on port 22 and nothing else.
# Needs NET_ADMIN (compose cap_add).
if [ "${1:-}" != "--firewall-done" ]; then
  firewall() {
    "$1" -P INPUT DROP
    "$1" -F INPUT
    "$1" -A INPUT -i lo -j ACCEPT
    "$1" -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    "$1" -A INPUT -p tcp --dport 22 -j ACCEPT
  }
  firewall iptables
  if [ -e /proc/net/if_inet6 ]; then
    firewall ip6tables
    ip6tables -A INPUT -p ipv6-icmp -j ACCEPT   # IPv6 needs it to find its neighbours
  fi
  echo "[entrypoint] firewall: only port 22 is open from outside"

  # Restart this script without NET_ADMIN, so that nothing started below
  # (Gateway, Firefox, xterm, sshd) can change the rules.
  exec setpriv --bounding-set=-net_admin --inh-caps=-net_admin /bin/sh "$0" --firewall-done
fi

: "${VNC_PASSWORD:?VNC_PASSWORD not set}"
: "${SSH_AUTHORIZED_KEYS:?SSH_AUTHORIZED_KEYS not set}"

# ── Step 2: SSH server ───────────────────────────────────────────────────
# The host key is on a volume: it is created once and survives a rebuild, so clients
# don't get a "host identification has changed" warning.
mkdir -p /run/sshd /etc/ssh/keys
HOST_KEY=/etc/ssh/keys/ssh_host_ed25519_key
[ -s "$HOST_KEY" ] || ssh-keygen -q -t ed25519 -N '' -C ib-gw-secure -f "$HOST_KEY"
printf '%s\n' "$SSH_AUTHORIZED_KEYS" > /etc/ssh/authorized_keys
chmod 644 /etc/ssh/authorized_keys
ssh-keygen -l -f /etc/ssh/authorized_keys >/dev/null || {
  echo "[entrypoint] SSH_AUTHORIZED_KEYS has no valid public key" >&2; exit 1; }
/usr/sbin/sshd -t
echo "[entrypoint] SSH host key: $(ssh-keygen -l -f "$HOST_KEY.pub")"

# Respawned if it exits: it is the only way in.
( while true; do /usr/sbin/sshd -D -e || true; sleep 1; done ) &

# ── Step 3: desktop ──────────────────────────────────────────────────────
rm -f /tmp/.X1-lock /tmp/.X11-unix/X1
Xvfb :1 -screen 0 1280x800x24 -nolisten tcp &
export DISPLAY=:1

# Wait until Xvfb accepts connections, avoiding a startup race.
for i in $(seq 1 20); do
  xdpyinfo -display :1 >/dev/null 2>&1 && break
  sleep 0.5
done

# -localhost: x11vnc itself listens on 127.0.0.1 only.
x11vnc -storepasswd "$VNC_PASSWORD" /tmp/vncpass >/dev/null
x11vnc -display :1 -rfbauth /tmp/vncpass -rfbport 5900 -localhost -no6 \
       -forever -shared -quiet &

( while true; do jwm || true; sleep 1; done ) &
( cd /opt/ibgw
  while true; do
    xterm -geometry 100x24+0-0 -title terminal -bg black -fg white || true
    sleep 1
  done ) &

# ── Step 4: IB Gateway ───────────────────────────────────────────────────
# Second layer: the Gateway accepts API clients from 127.0.0.1 only. This is its default;
# reset it at every start in case it was changed. The file appears after the first start.
JTS_INI=/root/Jts/jts.ini
if [ -f "$JTS_INI" ]; then
  sed -i 's/^TrustedIPs=.*/TrustedIPs=127.0.0.1/' "$JTS_INI"
fi

# When the Gateway exits, the container exits and the compose restart policy brings it back.
cd /opt/ibgw
echo "[entrypoint] starting $(cat /opt/ibgw/VERSION)"
exec ./ibgateway
