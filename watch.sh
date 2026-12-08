#!/bin/bash
# claude-lid-awake v3.1 (gpt, expiry, whole)
# Keeps the Mac awake with the lid closed. Two modes, chosen in the menu-bar app:
#  - While AI works (default): only while an AI app the user switched on (Claude, and/or ChatGPT / Codex)
#    is holding a "working" sleep lock. Every other app, and every other moment, sleeps normally.
#  - Whole timer: the flag file "whole" exists, so the Mac stays awake until the timer ends, whatever the AI does.
# Each flag file may carry an expiry (epoch seconds, or "inf"/empty = no cap). An expired flag counts as off,
# so a timer ends on time even if the menu-bar app is closed or crashed.
# Safety, in both modes: sleep is allowed again on low battery (<20% on battery) or any thermal warning.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
STATE=/var/run/claude-lid-awake.state
FLAGDIR="__FLAGDIR__"   # the widget switches: file "claude" / "gpt" / "whole" exists = that switch is on
set_sleep_disabled() {   # $1 = 1 keep awake, 0 normal
  [ "$(cat "$STATE" 2>/dev/null)" = "$1" ] && return
  pmset -a disablesleep "$1" && echo "$1" > "$STATE"
  logger -t claude-lid-awake "disablesleep=$1"
}
flag_live() {   # $1 = flag file. True if it exists and has not expired. Reads digits only, at most 32 bytes.
  [ -f "$1" ] || return 1
  exp=$(head -c 32 "$1" 2>/dev/null | tr -dc '0-9a-z')
  case "$exp" in ""|inf) return 0 ;; esac
  case "$exp" in *[!0-9]*) return 1 ;; esac
  [ "$exp" -gt "$(date +%s)" ]
}
ai_working() {   # true if an AI app the user switched on holds a "working" sleep lock
  apps=""
  { flag_live "$FLAGDIR/claude" || flag_live "$FLAGDIR/enabled"; } && apps="Claude"
  flag_live "$FLAGDIR/gpt" && apps="${apps:+$apps|}ChatGPT|Codex"
  [ -n "$apps" ] && pmset -g assertions | grep -Eq "\\(($apps)\\).*(NoIdleSleepAssertion|PreventUserIdleSystemSleep|PreventSystemSleep)"
}
trap 'pmset -a disablesleep 0; rm -f "$STATE"; exit 0' TERM INT
while true; do
  want=0
  if flag_live "$FLAGDIR/whole" || ai_working; then
    want=1
    batt=$(pmset -g batt)
    pct=$(echo "$batt" | grep -Eo '[0-9]+%' | head -1 | tr -d '%')
    if echo "$batt" | grep -q "Battery Power" && [ -n "$pct" ] && [ "$pct" -lt 20 ]; then want=0; fi
    if pmset -g therm | grep -Eq 'level set to [1-9]|CPU_Speed_Limit[^0-9]*([0-7]?[0-9])$'; then want=0; fi
  fi
  set_sleep_disabled "$want"
  sleep 10
done
