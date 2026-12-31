# Features

## SSH client

Connect to remote hosts with password, private-key, OpenSSH user certificates
(`*-cert.pub`), or keyboard-interactive (2FA/TOTP) auth. Profiles can use a
jump host (ProxyJump), named local port forwards (including an RDP preset),
reverse forwards (`RemoteForward`), a local SOCKS proxy (`DynamicForward`),
and Wake-on-LAN via a saved MAC. Dropped links auto-reconnect in the
foreground with backoff; a clean remote `exit` stays down. The built-in xterm
terminal supports colors, scrollback (search + share/export), and a shortcut
bar for Ctrl, Alt, arrows, and custom snippets (Unix plus PowerShell, with
`${1:label}` placeholders). Long-press a session chip for health details
(uptime, reconnects, last error, active forwards). Profiles can be searched,
filtered by folder, tagged, pinned as favorites, duplicated, or imported from
the host’s `~/.ssh/config`
over an active SFTP session (including ProxyJump, LocalForward,
RemoteForward, DynamicForward, and IdentityFile PEM pull when resolvable).
PuTTY `.ppk` keys and OpenSSH certificates can be managed in Key Manager.
Opt-in app lock covers the UI with biometrics / device PIN while sessions stay
connected.

### SFTP (Client + Agents)

From an active Client session, open the SFTP browser (modal) to list remote
Windows drives (`C:`–`Z:`), navigate folders, and upload/download files. Text
edits save atomically (temp + rename, optional `.bak`). The Agents tab reuses
SFTP to pick an OpenCode project directory on the same host and to write
`opencode.json` when the config sheet saves.

Explorer foundations include typed listings, sort/filter, hide-dotfiles,
symlink targets (read-only on tap), mkdir/rename/delete, transfer
progress/cancel with live percent when size is known and an Android done/fail
notification when the browser is not open, overwrite confirmation, chmod plus
numeric uid/gid when reported, capped text/image preview, and remote archive
ops: create zip/tar/tar.gz from a file, folder, or multi-selection and extract
archives into a sibling folder, both via SSH exec (POSIX commands first,
PowerShell fallback on Windows hosts). Spec:
[2026-07-20-sftp-explorer-foundations.md](https://github.com/involvex/pocketshell/blob/main/docs/superpowers/plans/2026-07-20-sftp-explorer-foundations.md).
Split terminal|files “workstation” layout remains out of scope.

## Agents (OpenCode)

The **Agents** tab talks to an OpenCode HTTP API on the connected host.
Sessions are scoped by project directory; slash commands handle model and
provider configuration (`/model`, `/models`, `/connect`, `/agent`). Prompts
typed while offline are queued and flushed on reconnect. When a turn finishes
in the background, Android posts a low-priority notification that opens the
session.

When OpenCode listens only on the Windows host loopback, enable **Tunnel agent
over SSH** on the profile: the app opens an SSH local forward to
`127.0.0.1:agentPort` and connects Agents through that tunnel.

## Android extras

- **Foreground service** keeps SSH and agent sessions alive in the background
- **Home-screen widgets** quick-connect SSH or resume the latest agent session
- Deep links: `sshapp://widget/ssh|agent?profileId=...`

## Customization

| Area | Options |
|------|---------|
| Theme | system, light, dark, hacker |
| Accent | blue, green, purple, orange, red |
| Terminal | font family, size, weight, style via `TerminalStyleBuilder` |
| Shortcuts | configurable keyboard bar and global hotkeys |

## Backup

Export and import profiles, keys, snippets, and settings through Settings.
Encrypted backup (password-protected AES-GCM envelope, schema v2) is the
recommended path; plain JSON remains available behind an explicit risk
acknowledgement.
