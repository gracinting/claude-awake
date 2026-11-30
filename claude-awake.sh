#!/bin/bash
# claude-awake — keep a Mac awake (even with the lid closed) while Claude Code is working.
#
# Works for any Claude Code session: the Claude desktop app, the VS Code extension,
# and the `claude` CLI all run a process whose executable is named `claude`.
#
# Usage:
#   claude-awake run      # daemon loop (launchd runs this as root)
#   claude-awake check    # one dry-run evaluation, no root needed
#   claude-awake status   # show what the daemon is currently doing
#
# Written for macOS /bin/bash 3.2 (no bash-4 features).

# ---------- settings (override in /etc/claude-awake.conf) ----------
INTERVAL=30          # seconds between checks
CPU_THRESHOLD=2      # % of one core the Claude process tree must use to count as "working"
                     # (an idle session measured 0.2–1.2%)
IDLE_GRACE=900       # keep awake this many seconds after the last sign of work; covers
                     # long model "thinking" waits, when Claude uses almost no CPU
ALWAYS_WHILE_OPEN=0  # 1 = any open Claude session keeps the Mac awake, busy or not
MIN_BATTERY=25       # on battery, give up below this % (0 = never give up)
AC_ONLY=0            # 1 = only keep awake while plugged in
STATUS_FILE=/var/run/claude-awake.status
# On/off switch. install.sh makes this folder owned by you, so the menu bar app
# (running as you, not root) can flip it without sudo.
CONTROL_DIR="/Library/Application Support/claude-awake"
[ -r /etc/claude-awake.conf ] && . /etc/claude-awake.conf
MODE_FILE="$CONTROL_DIR/mode"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

# Prints "on" or "off". Anything other than "off" (including a missing file)
# means on. The file is user-writable, so it is only ever compared, never sourced.
read_mode() {
  m=$(head -c 16 "$MODE_FILE" 2>/dev/null | tr -cd 'a-z')
  [ "$m" = off ] && echo off || echo on
}

# Waits up to $1 seconds, but returns early if the mode file changes, so the
# menu bar toggle takes effect within ~2 seconds.
nap() {
  waited=0; start_mode=$(read_mode)
  while [ "$waited" -lt "$1" ]; do
    sleep 2; waited=$((waited + 2))
    [ "$(read_mode)" != "$start_mode" ] && return
  done
}

