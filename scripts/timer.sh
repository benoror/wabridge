#!/usr/bin/env bash
# Bridge health timer. Every INTERVAL seconds (default 300) runs ensure.sh for the given profiles
# (default: the lines of ~/.whatsapp-bridge/autostart; idempotent: starts a down bridge, never
# restarts a running one, never starts a logged-out profile that has not been re-paired), writes
# ~/.whatsapp-bridge/timer.check (JSON, rewritten every pass = the timer's own heartbeat), and
# alerts on change: one line in timer-alerts.log plus, if ALERT_PROFILE is set, a text-free POST
# to that profile's webhook (webhook_url / webhook_key files in its profile dir). Payload keys:
#   {"profile":"<ALERT_PROFILE>","alert":"bridge-timer","bad":[...],"recovered":[...],"count":0,
#    "chats":[],"check_path":"...","states":{"alice":"ok","bob":"logged_out",...}}
# states: ok | logged_out (no supervisor / supervisor alive) | parked (supervisor parked on logout) |
#         stream_replaced | stale | down | blocked | missing | unknown.
# It alerts when the set of bad profiles changes (including recoveries) or a profile newly needs a
# re-pair (logged_out / parked). No repeats while a state persists. State lives in timer.alert.sig
# (line 1 = bad set, line 2 = re-pair set) and advances only after a 2xx POST, so a failed POST is
# retried on the next pass.
# Settings come from the environment, or from ~/.whatsapp-bridge/timer.env (KEY=value lines, only
# ALERT_PROFILE, INTERVAL and TIMER_PASS_HOOK are read; the environment wins), so a bare
# scripts/timer.sh start picks up the same config as a supervised one.
# Optional hook: TIMER_PASS_HOOK=/path/to/executable is started detached after every pass
# (not with --once). Its output and exit code are ignored; it must exit quickly or take its own lock.
# Safe to start more than once: a second copy exits at once if the lock is held.
#   Start: ALERT_PROFILE=alice setsid nohup scripts/timer.sh [profile ...] >/dev/null 2>&1 &
#   Stop:  pkill -TERM -P "$(cat ~/.whatsapp-bridge/timer.pid)" sleep; kill "$(cat ~/.whatsapp-bridge/timer.pid)"
#   Once:  scripts/timer.sh --once [profile ...]   (one pass, no alert POST, alert state untouched)
set -u
root="$HOME/.whatsapp-bridge"; here="$(cd "$(dirname "$0")" && pwd)"
cfg() { # KEY -> value from timer.env (last assignment wins); empty when absent
  sed -nE "s/^[[:space:]]*(export[[:space:]]+)?$1=(.*)$/\2/p" "$root/timer.env" 2>/dev/null | tail -n 1 | sed -E 's/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/'
}
interval="${INTERVAL:-$(cfg INTERVAL)}"; interval="${interval:-300}"
alert_profile="${ALERT_PROFILE:-$(cfg ALERT_PROFILE)}"; hook="${TIMER_PASS_HOOK:-$(cfg TIMER_PASS_HOOK)}"
once=0; [ "${1:-}" = "--once" ] && { once=1; shift; }
profiles=("$@")
if [ ${#profiles[@]} -eq 0 ] && [ -f "$root/autostart" ]; then
  mapfile -t profiles < <(grep -vE '^\s*(#|$)' "$root/autostart")
fi
[ ${#profiles[@]} -gt 0 ] || { echo "usage: timer.sh [--once] profile... (or list them in $root/autostart)" >&2; exit 2; }
if [ $once -eq 0 ]; then
  exec 8>"$root/timer.run.lock"
  flock -n 8 || { echo "timer already running (pid $(cat "$root/timer.pid" 2>/dev/null))"; exit 0; }
  echo $$ >"$root/timer.pid"
  trap 'rm -f "$root/timer.pid"; exit 0' TERM INT
fi
sigf="$root/timer.alert.sig"
last_sig=$(sed -n 1p "$sigf" 2>/dev/null || true)
last_rep=$(sed -n 2p "$sigf" 2>/dev/null || true)
classify() { # ensure output -> "profile state" lines
  printf '%s\n' "$1" | sed -nE 's/^([a-z0-9_-]+): (.*)$/\1 \2/p' | while read -r p rest; do
    case "$rest" in
      ok*|started*) s=ok ;;   # incl. "started but not connected within 20s": next pass shows stale if it stays down
      "not ok (logged_out; supervisor "*parked*) s=parked ;;
      "not ok (logged_out"*|"blocked (no session.db"*) s=logged_out ;;
      "not ok (stream_replaced"*) s=stream_replaced ;;
      stale*) s=stale ;; down*) s=down ;; blocked*) s=blocked ;; *) s=unknown ;;
    esac
    echo "$p $s"
  done
}
while :; do
  out=$("$here/ensure.sh" "${profiles[@]}" 2>&1 8>&- </dev/null); rc=$?
  cls=$(classify "$out")
  for p in "${profiles[@]}"; do printf '%s\n' "$cls" | grep -q "^$p " || cls="$cls"$'\n'"$p missing"; done
  bad=$(printf '%s\n' "$cls" | awk 'NF==2 && $2!="ok"{print $1}' | sort | tr '\n' ' ' | sed 's/ $//')
  rep=$(printf '%s\n' "$cls" | awk '$2=="logged_out"||$2=="parked"{print $1}' | sort | tr '\n' ' ' | sed 's/ $//')
  states=$(printf '%s\n' "$cls" | awk 'NF==2{printf "%s=%s ", $1, $2}' | sed 's/ $//')
  TIMER_OUT="$out" python3 - "$root/timer.check" "$rc" "$bad" "$$" "$interval" "$states" <<'PY'
