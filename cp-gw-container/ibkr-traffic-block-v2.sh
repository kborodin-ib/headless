#!/usr/bin/env bash
# ibkr-traffic-block.sh — temporarily cut IBKR CP Gateway upstream traffic (inbound + outbound)
# and release automatically after a cooldown. Simulates an IBKR-side outage.
#
# Every IP ever resolved (or given by hand) is recorded in a list file. On each run
# the script loads that list, resolves the hosts again, appends only IPs that are
# not yet on the list, and blocks every IP on the list.
#
# Rules live in a dedicated chain (IBKR_BLOCK) in iptables/ip6tables, hooked into
# INPUT, OUTPUT and FORWARD (FORWARD covers gateways running in Docker containers).
# Cleanup never touches the rest of your firewall.

set -uo pipefail

CHAIN="IBKR_BLOCK"
HOOKS=(INPUT OUTPUT FORWARD)
LIST_FILE="/var/lib/ibkr-block/ips.list"
DURATION=300        # seconds
MODE="drop"         # drop | reject
DIRECTION="both"    # both | in | out
REFRESH=30          # re-resolve interval during block (0 = off)
RESOLVE=1           # 0 = block only what is already on the list
HOSTS=()
STATIC_IPS=()
ACTION="block"
declare -A BLOCKED=()   # IPs with rules in the chain (this run)
declare -A KNOWN=()     # IPs on the list file

usage() {
  cat <<EOF
Usage: sudo $(basename "$0") [options] [IP ...]

  -d SECONDS   block duration before auto-release (default: $DURATION)
  -H HOST      hostname to resolve, repeatable
               (default: api.ibkr.com when no IP or host is given)
  -f FILE      IP list file (default: $LIST_FILE)
  -m MODE      drop   = packets vanish, gateway hangs until timeout (default)
               reject = TCP reset, gateway fails immediately
  -r SECONDS   re-resolve hosts every N s while blocked and add new IPs
               to the list (default: $REFRESH, 0 = off)
  --no-resolve block only the IPs already on the list, no DNS lookups
  --in-only    block only incoming traffic from the IPs
               (outbound SYNs leave, replies are dropped -> gateway hangs)
  --out-only   block only outgoing traffic to the IPs
               (default: both directions)
  --list       show the recorded IPs and exit
  --status     show current block rules and hit counters
  --release    remove all blocks now (e.g. after the script was kill -9'd)
  -h, --help   this help

List file format (one IP per line, '#' starts a comment):
  IP<TAB>SOURCE<TAB>FIRST_SEEN

Examples:
  sudo $(basename "$0")                         # api.ibkr.com + list, 5 min, DROP
  sudo $(basename "$0") -d 90 -m reject         # 90 s, immediate failures
  sudo $(basename "$0") -d 600 184.29.141.148   # add IP to list, block list, 10 min
  sudo $(basename "$0") --no-resolve            # block recorded IPs only
  sudo $(basename "$0") --list                  # show recorded IPs
EOF
}

log() { printf '[%(%H:%M:%S)T] %s\n' -1 "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

is_v6() { [[ $1 == *:* ]]; }
is_ip() { [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ || $1 =~ ^[0-9a-fA-F:]+$ && $1 == *:* ]]; }
tool_for() { if is_v6 "$1"; then echo ip6tables; else echo iptables; fi; }

TOOLS=()
detect_tools() {
  command -v iptables  >/dev/null && TOOLS+=(iptables)
  command -v ip6tables >/dev/null && TOOLS+=(ip6tables)
  (( ${#TOOLS[@]} )) || die "iptables not found"
}

# ---- IP list ---------------------------------------------------------------

load_list() {
  local ip _rest
  [[ -f $LIST_FILE ]] || return 0
  while read -r ip _rest; do
    [[ -z $ip || $ip == \#* ]] && continue
    if is_ip "$ip"; then
      KNOWN[$ip]=1
    else
      log "list: ignoring invalid entry '$ip'"
    fi
  done < "$LIST_FILE"
  log "Loaded ${#KNOWN[@]} IP(s) from $LIST_FILE"
}

init_list() {
  mkdir -p "$(dirname "$LIST_FILE")" || die "cannot create $(dirname "$LIST_FILE")"
  if [[ ! -f $LIST_FILE ]]; then
    printf '# IBKR IPs recorded by %s\n# IP\tSOURCE\tFIRST_SEEN\n' "$(basename "$0")" > "$LIST_FILE" \
      || die "cannot write $LIST_FILE"
    chmod 644 "$LIST_FILE"
  fi
}

# Add an IP to the list if it is not there yet. Returns 0 if it was new.
record_ip() {
  local ip=$1 src=$2
  is_ip "$ip" || { log "skip invalid address '$ip'"; return 1; }
  [[ -n ${KNOWN[$ip]:-} ]] && return 1
  printf '%s\t%s\t%(%F %T)T\n' "$ip" "$src" -1 >> "$LIST_FILE" || die "cannot write $LIST_FILE"
  KNOWN[$ip]=1
  log "NEW      $ip  (from $src) — added to list"
  return 0
}

show_list() {
  if [[ ! -f $LIST_FILE ]]; then
    echo "(no list yet: $LIST_FILE)"
    return
  fi
  if command -v column >/dev/null; then
    grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$LIST_FILE" | column -t -s $'\t'
  else
    grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$LIST_FILE"
  fi
  echo "-- $(grep -cv -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$LIST_FILE") IP(s) in $LIST_FILE"
}

resolve() {
  getent ahosts "$1" 2>/dev/null | awk '{print $1}' | sort -u
}

# Resolve every host; record IPs not yet on the list. Sets NEW_COUNT.
# Runs in the current shell (no $(...)), so KNOWN updates are kept.
NEW_COUNT=0
collect_hosts() {
  local h ip
  NEW_COUNT=0
  (( RESOLVE )) || return 0
  for h in "${HOSTS[@]}"; do
    while read -r ip; do
      [[ -n $ip ]] && record_ip "$ip" "$h" && NEW_COUNT=$((NEW_COUNT + 1))
    done < <(resolve "$h")
  done
  return 0
}

# ---- firewall --------------------------------------------------------------

setup_chain() {
  local t hook
  for t in "${TOOLS[@]}"; do
    "$t" -N "$CHAIN" 2>/dev/null || true
    for hook in "${HOOKS[@]}"; do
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
    for hook in "${HOOKS[@]}"; do
      while "$t" -D "$hook" -j "$CHAIN" 2>/dev/null; do :; done
    done
    "$t" -F "$CHAIN" 2>/dev/null || true
    "$t" -X "$CHAIN" 2>/dev/null || true
  done
  log "All $CHAIN rules removed — traffic restored. List kept: $LIST_FILE"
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

block_known() {
  local ip
  for ip in "${!KNOWN[@]}"; do block_ip "$ip"; done
}

# ---- args ------------------------------------------------------------------
while (( $# )); do
  case $1 in
    -d) DURATION=${2:?}; shift 2 ;;
    -H) HOSTS+=("${2:?}"); shift 2 ;;
    -f) LIST_FILE=${2:?}; shift 2 ;;
    -m) MODE=${2:?}; shift 2 ;;
    -r) REFRESH=${2:?}; shift 2 ;;
    --no-resolve) RESOLVE=0; shift ;;
    --in-only)  DIRECTION=in;  shift ;;
    --out-only) DIRECTION=out; shift ;;
    --list)    ACTION=list; shift ;;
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

