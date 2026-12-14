#! /bin/sh

#!/bin/sh
# Started by tini (from ENTRYPOINT ["/sbin/tini", "--", "/entrypoint.sh"]).
# Process tree at this point:
#   PID 1  tini                     <- receives docker stop signals, reaps zombies
#   PID 7  sh /entrypoint.sh        <- this script

set -e   # abort the script if any command fails (before the final exec)

: "${VNC_PASSWORD:?VNC_PASSWORD not set}"   # fail fast if the variable is missing

# ── BACKGROUND process #1: Xvfb ──────────────────────────────────────────
# The trailing `&` starts Xvfb as a child of this script and returns control
# immediately, so the script continues to the next line while Xvfb keeps running.
# Without `&`, the script would block here forever (Xvfb never exits).
Xvfb :1 -screen 0 1280x800x24 -nolisten tcp &
export DISPLAY=:1

# Foreground, short-lived: this loop runs, finishes, and the script moves on.
# It waits until Xvfb actually accepts connections, avoiding a startup race.
for i in $(seq 1 20); do
  xdpyinfo -display :1 >/dev/null 2>&1 && break
  sleep 0.5
done

# Foreground, short-lived: writes the password file and exits right away.
x11vnc -storepasswd "$VNC_PASSWORD" /tmp/vncpass >/dev/null

# ── BACKGROUND process #2: x11vnc ────────────────────────────────────────
# Again `&`: runs alongside Xvfb, script continues.
x11vnc -display :1 -rfbauth /tmp/vncpass -rfbport "${VNC_PORT:-5900}" \
       -forever -shared -listen 0.0.0.0 -quiet &

#fluxbox &
#firefox https://localhost:5000 &
cd /opt/cpgw # relative paths in the next line resolve from here

# ── MAIN process: Client Portal Gateway ──────────────────────────────────
# `exec` REPLACES this shell with the gateway: same PID, no shell left behind.
# Process tree after this line:
#   PID 1  tini
#   PID 7  sh bin/run.sh root/conf.yaml   <- was the script, now the gateway
#    ├─ Xvfb                                 (background, inherited children)
#    └─ x11vnc
# Nothing after an exec line ever runs: the shell no longer exists.

# Add ip addresss to whitelist
if [ -n "$IP_ADDRESS" ] && ! grep -q -- "- ${IP_ADDRESS}\$" "$CONF"; then
  sed -i "s/^\([[:space:]]*\)- 127\.0\.0\.1\$/&\n\1- ${IP_ADDRESS}/" "$CONF"
fi

exec /bin/sh bin/run.sh root/conf.yaml
