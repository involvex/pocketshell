# AGENTS.md - SSH App Development Guide

Guidelines for agents operating on this Flutter SSH application codebase.

## Project Overview

- **Type**: Flutter Desktop/Mobile Application (SSH Client)
- **State Management**: Provider
- **Persistence**: shared_preferences (via ConfigService)
- **Architecture**: Separated models, services, providers, screens, and widgets.

## Current work

App release **v1.7.1** (F-Droid tester fixes on top of v1.7.0; SFTP archive ops). Store listing tag remains **v1.4.3** (signed default + `-izzy` APKs). F-Droid: RFP #4880 + fdroiddata !59275 retargeted to v1.7.1 (full commit 5c1e5f3, Remote Access only; fork pipeline 3272062388 green). Izzy: https://codeberg.org/IzzyOnDroid/repodata/issues/1019. Waiting on tester re-test + packager/reviewer replies.

## Build Commands

```bash
# Install dependencies
flutter pub get

# Run development app
flutter run

# Build for specific platforms
flutter build apk          # Android
flutter build ios          # iOS
flutter build windows      # Windows
flutter build macos        # macOS
flutter build linux        # Linux
flutter build web          # Web (if supported)
```

## Lint & Analysis

```bash
# Run static analysis (required before commits)
flutter analyze
```

## Testing

```bash
# Run all tests
flutter test

# Run tests in a specific directory
flutter test test/
```

## Release

Version lives in `pubspec.yaml` as `MAJOR.MINOR.PATCH+BUILD`. User-facing semver is shown in Settings via `package_info_plus`; display name is `kAppDisplayName` in `lib/constants/app_metadata.dart` (**PocketShell**).

```powershell
# Patch release (default): changelog bullet is the version tag (e.g. v1.0.1)
./scripts/release.ps1

# Preview bump without writing
./scripts/release.ps1 -DryRun

# Custom changelog note
./scripts/release.ps1 -Message "Fix connection timeout"

# Options: -Bump patch|minor|major, -NoPush, -SkipTests
```

Release script steps: assert clean tree → bump pubspec semver and build number → prepend `## [X.Y.Z] - date` to `CHANGELOG.md` → `flutter pub get` / `analyze` / `test` → commit `chore(release): vX.Y.Z` → annotated tag `vX.Y.Z` → push branch and tag.

## Code Style Guidelines

### Import Conventions

- Use `package:` prefix for all project imports.
- Grouping: Dart SDK -> external packages -> project imports.
- Sort alphabetically within groups.

### Naming Conventions

- **Classes**: PascalCase (e.g., `SSHProvider`).
- **Methods/Variables**: camelCase (e.g., `connectClient()`).
- **Private members**: Prefix with `_` (e.g., `_client`).
- **Constants**: `k` prefix (e.g., `kDefaultPort`).
- **Files**: snake_case (e.g., `ssh_provider.dart`).

### Type Annotations

- Explicit return types for methods.
- Prefer `final` over `var`.
- Use `const` constructors for static widgets and constant data.

## Project Structure

```text
lib/
├── models/             # Data Models (SSHProfile, SSHKey, KeyboardShortcut, Snippet)
├── services/           # Services (ConfigService, NetworkDiscoveryService, SSHKeyGenerator)
├── providers/          # State Management (SSHProvider, SettingsProvider, SnippetProvider)
├── screens/            # Main Screens (HomeScreen, SettingsScreen, SplashScreen)
├── widgets/            # Reusable Widgets (KeyManager, ProfileManager, LogViewer, forms)
└── main.dart           # App Entry Point
```

## Working with Providers

### SSHProvider
- `connectClient({required SSHProfile profile})` - Connect to a remote SSH server using a profile.
- `terminal` - The current active `Terminal` instance (xterm).
- `connectionLog` / `connectionLogNotifier` - In-app log lines (does not notify `SSHProvider`).

### SettingsProvider
- `themeMode` - Current application theme (Light/Dark/System).
- `accentColor` - Primary application accent color.
- `updateTheme(ThemeMode mode)` - Change app theme.

### SnippetProvider
- `snippets` - List of saved command fragments.
- `addSnippet(Snippet snippet)` - Create new snippet.

## Best Practices

1. **Always use ConfigService** for persistence. Do not call `shared_preferences` directly from widgets.
2. **Handle Async Safety**: Use `try-catch` for all SSH and network operations.
3. **Notify Listeners**: Ensure `notifyListeners()` is called in providers after state changes.
4. **UI Decoupling**: Keep business logic in providers/services; widgets should only handle display and user interaction.
5. **Clean Resources**: Always implement `dispose()` in providers to close sockets, PTYs, and timers.
6. **Strict Typing**: Maintain `strict-casts` and `strict-raw-types` compliance.

