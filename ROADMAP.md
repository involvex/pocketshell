# PocketShell roadmap

Living plan for **ship over perfection**. Detail and rationale for many items live in
[`suggestions.md`](suggestions.md). Store / distribution status is in [`README.md`](README.md)
and [`AGENTS.md`](AGENTS.md).

**Current release:** v1.5.0 (2026-12-05).  
**Distribution:** F-Droid RFP [#4880](https://gitlab.com/fdroid/rfp/-/work_items/4880), fdroiddata [!59275](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/59275) on tag **v1.4.3**; Izzy [#1019](https://codeberg.org/IzzyOnDroid/repodata/issues/1019).

There are **no open GitHub issues** right now (only open Dependabot PRs [#65](https://github.com/involvex/pocketshell/pull/65), [#68](https://github.com/involvex/pocketshell/pull/68), [#70](https://github.com/involvex/pocketshell/pull/70)).

---

## Shipped (high level)

- [x] SSH client (password/key, multi-tab, reconnect, host-key trust, idle timeout, keepalive)
- [x] SFTP browser (queue, resume, chmod, symlink/hidden toggles, checksum, atomic edit, notifications)
- [x] OpenCode Agents tab (V2 HTTP, master-detail, slash commands, offline prompt queue, turn-done notification)
- [x] Security: encrypted backup, app lock, keyboard-interactive, redacted errors
- [x] Android: widgets, share-to-clone, share-to-host, foreground service
- [x] Store hardening: F-Droid recipe, Fastlane, Izzy `-izzy` variant, OFL fonts, R8 / backup rules
- [x] Windows-host focus: drive letters, `opencode.json` SFTP write, PowerShell snippets, config import + IdentityFile pull
- [x] v1.5 polish: session health sheet, snippet placeholders, scrollback share, agent queue banner

---

## Next (prioritized by user value)

### P0 — trust & reachability

| # | Item | Notes |
|---|------|--------|
| 1 | **SSH certificates** (`*-cert.pub`) | Keyboard-interactive done; cert auth + expiry UI still open (suggestions 1.5) |
| 2 | **Dependabot lockfile / CI green** | `local_auth` 3.x and `file_picker` 13.4.x PRs fail `pub get --enforce-lockfile` until lock updated on `main` |
| 3 | **F-Droid / Izzy ship** | Wait on reviewers; no code blockers on current tag line |

### P1 — daily driver

| # | Item | Effort |
|---|------|--------|
| 4 | **i18n** (`flutter_localizations` + ARB) | M |
| 5 | **Onboarding + demo mode** (no network for reviewers) | M |
| 6 | **Profile folders / tags** (search + favorites exist) | M |
| 7 | **Terminal recording** (asciicast export) | M |
| 8 | **SFTP archive ops** (zip/tar via SSH exec) | M |
| 9 | **Live SFTP transfer %** in queue UI | S |
| 10 | **Reverse / dynamic SSH forwards** | M |

### P2 — polish & platform

| # | Item |
|---|------|
| 11 | tmux session picker + prefix passthrough |
| 12 | `ssh://` URL handling (all platforms) |
| 13 | Desktop tray + iOS widgets / App Intents |
| 14 | Voice in / TTS for agent chat |
| 15 | Opt-in crash diagnostics (privacy-preserving) |
| 16 | Wider hermetic tests for SSH/SFTP connect paths |

---

## Explicitly out of scope

- Local SSH **server** tab (removed stub)
- **Web** client (`flutter_pty` unsupported)
- Side-by-side Agents chat on wide screens (master-detail only)

---

## How we update this file

1. On each release, move bullets from **Next** to **Shipped** and trim `CHANGELOG.md` into one line if needed.
2. Re-rank **Next** when store, security, or user feedback shifts priorities.
3. Link new work to a GitHub issue when possible; keep PRs small with `Closes #N`.