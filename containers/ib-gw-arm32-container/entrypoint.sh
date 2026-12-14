#! /bin/sh

# Started by tini (from ENTRYPOINT ["/usr/bin/tini", "--", "/entrypoint.sh"]).
# Process tree at this point:
#   PID 1  tini                     <- receives docker stop signals, reaps zombies
#   PID 7  sh /entrypoint.sh        <- this script

set -e   # abort the script if any command fails (before the final exec)

: "${VNC_PASSWORD:?VNC_PASSWORD not set}"   # fail fast if the variable is missing

# ── BACKGROUND process #1: Xvfb ──────────────────────────────────────────
# The trailing `&` starts Xvfb as a child of this script and returns control
# immediately, so the script continues to the next line while Xvfb keeps running.
# Without `&`, the script would block here forever (Xvfb never exits).
rm -f /tmp/.X1-lock /tmp/.X11-unix/X1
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

# ── BACKGROUND process #3: window manager (JWM) ──────────────────────────
# Minimal GUI: top taskbar (Menu / Terminal / Firefox / window list / clock),
# right-click the desktop for the same menu. Config: /root/.jwmrc (jwmrc).
# Respawned if it crashes, so the desktop doesn't lose its decorations.
( while true; do jwm || true; sleep 1; done ) &

# ── BACKGROUND process #4: terminal ──────────────────────────────────────
# xterm on the VNC display, respawned if someone closes it. Placed bottom-left
# via -geometry; the JWM taskbar sits at the top so it doesn't cover it.
( cd /opt/ibgw
  while true; do
    xterm -geometry 100x24+0-0 -title terminal -bg black -fg white || true
    sleep 1
  done ) &

cd /opt/ibgw

# ── MAIN process: IB Gateway ─────────────────────────────────────────────
# `exec` REPLACES this shell with the gateway launcher: same PID, no shell left.
# When the gateway exits the container exits, and the compose restart policy
# brings it back. Xvfb, x11vnc, jwm and xterm keep running as background children.
# Nothing after an exec line ever runs: the shell no longer exists.

# Add ip addresss to whitelist

exec ./ibgateway
