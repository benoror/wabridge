#!/usr/bin/env bash
# Isolated tests for timer.sh: temp HOME, a stub ensure.sh and a stub curl on PATH. Never touches
# ~/.whatsapp-bridge, a live bridge or a real webhook.
set -eu
src="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d)
fail=0
trap 'kill "$tpid" 2>/dev/null || true; rm -rf "$tmp"' EXIT
tpid=
assert_eq() { if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "FAIL - $1 (expected $(printf %q "$2"), got $(printf %q "$3"))"; fail=$((fail+1)); fi; }

export HOME="$tmp/home"; root="$HOME/.whatsapp-bridge"
mkdir -p "$root/alice" "$tmp/bin" "$tmp/scripts"
printf 'alice\nbob\n' >"$root/autostart"
echo "http://127.0.0.1:9/hook" >"$root/alice/webhook_url"
cp "$src/timer.sh" "$tmp/scripts/timer.sh"

# Stub ensure.sh: prints the lines found in $root/ensure.out and counts passes.
cat >"$tmp/scripts/ensure.sh" <<'STUB'
#!/usr/bin/env bash
echo x >>"$HOME/.whatsapp-bridge/passes"
cat "$HOME/.whatsapp-bridge/ensure.out"
STUB
# Stub curl: records the JSON body, answers with the code in $root/curl.code.
cat >"$tmp/bin/curl" <<'STUB'
#!/usr/bin/env bash
body=; while [ $# -gt 0 ]; do [ "$1" = "--data" ] && body=$2; shift; done
printf '%s\n' "$body" >>"$HOME/.whatsapp-bridge/posts.jsonl"
cat "$HOME/.whatsapp-bridge/curl.code"
STUB
cat >"$tmp/hook.sh" <<'STUB'
#!/usr/bin/env bash
echo hook >>"$HOME/.whatsapp-bridge/hook.runs"
STUB
chmod +x "$tmp/scripts/ensure.sh" "$tmp/bin/curl" "$tmp/hook.sh"
export PATH="$tmp/bin:$PATH"

: >"$root/passes"; : >"$root/posts.jsonl"
passes() { wc -l <"$root/passes" | tr -d ' '; }
posts() { wc -l <"$root/posts.jsonl" | tr -d ' '; }
wait_pass() { # wait for two more passes so the state change has been judged
  local n; n=$(passes); for _ in $(seq 1 100); do [ "$(passes)" -ge $((n+2)) ] && return 0; sleep 0.1; done
}
last_key() { tail -n 1 "$root/posts.jsonl" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d[sys.argv[1]] if not isinstance(d[sys.argv[1]],(list,dict)) else json.dumps(d[sys.argv[1]],sort_keys=True))' "$1"; }

echo 200 >"$root/curl.code"
printf 'alice: ok state=connected\nbob: started state=connected\n' >"$root/ensure.out"
ALERT_PROFILE=alice INTERVAL=0.2 TIMER_PASS_HOOK="$tmp/hook.sh" setsid "$tmp/scripts/timer.sh" >/dev/null 2>/dev/null &
tpid=$!
wait_pass
assert_eq "all ok: no POST" 0 "$(posts)"
assert_eq "profiles come from autostart" "ok" "$(python3 -c 'import json;print(json.load(open("'"$root"'/timer.check"))["states"]["bob"])')"
assert_eq "pass hook runs" 1 "$([ -s "$root/hook.runs" ] && echo 1 || echo 0)"

printf 'alice: ok state=connected\nbob: not ok (logged_out; supervisor 7 alive state=logged_out)\n' >"$root/ensure.out"
wait_pass
assert_eq "logged_out: one POST" 1 "$(posts)"
assert_eq "payload alert" bridge-timer "$(last_key alert)"
assert_eq "payload profile is ALERT_PROFILE" alice "$(last_key profile)"
assert_eq "payload bad" '["bob"]' "$(last_key bad)"
assert_eq "payload recovered" '[]' "$(last_key recovered)"
assert_eq "payload count" 0 "$(last_key count)"
assert_eq "payload chats" '[]' "$(last_key chats)"
assert_eq "payload states" '{"alice": "ok", "bob": "logged_out"}' "$(last_key states)"
assert_eq "payload check_path" "$root/timer.check" "$(last_key check_path)"
wait_pass
assert_eq "state persists: no repeat POST" 1 "$(posts)"

printf 'alice: ok state=connected\nbob: not ok (logged_out; supervisor 7 parked since x)\n' >"$root/ensure.out"
wait_pass
assert_eq "logged_out to parked: re-pair set unchanged, bad set unchanged: no POST" 1 "$(posts)"

printf 'alice: ok state=connected\nbob: ok state=connected\n' >"$root/ensure.out"
wait_pass
assert_eq "recovery: second POST" 2 "$(posts)"
assert_eq "recovery lists recovered" '["bob"]' "$(last_key recovered)"
assert_eq "recovery bad empty" '[]' "$(last_key bad)"

echo 500 >"$root/curl.code"
printf 'alice: stale hb_age=900s\nbob: ok state=connected\n' >"$root/ensure.out"
wait_pass; wait_pass
assert_eq "failed POST is retried each pass" 1 "$([ "$(posts)" -ge 4 ] && echo 1 || echo 0)"
assert_eq "failed POST leaves sig unchanged" "" "$(sed -n 1p "$root/timer.alert.sig" | tr -d '\n')"
echo 200 >"$root/curl.code"
wait_pass
assert_eq "retry succeeds and advances sig" alice "$(sed -n 1p "$root/timer.alert.sig")"
assert_eq "stale state" stale "$(python3 -c 'import json;print(json.load(open("'"$root"'/timer.check"))["states"]["alice"])')"

kill "$tpid" 2>/dev/null || true; wait "$tpid" 2>/dev/null || true; tpid=
# Settings from timer.env (no environment variables): same payload profile, hook and interval.
rm -f "$root/timer.alert.sig" "$root/hook.runs"; : >"$root/posts.jsonl"
printf '# fleet settings\nALERT_PROFILE=alice\nINTERVAL=0.2\nTIMER_PASS_HOOK="%s"\nIGNORED=1\n' "$tmp/hook.sh" >"$root/timer.env"
printf 'alice: ok state=connected\nbob: down\n' >"$root/ensure.out"
setsid "$tmp/scripts/timer.sh" >/dev/null 2>&1 &
tpid=$!
wait_pass
assert_eq "timer.env: POST to ALERT_PROFILE" alice "$(last_key profile)"
assert_eq "timer.env: pass hook runs" 1 "$([ -s "$root/hook.runs" ] && echo 1 || echo 0)"
kill "$tpid" 2>/dev/null || true; wait "$tpid" 2>/dev/null || true; tpid=
rm -f "$root/timer.env"
# Without ALERT_PROFILE: log only, never POSTs.
rm -f "$root/timer.alert.sig"; : >"$root/posts.jsonl"; rm -f "$root/timer-alerts.log"
printf 'alice: down\nbob: ok state=connected\n' >"$root/ensure.out"
INTERVAL=0.2 setsid "$tmp/scripts/timer.sh" >/dev/null 2>/dev/null &
tpid=$!
wait_pass
assert_eq "no ALERT_PROFILE: no POST" 0 "$(posts)"
assert_eq "no ALERT_PROFILE: alert logged" 1 "$(grep -c 'bad: alice' "$root/timer-alerts.log")"

[ "$fail" -eq 0 ] && echo "timer_test: OK" || { echo "timer_test: $fail FAILED"; exit 1; }
