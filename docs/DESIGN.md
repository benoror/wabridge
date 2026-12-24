# Design

Engineering conventions for changing wabridge. The component map and data flow are in
[ARCHITECTURE.md](ARCHITECTURE.md); flags and formats are in [USAGE.md](USAGE.md).

## Shape

- One Go package, `package main`, no subpackages. One binary, one process per profile.
- Profiles are isolated by directory: `~/.whatsapp-bridge/<profile>/`. `run` holds an flock on
  `<profile>/run.lock` so two `run` processes never share one session.
- No inbound network surface: the bridge talks to WhatsApp over its websocket and makes outbound
  webhook POSTs only.

## Data flow

```
WhatsApp ──▶ MsgPipe (pipeline.go) ──▶ media download ──▶ dedupe (dedupe.go) ──▶ inbox.jsonl
                                                                              │
              Notifier (outbox.go) ──content-free POST──▶ agent host          │
              agent: inbox claim ──▶ send (outbox/<id>.json) ──▶ inbox done ◀──┘
```

## Conventions

| Area | Convention |
|---|---|
| Inbound lines | One JSON object per line, append-only. Media is downloaded before the line is written. Unknown kinds get a real `type` or `"type":"unsupported"` plus `subtype`, never content. Edits, deletes, reactions and poll votes are their own line types. |
| Dedupe | `SeenSet` keyed by normalized chat JID + message id, persisted to `seen.log`, marked only after the inbox write. |
| Inbox state | Claim offset, leases and `last_handled` are one source of truth; the later cursor wins. Update lines (`transcript_update`, `media_update`) are never pending on their own. |
| Outbox | Producers write `outbox/<id>.json` atomically (tmp file, then rename). The bridge polls, sends, retries with the same message id, and moves the item to `outbox/sent/` or `outbox/failed/`. |
| CLI | `wabridge <command> --profile NAME`; commands print JSON where a bot consumes the output. `send` goes through the outbox when `run` is active, otherwise connects directly (text only). |
| Files | State files are written with mode 600, directories 700 (see [SECURITY.md](SECURITY.md)). |
| Notices | Debounce, cooldown, settle checks and the notified watermark decide when to ping; a ping is a hint, never the message. |
| History replay | Allowlist `history_chats.txt`, fail closed when missing or empty; never sends anything to WhatsApp for replayed lines. |
| Connection health | Watchdog (`watchdog.go`) with bounded deadlines; server failures are classified in `connfail.go` into explicit `status.json` states. |
| Scripts | `scripts/supervise.sh` (restart loop that parks on logout), `scripts/ensure.sh` (idempotent check-and-start), `scripts/timer.sh` (optional health alerts). |
| Logs | Counts, ids, states and chat kind only; see [SECURITY.md](SECURITY.md#content-free-logs). |

## Testing and verification

- `go test ./...`: unit tests plus the replay suite; no network beyond loopback.
- Replay suite: `TestReplaySoak` drives synthetic fixtures in `testdata/replay/*.json` through
  the real inbound path with a fake clock and a fake webhook. Fixtures use fake JIDs and
  placeholder text only; the suite rejects other JIDs.
- `TestWakePingNeverCarriesContent` fails if a wake ping carries content or an unexpected key.
- `scripts/soak.sh`: go vet, replay suite, full tests, `scripts/timer_test.sh`,
  `scripts/ensure_hooks_test.sh`; must end with `soak: OK`. Required before any live restart.
- CI (`.github/workflows/ci.yml`): gofmt check, `scripts/soak.sh` with `SOAK_TEST_FLAGS=-race`,
  `CGO_ENABLED=0` build, and a gitleaks secret scan.
- Releases (`.github/workflows/release.yml`): pushing a `v*` tag builds Linux/macOS
  amd64/arm64 archives and publishes a GitHub release with `SHA256SUMS`.
- Run `scripts/soak.sh` before proposing any change that touches the inbound path, leases,
  notices or scripts; add a replay fixture for behavior changes in the delivery loop.

## Anti-patterns

- Putting message text, captions, media or sender names into wake pings or logs.
- Letting the webhook become the delivery channel; consumers must read the inbox.
- Marking a message seen before its inbox line is written.
- Adding a second process that opens the same `session.db` while `run` holds `run.lock`.
- Restart loops on `logged_out`, `client_outdated` or `temp_banned`.
- Enabling history replay automatically or for chats not on the allowlist.
- Real phone numbers, JIDs, tokens or session files in tracked files, fixtures, issues or PRs.
- Adding an HTTP listener, a cloud transcription service, or a dependency on one agent platform
  without an explicit decision (see [PRODUCT.md](PRODUCT.md#non-goals)).