import json,sys,os,datetime as d
path,rc,bad,pid,iv,states=sys.argv[1:7]
lines=[l for l in os.environ.get("TIMER_OUT","").splitlines() if l.strip()]
res={l.split(":",1)[0]:l.split(":",1)[1].strip() for l in lines if ":" in l}
doc={"ts":d.datetime.now().astimezone().isoformat(timespec="seconds"),"ok":rc=="0" and not bad,
     "bad":bad.split() if bad else [],"states":dict(s.split("=",1) for s in states.split()),
     "pid":int(pid),"interval_s":int(float(iv)),"results":res}
tmp=path+".tmp"; json.dump(doc,open(tmp,"w"),indent=1); os.replace(tmp,path)
PY
  if [ $once -eq 0 ] && [ -n "$hook" ] && [ -x "$hook" ]; then
    ( setsid "$hook" >/dev/null 2>&1 </dev/null 8>&- 9>&- & )
  fi
  if [ "$bad" != "$last_sig" ] || [ "$rep" != "$last_rep" ]; then
    recovered=$(for p in $last_sig; do case " $bad " in *" $p "*) ;; *) echo "$p";; esac; done | tr '\n' ' ' | sed 's/ $//')
    line="$(date '+%F %T') bad: ${bad:-none}; recovered: ${recovered:-none}; states: $states"
    ok=1; code=-
    if [ $once -eq 0 ] && [ -n "$alert_profile" ]; then
      body=$(python3 -c 'import json,sys; print(json.dumps({"profile":sys.argv[5],"alert":"bridge-timer","bad":sys.argv[1].split(),"recovered":sys.argv[2].split(),"count":0,"chats":[],"check_path":sys.argv[3],"states":dict(s.split("=",1) for s in sys.argv[4].split())}))' "$bad" "$recovered" "$root/timer.check" "$states" "$alert_profile")
      url=$(cat "$root/$alert_profile/webhook_url" 2>/dev/null); key=$(cat "$root/$alert_profile/webhook_key" 2>/dev/null)
      code=000
      [ -n "$url" ] && code=$(curl -s -o /dev/null -w '%{http_code}' -m 20 -X POST -H 'Content-Type: application/json' \
          ${key:+-H "Authorization: Bearer $key"} --data "$body" "$url" 2>/dev/null)
      case "$code" in 2??) ;; *) ok=0 ;; esac
      unset url key
    fi
    if [ $ok -eq 1 ]; then
      echo "$line" >>"$root/timer-alerts.log"
      last_sig="$bad"; last_rep="$rep"
      [ $once -eq 0 ] && printf '%s\n%s\n' "$bad" "$rep" >"$sigf"
    else
      echo "$line (POST failed: http ${code}; retry next pass)" >>"$root/timer-alerts.log"
    fi
  fi
  [ $once -eq 1 ] && exit $rc
  sleep "$interval" 8>&- 9>&- & wait $!
done
