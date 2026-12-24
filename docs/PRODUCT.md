# Product

Short product context for contributors and coding agents. Commands and line formats live in
[USAGE.md](USAGE.md); this file says what wabridge is for and what it deliberately does not do.

## What it is

- A single static Go binary that links to one WhatsApp number as a linked device (built on
  [whatsmeow](https://github.com/tulir/whatsmeow)), one process per number.
- It appends every inbound message to a durable, append-only local inbox (`inbox.jsonl`) and wakes
  the agent with an HTTP ping that carries no message content.
- The agent pulls work with `wabridge inbox claim`, replies with `wabridge send` (stable ids, so a
  retry never double-sends), and acknowledges with `inbox done`.
- Built for agents that are not always running: hosts that pause when idle, get suspended, or
  crash mid-turn lose nothing, because WhatsApp queues messages while the bridge is offline and
  leases expire and get re-offered.

## Who it is for

- People running an AI agent or bot on a personal WhatsApp number who need reliable delivery
  across sleep, pause and restarts.
- Developers integrating any agent runtime: a consumer only needs the local files and the
  `wabridge inbox` / `wabridge send` CLI (see [WAKE-CONTRACT.md](WAKE-CONTRACT.md) and
  [`examples/`](../examples/)).
- Not aimed at people who want a full WhatsApp CLI with searchable history; see
  [COMPARISON.md](COMPARISON.md).

## Core principles

| Principle | How it shows up |
|---|---|
| Nothing gets lost | Durable inbox, dedupe by chat and message id, expiring leases, settle checks after reconnect. |
| No double sends | Stable outbox ids and `--msg-id`; send retries reuse the same WhatsApp message id. |
| Private by design | Wake pings carry no message text, captions, media or sender names; messages, media and keys stay on local disk ([SECURITY.md](SECURITY.md)). |
| Pause and resume is a first-class case | Frozen-gap detection, hard deadlines on dial/connect/close, watchdog exits for the supervisor instead of wedging. |
| Fail clearly, don't loop blindly | `logged_out`, `client_outdated` and `temp_banned` get explicit states; the supervisor parks a logged-out profile until re-pair. |
| Small and dependency-light | Pure Go (`CGO_ENABLED=0` works), SQLite via `modernc.org/sqlite`, no server to run. |
| One process per number | A logout, ban or hang on one profile does not take other profiles down. |
| Boring to operate | `scripts/soak.sh` must print `soak: OK` before any live restart; `status.json` heartbeat for health. |

## Non-goals

From the [architecture non-goals](ARCHITECTURE.md#non-goals-today) and the [roadmap](../README.md#roadmap):

- Searchable message history (not yet).
- Multi-account in one process.
- An HTTP listener or server API (the bridge only makes outbound webhook POSTs).
- An MCP server (proposed, issue #2).
- A read-only mode or read-only `doctor` command (proposed).
- Send pacing or warm-up for new numbers (issue #1).
- Being an official WhatsApp client: wabridge speaks the unofficial WhatsApp Web multi-device
  protocol, so numbers that behave like bots can be restricted or banned. Use a dedicated number
  and never message people who did not write first.

## Sources of truth

- [README.md](../README.md): overview, quickstart, roadmap, license.
- [ARCHITECTURE.md](ARCHITECTURE.md): generic core vs agent-platform edge, file map.
- [USAGE.md](USAGE.md): commands, inbox line types, outbox protocol, watchdog and supervisor.
- [WAKE-CONTRACT.md](WAKE-CONTRACT.md): ping, claim and ack contract for agent hosts.
- [COMPARISON.md](COMPARISON.md): feature and gap table vs wacli.
- [voice.md](voice.md): local TTS and transcription.
- [DESIGN.md](DESIGN.md): engineering conventions and verification.
- [SECURITY.md](SECURITY.md): trust boundaries, logging, approval gates.
- [LICENSE](../LICENSE): AGPL-3.0, with a commercial option (see README).
