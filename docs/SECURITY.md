# Security

Trust boundaries, the controls the code enforces, and which actions need the owner's go-ahead.
Details: [USAGE.md](USAGE.md). Scope: [PRODUCT.md](PRODUCT.md).

## Assets and trust boundaries

| Asset | Where | Notes |
|---|---|---|
| Linked-device session keys | `<profile>/session.db` | Anyone with this file can act as the linked device. Treat it like a password. |
| Messages and media | `inbox.jsonl`, `media/`, `outbox/` | Local files inside the profile directory. |
| Wake webhook URL and key | `webhook_url`, `webhook_key` | Names only in docs; never print values. |
| Pairing QR / phone code | `<profile>-qr.png` or stdout | Short-lived; using it links a device. |

Boundaries: WhatsApp servers, the local OS user (all of that user's profiles), the agent host
webhook (content-free pings only), and local audio helpers (ffmpeg, whisper.cpp, Piper, edge-tts,
espeak-ng).

## Pairing and session storage

- `wabridge pair --profile NAME` links by QR (PNG mode 600, deleted on success or timeout) or,
  with `--phone`, by an 8-character code typed on the phone. Pairing needs that phone. An already
  paired profile refuses to pair again. There is no unpair command; unlink from the phone.
- `profileDir` creates `~/.whatsapp-bridge/` and the profile dir as 700 and re-applies 700 on
  every start. `session.db`, `inbox.jsonl`, `seen.log`, media files and `status.json` are 600;
  `media/`, `outbox/`, `claims/` are 700; `webhook_url` / `webhook_key` are chmodded 600 on read.
- Profiles are separate directories and processes. `run` holds an flock on `<profile>/run.lock`.

## Auth and webhook verification

- wabridge has **no inbound listener**. Local access is files and CLI, guarded by filesystem
  permissions only.
- Outbound pings: `POST` to the URL in `webhook_url`, with `Content-Type: application/json` and,
  when `webhook_key` is configured, `Authorization: Bearer <key>`. Up to 3 attempts; 401/403
  are not retried. `scripts/timer.sh` sends the same header for content-free health alerts.
- The receiving endpoint should require the Bearer key (see [WAKE-CONTRACT.md](WAKE-CONTRACT.md)).

## 401 / `logged_out` handling

- `events.LoggedOut`, or a connect failure that means logged out (401/403/406), sets
  `status.json` to `logged_out` and stops `run` (`connfail.go`, `main.go`).
- `scripts/supervise.sh` then **parks**: it writes `<profile>/supervise.parked`, stops launching
  wabridge, and checks about once a minute whether `session.db` (or `-wal`) changed, which a
  re-pair does, or the marker was removed. `scripts/ensure.sh` never starts a logged-out profile
  that has not been re-paired.
- No blind retry: a logged-out session cannot recover without the phone. Recovery is a human
  running `wabridge pair --profile NAME`.
- `client_outdated` (405) halts until upgraded. `temp_banned` (402) halts and reconnects once
  after expiry plus 5 min, or after 6 h if unknown. `stream_replaced` retries with backoff from
  60 s to a 30 min cap (`replaced.go`), because it can be transient.

## Content-free logs

- whatsmeow logs at WARN; its `Recv` debug lines (message XML) are discarded (`transport.go`).
- Bridge logs carry counts, ids, states and timings. Undecryptable messages log the id and
  `chatKind` instead of the chat JID, since a direct-chat JID is a phone number (`chatkind.go`).
- Webhook URL and key are never logged; history replay logs counts only.
- Pings carry no text, captions, media or sender names, but include pending chat JIDs and the inbox
  path; `TestWakePingNeverCarriesContent` guards the key set.

## Safe autonomous actions vs owner approval

| Usually safe without asking | Needs the owner's explicit go-ahead |
|---|---|
| Reading code, docs, `status.json`; `scripts/ensure.sh --check` | Sending any message, typing state or profile photo change |
| `go build`, `go test ./...`, `scripts/soak.sh` | Pairing, re-pairing or unlinking a device |
| Drafting changes on a local branch; tests in temp dirs | Deleting, copying or moving `session.db`, profiles, inbox or media |
| | Restarting or stopping a live profile or supervisor |
| | Editing `history_chats.txt`, webhook files, `autostart`, `timer.env` |
| | Exposing any service beyond localhost |
| | Pushing to the public repo, opening PRs, tagging or publishing releases |

Never commit session, inbox, media, QR, webhook or `.env` files (`.gitignore` covers them; CI
runs gitleaks). Use synthetic numbers and JIDs in docs, tests and fixtures.
