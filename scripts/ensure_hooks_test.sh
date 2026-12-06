#!/usr/bin/env bash
# Isolated tests for ensure.sh post hooks (ensure.d/). Temp HOME with an unpaired profile, so ensure.sh never
# starts a supervisor. Never touches ~/.whatsapp-bridge or a live bridge.
set -eu
src="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0
assert_eq() { if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "FAIL - $1 (expected $(printf %q "$2"), got $(printf %q "$3"))"; fail=$((fail+1)); fi; }
export HOME="$tmp/home"; root="$HOME/.whatsapp-bridge"
mkdir -p "$root/alice" "$root/ensure.d"
printf '#!/bin/sh\necho "hook ran" >>"$HOME/.whatsapp-bridge/runs"; echo "noise: on stdout"\n' >"$root/ensure.d/10-mark"
printf '#!/bin/sh\necho second >>"$HOME/.whatsapp-bridge/runs"; exit 3\n' >"$root/ensure.d/20-fails"
printf '#!/bin/sh\necho never >>"$HOME/.whatsapp-bridge/runs"\n' >"$root/ensure.d/30-not-executable"
chmod +x "$root/ensure.d/10-mark" "$root/ensure.d/20-fails"

out=$("$src/ensure.sh" alice 2>&1) && rc=0 || rc=$?
assert_eq "exit code unchanged by hooks" 1 "$rc"
assert_eq "ensure output has no hook output" 0 "$(printf '%s\n' "$out" | grep -c 'noise' || true)"
assert_eq "profile line still printed" 1 "$(printf '%s\n' "$out" | grep -c '^alice: blocked' || true)"
assert_eq "hooks run in name order, executables only" "hook ran|second" "$(paste -sd'|' "$root/runs")"
assert_eq "hook stdout goes to ensure.d.log" 1 "$(grep -c 'noise: on stdout' "$root/ensure.d.log")"
assert_eq "failing hook is logged" 1 "$(grep -c 'ensure.d/20-fails exited 3' "$root/ensure.d.log")"

rm -f "$root/runs"
"$src/ensure.sh" --check alice >/dev/null 2>&1 || true
assert_eq "--check runs no hooks" absent "$([ -f "$root/runs" ] && echo present || echo absent)"

rm -rf "$root/ensure.d" "$root/runs"
"$src/ensure.sh" alice >/dev/null 2>&1 || true
assert_eq "no ensure.d is fine" absent "$([ -f "$root/runs" ] && echo present || echo absent)"

[ "$fail" -eq 0 ] && echo "ensure_hooks_test: OK" || { echo "ensure_hooks_test: $fail FAILED"; exit 1; }
