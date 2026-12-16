#!/usr/bin/env bash
# Pre-restart soak: go vet + the replay suite (testdata/replay/*.json, sanitized fixtures driven
# through the real inbound path) + the full test suite. Touches no live profile, no network
# besides loopback test servers. Run it before restarting any live profile:
#   scripts/soak.sh && go build -o wabridge.new . && mv wabridge.new wabridge
# CI runs it with SOAK_TEST_FLAGS=-race (needs cgo); locally it stays cgo-free unless you opt in.
set -euo pipefail
cd "$(dirname "$0")/.."
read -r -a test_flags <<< "${SOAK_TEST_FLAGS:-}"
echo "== go vet"
go vet ./...
echo "== replay suite ${test_flags[*]}"
go test -count=1 ${test_flags[@]+"${test_flags[@]}"} -run '^TestReplaySoak$' -v . | grep -E '^(\s*--- |\s+replaysoak_test\.go|PASS|FAIL|ok\s)'
echo "== full tests ${test_flags[*]}"
go test -count=1 ${test_flags[@]+"${test_flags[@]}"} ./...
echo "== timer script (isolated temp HOME, stubbed ensure and curl)"
bash scripts/timer_test.sh | tail -1
echo "== ensure.d hooks (isolated temp HOME)"
bash scripts/ensure_hooks_test.sh | tail -1
echo "soak: OK"