## Learned User Preferences

- Prefer a native OpenCode HTTP API UI for the Agents tab over WebView or an external browser.
- Handle agent mode switching only through `/agent` slash commands; do not add a separate agent picker UI.
- Support model and provider configuration via slash commands (`/model`, `/models`, `/connect`) plus a config sheet in the Agents tab chat toolbar.
- Use the SFTP directory browser for agent project directory selection, not the local FilePicker.
- Target home-screen quick-connect widgets at Android only; the Agent widget should connect and resume the most recently updated session.
- The local SSH Server tab was removed (it was a non-functional stub); do not reintroduce a Server tab without a real host implementation.
- Use **PocketShell** as the user-facing display name (display-only rename; keep `ssh_app` package/id unchanged).
- Primary usage is Android client connecting to **Windows** hosts for SSH and OpenCode agents.
- OpenCode config should use the connected server API (`getConfig`) plus remote import/write of host `opencode.json` over SSH/SFTP; arbitrary V2 HTTP PATCH is limited to experimental `shell` only.
- Agents tab should use master-detail navigation on all screen sizes (hide session list when chat is open), not a side-by-side split on wide screens.

## Learned Workspace Facts

- Home navigation uses `AppTab` (Client, Agents, Logs) with an `IndexedStack`.
- OpenCode V2 is talked to by `OpenCodeConnectionService` over Dio (`/api/info`, `/api/session`, `/api/event`, etc.) with HTTP Basic auth; responses are mapped into `opencode_api` V1 UI models. Do not call legacy V1 routes like `/global/health` (they can return SPA HTML 200).
- Sessions are scoped by a `directory` query/`location.directory`; `getConfig` reads `/api/config` documents; arbitrary config PATCH is not available on V2 (experimental shell patch only). Insecure TLS is opt-in via `allowSelfSignedCerts` (never implied by HTTPS alone) and is limited to the profile host.
- `SSHProfile` includes `agentPort` (default 5000), `useHttps`, `allowSelfSignedCerts`, `agentUsername` (default `opencode`), and `agentPassword` (secure storage); `agentBaseUrl` builds the OpenCode URL. Agent HTTP Basic auth uses `effectiveAgentUsername` / `effectiveAgentPassword` (falls back to SSH password when agent password is unset).
- Client terminal AI command generation lives in the accessory bar wand + top `AiCommandOverlay` (not the shortcut bar).
- `AgentProvider` is a `ChangeNotifierProxyProvider` that routes `onLog` to `SSHProvider.addLog`.
- Agent directory path persists in ConfigService as `agent_last_directory`.
- Android widgets (`SshQuickConnectWidget`, `AgentQuickConnectWidget`) sync profiles via `WidgetProfileService` and deep-link via `sshapp://widget/ssh|agent?profileId=` through `WidgetLaunchHandler`.
- Android share intents: text → `ShareCloneHandler` (git clone paste); files → `ShareUploadHandler` (cache copy + SFTP queue via `SftpBrowser.pendingUploads`). File streams take priority over accompanying text.
- Terminal styling is centralized in `TerminalStyleBuilder` (font family, weight, style, size) using bundled OFL fonts under `assets/fonts/` (no `google_fonts` CDN).
- `lib/utils/agent_session_utils.dart` holds session sort helpers and `agentDirectoryScopeForConnection`.
- Agents tab uses master-detail navigation on all screen sizes with `PopScope` and Android predictive back.
- `AppLifecycleService` and `ConnectionForegroundService` keep SSH/agent sessions alive when Android is backgrounded.
- Agent chat groups consecutive same-role messages via `groupAgentMessages` in `lib/utils/agent_message_grouping.dart`; rendering uses `AgentMessageBubble` and `AgentMessagePartTile`.
- `OpenCodeRemoteConfigService` imports and writes Windows host config over SSH/SFTP under `%USERPROFILE%\.config\opencode\` (and Roaming fallback).
- SFTP `listDrives` probes remote `C:/`–`Z:/` regardless of client OS; `writeRemoteBytes` uses temp + rename with optional `.bak`; remote `copyRemoteFile` also goes via a `.pocketshell-copy.tmp` sibling and refuses self-copies (`SftpCopyUtils` in `lib/utils/sftp_copy_utils.dart` resolves same-folder copies to `name (copy).ext`), so a copy can never truncate its source to 0 bytes.
- Terminal stdout/stderr decode through per-stream `TerminalOutputDecoder` (`lib/utils/terminal_output_decoder.dart`, chunked-conversion sink) — never `utf8.decode` per SSH chunk, which drops multi-byte characters split across packets.
- `SSHKeyGenerator` output must round-trip `SSHKeyPair.fromPem` + sign for every type (Ed25519/ECDSA as OpenSSH format, RSA as PKCS#1 with CRT primes factored from (n,e,d) since pointycastle leaves p/q null); public lines are real OpenSSH blobs (algo string + mpint/string fields).
- Backup import writes storage directly, so callers must reload `SSHProvider.loadConfig()` + `SnippetProvider.loadSnippets()` afterwards or the next save overwrites imported profiles with stale in-memory state; `loadConfig` skips malformed profile entries instead of aborting.
- Android SAF folder downloads (`content://` tree URIs from `FilePicker.pickDirectory`) stream via `SafFileGateway`/`downloadToSink` to the `com.involvex.ssh_app/saf_file` channel in `SafFileHandler.kt` (framework DocumentsContract only); `dart:io` paths only work for `file://` picks.
- SSH config import (`SshConfigImportService`) pulls `IdentityFile` PEMs over SFTP after merge; attaches a new `SSHKey` only when the profile has no key; encrypted/missing/already-keyed paths become `identityHints` (never log PEM bytes).
- Foreground SSH link drops auto-reconnect with backoff in `SSHProvider`; clean remote `exit` clears `shouldReconnectOnResume`.
- SFTP archive ops (`SftpArchiveService`) create/extract zip·tar·tar.gz over SSH exec — POSIX commands first, PowerShell (`Compress-Archive`/`Expand-Archive`/`tar.exe`) fallback; exec is injectable for tests. Entry actions + selection-bar archive popup in the SFTP browser.
- CI/release Flutter SDK is pinned in `.github/flutter-version` (currently `3.47.9` / Dart 3.13). Bump that file before merging pub deps that need a newer Dart SDK; Dependabot ignores major `very_good_analysis` bumps for the same reason.
- Android `allowBackup` is false; profile/key secrets go through `flutter_secure_storage` (`AndroidOptions.defaultOptions`). Unknown SSH host keys fail closed until HomeScreen registers the trust dialog.
- F-Droid listing: Fastlane in `fastlane/metadata/android/en-US/`, privacy in `PRIVACY.md`, NonFreeNet AI wand (`docs/fdroid-rfp.md`). RFP #4880 / fdroiddata MR !59275 target tag **v1.4.3** (AGP 9.5.2 / Gradle 9.9.2; R8 + Play Core exclude + wrapper checksum already in tree). Izzy needs `--dart-define=CLOUD_AI=false`/`AGENTS=false` (`scripts/build-izzy-apk.ps1`) plus release signing (`docs/android-signing.md`). Vendored `packages/home_widget`; recipe strips foojay-resolver and lowers Gradle heap for the buildserver, pins NDK `28.2.13676358`, per-ABI APKs (`versionCode * 10 + ABI`).

