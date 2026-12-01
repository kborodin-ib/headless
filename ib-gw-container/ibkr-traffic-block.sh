#!/usr/bin/env bash
# ibkr-block.sh — temporarily cut IBKR CP Gateway upstream traffic (inbound + outbound)
# and release automatically after a cooldown. Simulates an IBKR-side outage.
#
# Rules live in a dedicated chain (IBKR_BLOCK) in iptables/ip6tables, so cleanup
# never touches the rest of your firewall.

set -uo pipefail

CHAIN="IBKR_BLOCK"
DURATION=300        # seconds
MODE="drop"         # drop | reject
DIRECTION="both"    # both | in | out
REFRESH=30          # re-resolve interval during block (0 = off)
HOSTS=()
STATIC_IPS=()
ACTION="block"
declare -A BLOCKED=()

usage() {
  cat <<EOF
Usage: sudo $(basename "$0") [options] [IP ...]

  -d SECONDS   block duration before auto-release (default: $DURATION)
  -H HOST      hostname to resolve and block, repeatable
               (default: api.ibkr.com when no IP or host is given)
  -m MODE      drop   = packets vanish, gateway hangs until timeout (default)
               reject = TCP reset, gateway fails immediately
  -r SECONDS   re-resolve hosts every N s while blocked, to catch new
               Akamai edge IPs (default: $REFRESH, 0 = off)
  --in-only    block only incoming traffic from the IPs
               (outbound SYNs leave, replies are dropped -> gateway hangs)
  --out-only   block only outgoing traffic to the IPs
               (default: both directions)
  --status     show current block rules and hit counters
  --release    remove all blocks now (e.g. after the script was kill -9'd)
  -h, --help   this help

Examples:
  sudo $(basename "$0")                         # api.ibkr.com, 5 min, DROP
  sudo $(basename "$0") -d 90 -m reject         # 90 s, immediate failures
  sudo $(basename "$0") -d 600 184.29.141.148   # one specific IP, 10 min
  sudo $(basename "$0") --out-only -m reject    # outbound only, immediate failures
  sudo $(basename "$0") --in-only -d 120        # drop replies only, 2 min
EOF
}

log() { printf '[%(%H:%M:%S)T] %s\n' -1 "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

is_v6() { [[ $1 == *:* ]]; }
tool_for() { if is_v6 "$1"; then echo ip6tables; else echo iptables; fi; }

TOOLS=()
detect_tools() {
  command -v iptables  >/dev/null && TOOLS+=(iptables)
  command -v ip6tables >/dev/null && TOOLS+=(ip6tables)
  (( ${#TOOLS[@]} )) || die "iptables not found"
}

setup_chain() {
  local t hook
  for t in "${TOOLS[@]}"; do
    "$t" -N "$CHAIN" 2>/dev/null || true
    for hook in INPUT OUTPUT; do
      "$t" -C "$hook" -j "$CHAIN" 2>/dev/null || "$t" -I "$hook" 1 -j "$CHAIN"
    done
  done
}

show_status() {
  local t
  for t in "${TOOLS[@]}"; do
    echo "== $t =="
    "$t" -nvL "$CHAIN" 2>/dev/null || echo "(no $CHAIN chain — nothing blocked)"
  done
}

release() {
  local t hook
  trap - EXIT INT TERM
  echo
  log "Releasing block. Final hit counters:"
  show_status
  for t in "${TOOLS[@]}"; do
    for hook in INPUT OUTPUT; do
      while "$t" -D "$hook" -j "$CHAIN" 2>/dev/null; do :; done
    done
    "$t" -F "$CHAIN" 2>/dev/null || true
    "$t" -X "$CHAIN" 2>/dev/null || true
  done
  log "All $CHAIN rules removed — traffic restored."
}

kill_conns() {
  local ip=$1
  ss -K dst "$ip" >/dev/null 2>&1 || true
  if command -v conntrack >/dev/null; then
    conntrack -D -d "$ip" >/dev/null 2>&1 || true
    conntrack -D -s "$ip" >/dev/null 2>&1 || true
  fi
}

block_ip() {
  local ip=$1 t
  [[ -n ${BLOCKED[$ip]:-} ]] && return 0
  t=$(tool_for "$ip")
  if [[ ! " ${TOOLS[*]} " == *" $t "* ]]; then
    log "skip $ip ($t not available)"; return 0
  fi

  # Inbound from the IP (always DROP — rejecting inbound makes no sense)
  if [[ $DIRECTION == in || $DIRECTION == both ]]; then
    "$t" -A "$CHAIN" -s "$ip" -j DROP
  fi
  # Outbound to the IP
  if [[ $DIRECTION == out || $DIRECTION == both ]]; then
    if [[ $MODE == reject ]]; then
      "$t" -A "$CHAIN" -d "$ip" -p tcp -j REJECT --reject-with tcp-reset
      "$t" -A "$CHAIN" -d "$ip" -j REJECT
    else
      "$t" -A "$CHAIN" -d "$ip" -j DROP
    fi
  fi

  kill_conns "$ip"
  BLOCKED[$ip]=1
  log "BLOCKED  $ip  (direction: $DIRECTION, $MODE)"
}

resolve() {
  getent ahosts "$1" 2>/dev/null | awk '{print $1}' | sort -u
}

refresh_hosts() {
  local h ip
  for h in "${HOSTS[@]}"; do
    while read -r ip; do
      [[ -n $ip ]] && block_ip "$ip"
    done < <(resolve "$h")
  done
}

# ---- args ----------------------------------------------------------------
while (( $# )); do
  case $1 in
    -d) DURATION=${2:?}; shift 2 ;;
    -H) HOSTS+=("${2:?}"); shift 2 ;;
    -m) MODE=${2:?}; shift 2 ;;
    -r) REFRESH=${2:?}; shift 2 ;;
    --in-only)  DIRECTION=in;  shift ;;
    --out-only) DIRECTION=out; shift ;;
    --status)  ACTION=status; shift ;;
    --release) ACTION=release; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) usage; die "unknown option: $1" ;;
    *)  STATIC_IPS+=("$1"); shift ;;
  esac