if [[ $ACTION == list ]]; then show_list; exit 0; fi

(( EUID == 0 )) || die "run as root (sudo)"
detect_tools

case $ACTION in
  status)  show_status; exit 0 ;;
  release) release; exit 0 ;;
esac

if (( RESOLVE && ${#HOSTS[@]} == 0 )); then
  HOSTS=(api.ibkr.com)
fi

# ---- collect ---------------------------------------------------------------
init_list
load_list

for ip in "${STATIC_IPS[@]}"; do record_ip "$ip" manual || true; done
collect_hosts
if (( RESOLVE )); then
  log "Resolved ${HOSTS[*]} — $NEW_COUNT new IP(s) from DNS, ${#KNOWN[@]} on list"
else
  log "DNS lookups skipped (--no-resolve) — ${#KNOWN[@]} IP(s) on list"
fi

(( ${#KNOWN[@]} )) || die "list is empty and nothing resolved — nothing to block"

# ---- block -----------------------------------------------------------------
trap release EXIT
trap 'exit 130' INT TERM

setup_chain
block_known
log "Block active for ${DURATION}s on ${#BLOCKED[@]} IP(s). Ctrl+C releases early."

end=$(( SECONDS + DURATION ))
next_refresh=$(( SECONDS + REFRESH ))
while (( SECONDS < end )); do
  printf '\r  remaining: %4ds   blocked IPs: %d ' $(( end - SECONDS )) "${#BLOCKED[@]}"
  sleep 1
  if (( RESOLVE && REFRESH > 0 && SECONDS >= next_refresh )); then
    printf '\r%60s\r' ''
    collect_hosts
    (( NEW_COUNT > 0 )) && block_known
    next_refresh=$(( SECONDS + REFRESH ))
  fi
done

log "Cooldown finished."
# release runs via EXIT trap