# Prints "<sessions> <total_cpu_seconds> <busy>" for every `claude` process plus all
# of its descendants (shells, builds, tests that Claude started). `ps -S` adds the
# CPU time of finished children to their parent, so short commands still count.
# <busy> is 1 when a session has a `caffeinate` child: the CLI / VS Code extension
# starts one while a turn is running, even when it is just waiting on the model.
claude_cpu() {
  ps -axS -o pid=,ppid=,time=,args= | awk '
    function secs(t,   n, p, d, s) {
      d = 0
      if (index(t, "-")) { split(t, p, "-"); d = p[1]; t = p[2] }
      n = split(t, p, ":"); s = 0
      if (n == 3) s = p[1]*3600 + p[2]*60 + p[3]
      else if (n == 2) s = p[1]*60 + p[2]
      else s = p[1]
      return s + d*86400
    }
    {
      pid = $1; ppid[pid] = $2; cpu[pid] = secs($3)
      args = $0; sub(/^ *[0-9]+ +[0-9]+ +[^ ]+ +/, "", args); cmd[pid] = args
      # The executable is named exactly `claude` (desktop app, VS Code, CLI),
      # or it is an npm install of @anthropic-ai/claude-code. This does not
      # match `claude-awake` or the desktop app shell "Claude".
      if (args ~ /(^|\/)claude( |$)/ || args ~ /@anthropic-ai\/claude-code\//) { mark[pid] = 1; isroot[pid] = 1 }
    }
    END {
      # Count sessions, not processes: a wrapper (e.g. the desktop app launcher)
      # and the claude it starts are one session.
      roots = 0
      for (p in isroot) if (!(ppid[p] in isroot)) roots++
      changed = 1
      while (changed) {
        changed = 0
        for (p in ppid) if (!(p in mark) && (ppid[p] in mark)) { mark[p] = 1; changed = 1 }
      }
      total = 0; busy = 0
      for (p in mark) { total += cpu[p]; if (cmd[p] ~ /(^|\/)caffeinate /) busy = 1 }
      printf "%d %.2f %d\n", roots + 0, total, busy
    }'
}

on_ac()      { pmset -g batt | grep -q "AC Power"; }
battery_pct(){ pmset -g batt | grep -Eo '[0-9]+%' | head -1 | tr -d '%'; }
lid_closed() { ioreg -r -k AppleClamshellState -d 4 2>/dev/null | grep -q '"AppleClamshellState" = Yes'; }
sleep_disabled_now() { pmset -g | grep -q 'SleepDisabled[[:space:]]*1'; }

set_awake() {  # $1 = 1 (stay awake) or 0 (normal sleep)
  if [ "$1" = 1 ]; then pmset -a disablesleep 1; else pmset -a disablesleep 0; fi
}

# Returns a reason string on stdout if power conditions forbid staying awake.
power_veto() {
  if on_ac; then return 0; fi
  if [ "$AC_ONLY" = 1 ]; then echo "on battery and AC_ONLY=1"; return 0; fi
  b=$(battery_pct)
  if [ -n "$b" ] && [ "$MIN_BATTERY" -gt 0 ] && [ "$b" -lt "$MIN_BATTERY" ]; then
    echo "battery ${b}% < ${MIN_BATTERY}%"
  fi
}

write_status() {
  { echo "updated:   $(date '+%Y-%m-%d %H:%M:%S')"
    echo "mode:      $(read_mode)"
    echo "awake:     $1"
    echo "reason:    $2"
    echo "claude:    $3 session process(es)"
    echo "lid:       $(lid_closed && echo closed || echo open)"
    echo "power:     $(on_ac && echo AC || echo "battery $(battery_pct)%")"
  } > "$STATUS_FILE.tmp" && mv "$STATUS_FILE.tmp" "$STATUS_FILE" && chmod 644 "$STATUS_FILE"
}

cmd_run() {
  if [ "$(id -u)" != 0 ]; then echo "run must be started as root (install.sh sets this up)" >&2; exit 1; fi

  awake=0
  set_awake 0                       # start clean, in case a previous run crashed
  trap 'log "stopping; restoring normal sleep"; set_awake 0; rm -f "$STATUS_FILE"; exit 0' TERM INT HUP

  read roots prev_cpu busy <<EOF
$(claude_cpu)
EOF
  last_active=0; prev_time=$(date +%s); mode=$(read_mode)
  log "started (mode=$mode interval=${INTERVAL}s threshold=${CPU_THRESHOLD}% grace=${IDLE_GRACE}s)"
  write_status no "starting" "$roots"

  while true; do
    nap "$INTERVAL"
    now=$(date +%s)
    new_mode=$(read_mode)
    if [ "$new_mode" != "$mode" ]; then log "switched $new_mode from the menu bar"; mode=$new_mode; fi
    read roots cpu busy <<EOF
$(claude_cpu)
EOF
    # % of one core used since the last check (which may be early, after a
    # toggle). A negative delta (a session exited and its CPU time left the
    # total) counts as no activity.
    elapsed=$((now - prev_time)); [ "$elapsed" -lt 1 ] && elapsed=1
    pct=$(awk -v a="$cpu" -v b="$prev_cpu" -v i="$elapsed" 'BEGIN{d=a-b; if(d<0)d=0; printf "%d", d*100/i}')
    prev_cpu=$cpu; prev_time=$now

    if [ "$roots" -gt 0 ] && { [ "$pct" -ge "$CPU_THRESHOLD" ] || [ "$busy" = 1 ] || [ "$ALWAYS_WHILE_OPEN" = 1 ]; }; then
      last_active=$now
    fi

    want=0; reason="no Claude activity"
    if [ "$roots" -gt 0 ] && [ $((now - last_active)) -lt "$IDLE_GRACE" ]; then
      want=1; reason="Claude working (${pct}% CPU now; idle for $((now - last_active))s)"
    elif [ "$roots" -gt 0 ]; then
      reason="Claude open but idle for over ${IDLE_GRACE}s"
    fi
    if [ "$mode" = off ]; then
      want=0; reason="turned off"
    elif [ "$want" = 1 ]; then
      veto=$(power_veto)
      if [ -n "$veto" ]; then want=0; reason="blocked: $veto"; fi
    fi

    if [ "$want" != "$awake" ]; then
      set_awake "$want"; awake=$want
      log "$( [ "$want" = 1 ] && echo "KEEPING AWAKE" || echo "allowing sleep" ) — $reason"
    elif [ "$awake" = 1 ] && ! sleep_disabled_now; then
      set_awake 1                   # someone else reset it; keep our promise
    fi
    write_status "$( [ "$awake" = 1 ] && echo yes || echo no )" "$reason" "$roots"
  done
}

cmd_check() {
  echo "Sampling Claude CPU for 5 seconds…"
  read r1 c1 b1 <<EOF
$(claude_cpu)
EOF
  sleep 5
  read r2 c2 b2 <<EOF
$(claude_cpu)
EOF
  pct=$(awk -v a="$c2" -v b="$c1" 'BEGIN{d=a-b; if(d<0)d=0; printf "%d", d*100/5}')
  echo "claude processes : $r2"
  echo "tree CPU         : ${pct}% of one core (threshold ${CPU_THRESHOLD}%)"
  echo "turn in progress : $( [ "$b2" = 1 ] && echo "yes (caffeinate child)" || echo "not signalled")"
  echo "lid              : $(lid_closed && echo closed || echo open)"
  echo "power            : $(on_ac && echo AC || echo "battery $(battery_pct)%")"
  echo "mode             : $(read_mode)"
  veto=$(power_veto)
  [ "$(read_mode)" = off ] && veto="turned off"
  echo "power veto       : ${veto:-none}"
  echo "SleepDisabled    : $(sleep_disabled_now && echo 1 || echo 0)"
  if [ "$r2" -gt 0 ] && { [ "$pct" -ge "$CPU_THRESHOLD" ] || [ "$b2" = 1 ]; } && [ -z "$veto" ]; then
    echo "=> daemon would KEEP AWAKE"
  else
    echo "=> daemon would allow sleep (after any grace period)"
  fi
}

cmd_status() {
  if [ -r "$STATUS_FILE" ]; then cat "$STATUS_FILE"
  else echo "daemon not running (no $STATUS_FILE). Install with ./install.sh"; fi
}

case "${1:-}" in
  run)    cmd_run ;;
  check)  cmd_check ;;
  status) cmd_status ;;
  *) echo "usage: claude-awake {run|check|status}" >&2; exit 2 ;;
esac
