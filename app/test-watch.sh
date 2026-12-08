#!/bin/bash
# Developer test for watch.sh: runs one pass of the watcher loop against simulated flag files and a stub
# pmset, and checks the disablesleep value it would set. Needs no root and changes nothing on this Mac:
# pmset and logger are replaced by stubs, and the state and flag files live in a temporary folder.
# Usage: app/test-watch.sh [path/to/watch.sh]   (default: the repo's watch.sh)
set -u
cd "$(dirname "$0")/.."
SRC="${1:-watch.sh}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/stub" "$T/flags"
cat > "$T/stub/pmset" <<'ST'
#!/bin/bash
case "$1 $2" in
  "-g assertions") cat "$SIM/assertions" ;;
  "-g batt") cat "$SIM/batt" ;;
  "-g therm") cat "$SIM/therm" ;;
  "-a disablesleep") echo "$3" >> "$SIM/set" ;;
esac
ST
printf '#!/bin/bash\nexit 0\n' > "$T/stub/logger"
chmod 755 "$T/stub/pmset" "$T/stub/logger"
# one pass of the loop, with the stubs first on PATH and every path pointing into $T
sed -e "s|^PATH=.*|PATH=\"$T/stub:/usr/bin:/bin:/usr/sbin:/sbin\"|" \
    -e "s|^STATE=.*|STATE=\"$T/state\"|" \
    -e "s|__FLAGDIR__|$T/flags|" \
    -e "s|^  sleep 10$|  exit 0|" "$SRC" > "$T/watch-once.sh"
grep -q '^  exit 0$' "$T/watch-once.sh" || { echo "FAIL could not make a one-pass copy of $SRC"; exit 1; }
export SIM="$T"
AC=$' -InternalBattery-0 (id=1)\t80%; charged; 0:00 remaining present: true\nNow drawing from \x27AC Power\x27'
BATT_LOW=$'Now drawing from \x27Battery Power\x27\n -InternalBattery-0 (id=1)\t15%; discharging; 0:40 remaining present: true'
BATT_OK=$'Now drawing from \x27Battery Power\x27\n -InternalBattery-0 (id=1)\t64%; discharging; 4:10 remaining present: true'
AC_LOW=$'Now drawing from \x27AC Power\x27\n -InternalBattery-0 (id=1)\t15%; charging; 1:00 remaining present: true'
COOL='Note: No thermal warning level has been recorded'
HOT='Thermal warning level set to 2.'
CLAUDE_BUSY='   pid 812(Claude): [0x0001] 00:02:11 PreventUserIdleSystemSleep named: "Electron"'
CODEX_BUSY='   pid 901(Codex): [0x0002] 00:00:40 NoIdleSleepAssertion named: "working"'
OTHER_BUSY='   pid 77(Music): [0x0003] 00:10:00 PreventUserIdleSystemSleep named: "playing"'
fails=0
# case <name> <expected 0|1> <assertions> <batt> <therm> <flag=content>...
case_() {
  local name="$1" want="$2" as="$3" bt="$4" th="$5"; shift 5
  rm -f "$T"/flags/* "$T/state" "$T/set"
  printf '%s\n' "$as" > "$T/assertions"; printf '%s\n' "$bt" > "$T/batt"; printf '%s\n' "$th" > "$T/therm"
  for f in "$@"; do printf '%s\n' "${f#*=}" > "$T/flags/${f%%=*}"; done
  bash "$T/watch-once.sh"
  local got; got="$(tail -1 "$T/set" 2>/dev/null)"; got="${got:-none}"
  if [ "$got" = "$want" ]; then echo "PASS $name -> disablesleep $got"; else echo "FAIL $name -> wanted $want, got $got"; fails=$((fails + 1)); fi
}
NOW=$(date +%s); SOON=$((NOW + 3600)); PAST=$((NOW - 60))
echo "== $SRC"
case_ "no flags, Claude busy"                         0 "$CLAUDE_BUSY" "$AC" "$COOL"
case_ "AI mode: Claude on, Claude busy"               1 "$CLAUDE_BUSY" "$AC" "$COOL" claude=$SOON
case_ "AI mode: Claude on, Claude idle"               0 "$OTHER_BUSY"  "$AC" "$COOL" claude=$SOON
case_ "AI mode: Claude on, only Codex busy"           0 "$CODEX_BUSY"  "$AC" "$COOL" claude=$SOON
case_ "AI mode: GPT on, Codex busy"                   1 "$CODEX_BUSY"  "$AC" "$COOL" gpt=$SOON
case_ "AI mode: Claude flag expired, Claude busy"     0 "$CLAUDE_BUSY" "$AC" "$COOL" claude=$PAST
case_ "AI mode: Claude infinity, busy"                1 "$CLAUDE_BUSY" "$AC" "$COOL" claude=inf
case_ "AI mode: busy, battery 15% on battery"         0 "$CLAUDE_BUSY" "$BATT_LOW" "$COOL" claude=$SOON
case_ "AI mode: busy, thermal warning"                0 "$CLAUDE_BUSY" "$AC" "$HOT" claude=$SOON
case_ "Whole timer: no AI busy"                       1 "$OTHER_BUSY"  "$AC" "$COOL" whole=$SOON claude=$SOON
case_ "Whole timer: no AI switch on, nothing busy"    1 ""             "$AC" "$COOL" whole=$SOON
case_ "Whole timer: on battery 64%"                   1 ""             "$BATT_OK" "$COOL" whole=$SOON
case_ "Whole timer: expired"                          0 "$CLAUDE_BUSY" "$AC" "$COOL" whole=$PAST
case_ "Whole timer: expired, Claude still on, busy"   1 "$CLAUDE_BUSY" "$AC" "$COOL" whole=$PAST claude=$SOON
case_ "Whole timer: infinity, nothing busy"           1 ""             "$AC" "$COOL" whole=inf
case_ "Whole timer: infinity, battery 15% on battery" 0 ""             "$BATT_LOW" "$COOL" whole=inf
case_ "Whole timer: battery 15% on AC"                1 ""             "$AC_LOW" "$COOL" whole=$SOON
case_ "Whole timer: thermal warning"                  0 ""             "$AC" "$HOT" whole=inf
case_ "Whole timer: garbage in the flag"              0 ""             "$AC" "$COOL" whole=12ab-x
echo
if [ "$fails" -eq 0 ]; then echo "WATCHER ALL PASS"; else echo "WATCHER $fails FAILED"; exit 1; fi
