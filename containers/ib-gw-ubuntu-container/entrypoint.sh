#! /bin/sh

# Started by docker's init (compose `init: true`), which forwards docker stop signals.
# Process tree once everything runs:
#   PID 1  docker-init (tini)
#   sh /entrypoint.sh           <- this script; stays alive and supervises
#     Xvfb, x11vnc, jwm loop, xterm loop
#     ibgateway (java)          <- child, NOT exec'ed: its exit is logged and the container lives on
#     python gateway_stress_test.py   (if STRESS_ENABLED=1)

set -e   # abort the script if any setup command fails

: "${VNC_PASSWORD:?VNC_PASSWORD not set}"   # fail fast if the variable is missing

CASE_DIR=${CASE_DIR:-/opt/case}
LOG_DIR=${STRESS_LOG_DIR:-$CASE_DIR/logs}
GW_LOG="$LOG_DIR/gateway_events.log"
mkdir -p "$LOG_DIR"
# Docker creates a missing bind-mount source as root: hand the folder to the host user.
[ -n "${STRESS_LOG_UID:-}" ] && chown "${STRESS_LOG_UID}:${STRESS_LOG_GID:-$STRESS_LOG_UID}" "$LOG_DIR" 2>/dev/null || true

# One line per Gateway lifecycle event, UTC and local time, on the shared volume.
gw_event() {
  line="$(date -u +%Y-%m-%dT%H:%M:%SZ) local=$(date +%Y-%m-%dT%H:%M:%S%z) $*"
  echo "$line" >> "$GW_LOG"
  echo "[entrypoint] $line"
  [ -n "${STRESS_LOG_UID:-}" ] && chown "${STRESS_LOG_UID}:${STRESS_LOG_GID:-$STRESS_LOG_UID}" "$GW_LOG" 2>/dev/null || true
}

# ── BACKGROUND process #1: Xvfb ──────────────────────────────────────────
rm -f /tmp/.X1-lock /tmp/.X11-unix/X1
Xvfb :1 -screen 0 1280x800x24 -nolisten tcp &
export DISPLAY=:1

# Wait until Xvfb accepts connections, avoiding a startup race.
for i in $(seq 1 20); do
  xdpyinfo -display :1 >/dev/null 2>&1 && break
  sleep 0.5
done

x11vnc -storepasswd "$VNC_PASSWORD" /tmp/vncpass >/dev/null

# ── BACKGROUND process #2: x11vnc ────────────────────────────────────────
x11vnc -display :1 -rfbauth /tmp/vncpass -rfbport "${VNC_PORT:-5900}" \
       -forever -shared -listen 0.0.0.0 -quiet &

# ── BACKGROUND process #3: window manager (JWM), respawned ───────────────
( while true; do jwm || true; sleep 1; done ) &

# ── BACKGROUND process #4: terminal, respawned ───────────────────────────
# bash reads /root/.bashrc: the case venv is active and the cwd is the case folder.
( cd "$CASE_DIR"
  while true; do
    xterm -geometry 100x24+0-0 -title terminal -bg black -fg white || true
    sleep 1
  done ) &

set +e   # from here on, failures are logged, not fatal

# ── IB Gateway heap (IBGW_JAVA_HEAP) ─────────────────────────────────────
# The launcher reads -Xmx from ibgateway.vmoptions. Rewrite it on every start (the file
# lives in the container layer, so a previous start's change is still there).
VMOPTS=/opt/ibgw/ibgateway.vmoptions
GW_HEAP=${IBGW_JAVA_HEAP:-250m}
if [ "$GW_HEAP" = "auto" ]; then
  sed -i '/^-Xmx/d' "$VMOPTS"                       # JVM default: 25 % of the cgroup limit
elif echo "$GW_HEAP" | grep -Eq '^[0-9]+[kKmMgG]$'; then
  sed -i '/^-Xmx/d' "$VMOPTS"
  if grep -q '^# maximum Java heap size' "$VMOPTS"; then
    sed -i "/^# maximum Java heap size/a -Xmx$GW_HEAP" "$VMOPTS"
  else
    printf -- '-Xmx%s\n' "$GW_HEAP" >> "$VMOPTS"
  fi
else
  gw_event "WARN IBGW_JAVA_HEAP='$GW_HEAP' is not a size like 250m or 'auto'; vmoptions left as is"
fi
GW_XMX=$(grep -m1 '^-Xmx' "$VMOPTS" | sed 's/^-Xmx//'); GW_XMX=${GW_XMX:-auto}
GW_MEM_MAX=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo unknown)   # bytes or "max"

# ── IB Gateway, as a supervised child ────────────────────────────────────
cd /opt/ibgw
./ibgateway &
GW_PID=$!
gw_event "GW_START pid=$GW_PID version=\"$(cat /opt/ibgw/VERSION 2>/dev/null || echo unknown)\" heap=$GW_XMX mem_limit=$GW_MEM_MAX"

# ── stress test (optional) ───────────────────────────────────────────────
# It waits by itself (STRESS_CONNECT_WAIT) until someone logs in over VNC.
STRESS_PID=""
if [ "${STRESS_ENABLED:-0}" = "1" ]; then
  ( cd "$CASE_DIR" && exec python -u "${STRESS_SCRIPT:-gateway_stress_test.py}" ) &
  STRESS_PID=$!
  gw_event "STRESS_START pid=$STRESS_PID script=${STRESS_SCRIPT:-gateway_stress_test.py}"
fi

# docker stop: stop the test first (it writes its summary as "stopped"), then the Gateway.
STOPPING=0
on_stop() {
  STOPPING=1
  gw_event "CONTAINER_STOP signal received"
  [ -n "$STRESS_PID" ] && kill -TERM "$STRESS_PID" 2>/dev/null && wait "$STRESS_PID"
  kill -TERM "$GW_PID" 2>/dev/null
  wait "$GW_PID"
  gw_event "GW_EXIT rc=$? (container stop)"
  exit 0
}
trap on_stop TERM INT

# Wait for the Gateway. `wait` also returns when a trapped signal arrives, so loop
# until the Gateway process is really gone.
while kill -0 "$GW_PID" 2>/dev/null; do
  wait "$GW_PID"
  GW_RC=$?
done
gw_event "GW_EXIT rc=${GW_RC:-unknown} (Gateway process ended on its own)"

# The container outlives the Gateway: the stress test records the crash after
# STRESS_CRASH_AFTER seconds of failed reconnects, and VNC stays up for a look around.
if [ -n "$STRESS_PID" ]; then
  wait "$STRESS_PID"
  gw_event "STRESS_EXIT rc=$?"
fi

if [ "${KEEP_ALIVE_AFTER_GW_EXIT:-1}" = "1" ]; then
  gw_event "KEEP_ALIVE container stays up (docker compose restart to start a new Gateway)"
  while true; do sleep 3600 & wait $!; done
fi
exit "${GW_RC:-1}"