done

[[ $DURATION =~ ^[0-9]+$ ]] || die "-d must be seconds"
[[ $REFRESH  =~ ^[0-9]+$ ]] || die "-r must be seconds"
[[ $MODE == drop || $MODE == reject ]] || die "-m must be drop or reject"
if [[ $DIRECTION == in && $MODE == reject ]]; then
  log "note: -m reject only affects outbound; --in-only always DROPs"
fi
(( EUID == 0 )) || die "run as root (sudo)"
detect_tools

case $ACTION in
  status)  show_status; exit 0 ;;
  release) release; exit 0 ;;
esac

if (( ${#HOSTS[@]} == 0 && ${#STATIC_IPS[@]} == 0 )); then
  HOSTS=(api.ibkr.com)
fi

# ---- block ---------------------------------------------------------------
trap release EXIT
trap 'exit 130' INT TERM

setup_chain
for ip in "${STATIC_IPS[@]}"; do block_ip "$ip"; done
refresh_hosts

(( ${#BLOCKED[@]} )) || die "nothing resolved/blocked"
log "Block active for ${DURATION}s. Ctrl+C releases early."

end=$(( SECONDS + DURATION ))
next_refresh=$(( SECONDS + REFRESH ))
while (( SECONDS < end )); do
  printf '\r  remaining: %4ds   blocked IPs: %d ' $(( end - SECONDS )) "${#BLOCKED[@]}"
  sleep 1
  if (( REFRESH > 0 && SECONDS >= next_refresh && ${#HOSTS[@]} > 0 )); then
    printf '\r%60s\r' ''
    refresh_hosts
    next_refresh=$(( SECONDS + REFRESH ))
  fi
done

log "Cooldown finished."
# release runs via EXIT trap