## Cursor Cloud specific instructions

The standard commands (`flutter pub get` / `flutter analyze` / `flutter test`) are documented in the Build/Lint/Testing sections above. Notes below cover only non-obvious caveats for the headless cloud VM.

- **Flutter SDK** is installed at `~/flutter` and on `PATH` via `~/.bashrc`. The startup update script only runs `flutter pub get`; the SDK and system libraries live in the VM snapshot.
- **Running the app:** Android is the primary product target, but this VM has no Android device. The runnable dev target here is the Linux desktop against the virtual display: `export DISPLAY=:1 && flutter run -d linux`. `flutter run -d web-server` is not viable because `flutter_pty` has no web support.
- **Linux desktop build deps** (already in the snapshot): `ninja-build`, `libgtk-3-dev`, `build-essential`, and crucially `libstdc++-14-dev`. Clang 18 selects GCC 14, so without `libstdc++-14-dev` the build fails with `/usr/bin/ld: cannot find -lstdc++`.
- **`flutter_secure_storage` throws `PlatformException(KeyringLocked)` on startup** here because the headless VM has no unlocked libsecret/GNOME keyring. This is non-fatal: the app runs normally and SSH profiles (stored via `shared_preferences`) work. Only secure-storage-backed values (e.g. the OpenCode Zen API key) are affected.
- Bundled fonts live in `assets/fonts/` (OFL). `PRIVACY.md` is also a Flutter asset.
- **Testing the SSH client E2E locally:** start a local `sshd` (`sudo /usr/sbin/sshd`), set a password for the `ubuntu` user, and connect the app's Client tab to `localhost:22`. This exercises the real SSH connect + terminal path without an external host.
