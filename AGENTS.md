# PlayBridge — Agent Guide

PlayBridge is a multi-platform casting suite. Treat its Android, Flutter, Apple, extension, and web trees as separate projects; run commands from the project that owns the change.

## Shared skills

Portable project skills live in `.agents/skills/` and are the canonical specialist definitions for Codex, OpenCode, Claude, and other agents.

### Task workflows

| Skill | Use when |
|---|---|
| `release-and-publish` | The user explicitly requests an uprev or release (see also `docs/release.md`) |
| `commit-and-open-pr` | Commit, push, or create/update a pull request without an implicit uprev |
| `code-review-graph-workflow` | High-impact exploration, debugging, review, or refactoring where repository-wide relationships or blast radius matter |
| `android-adb` | Drive a phone/TV device or emulator over ADB (install, launch, input, screenshots, UI dump) |
| `bridged-app-development` | Build or review a Bridged App website: its `playbridge-app.json` declaration, `window.playbridge` playback, and testing in PlayBridge |

### Project specialists

| Skill | Owns |
|---|---|
| `playbridge-android` | Android phone, Android TV, shared Kotlin, and shared Android dependencies |
| `playbridge-apple` | Apple phone and Apple TV applications |
| `playbridge-desktop-proxy` | Flutter Desktop and its Rust-backed receiver adapter |
| `playbridge-extension` | Browser extension and native-messaging integration |
| `playbridge-web` | Svelte website and static web assets |
| `playbridge-protocol` | Protocol schema, generated bindings, and consumer compatibility |
| `playbridge-rust-core` | Portable Rust casting/receiver engines, sender-hosted browser receiver, FFI bindings, and Rust CLI |
| `playbridge-stream-proxy-rust` | High-performance Rust streaming proxy and MediaFlow encryption |

Before working in a project, load the matching specialist skill. For cross-project work, load each affected specialist or delegate non-overlapping consumers to subagents using those skills. Keep shared contracts and files with one designated writer, and keep the primary agent responsible for integration and final verification.

Load a task workflow only when its description matches the request. A normal commit, push, or PR request must not change versions unless the user also requests an uprev or release.

## Local agent instructions

If `AGENTS.local.md` exists at the repository root, read and follow it for optional machine-local instructions. The file is intentionally gitignored; shared repository instructions in this file take precedence if they conflict.

## Project layout

| Project | Path | Notes |
|---|---|---|
| Android phone | `mobile/android/` | Kotlin, Compose, GeckoView; Gradle modules `:app` and `:shared` |
| Android TV | `tv/android/` | Kotlin, TV UI, ExoPlayer/MPV; Gradle modules `:player:app`, `:geckoview-plugin:app`, and `:shared` |
| Shared Kotlin | `shared/` | Kotlin Multiplatform module currently targeting Android only; protocol and playback/domain logic included by both Android builds |
| Apple phone | `mobile/apple/` | SwiftUI/Xcode sender, MPVKit local playback (AVPlayer as a per-session choice); optional Cast Core external transports |
| Apple TV | `tv/apple/` | Swift/Xcode project |
| Desktop | `desktop/` | Flutter receiver and sender for macOS, Windows, and Linux |
| Stream proxy (Rust) | `stream-proxy-rust/` | High-performance Rust streaming proxy with MediaFlow AES-256 encryption. The old standalone Dart proxy has been removed. |
| Rust Cast Core | `cast/core/` | Portable discovery, protocol clients, pairing primitives, and casting sessions |
| Rust Receiver | `cast/receiver/` | Secure reusable PlayBridge WSS receiver runtime; consumers provide playback and platform lifecycle |
| Rust FFI | `cast/ffi/` | UniFFI plus stable C/JNI bindings for Cast sessions, sender services, and receiver runtime |
| Dart Cast bindings | `packages/playbridge_cast_core_dart/` | Dart FFI wrappers consumed by Flutter Desktop and standalone Dart applications |
| Rust CLI | `cli/` | Command-line client binary (`playbridge`) for Rust Core |
| Browser receiver (Rust) | `browser-receiver-rust/` | Embeddable/standalone sender-hosted web receiver used by Desktop and CLI |
| Extension | `extension/` | Browser extension, JavaScript/TypeScript |
| Web | `web/site/` | Static Svelte/Vite site and Google Cast receiver skin assets |
| Protocol assets | `protocol/` | In-repository AsyncAPI contract, protocol documentation, and generated artifacts |

`docs/design-home-relay.md` is a design plan, not an implemented relay service.

## Build and test

On macOS, always run Gradle through `zsh -c "source ~/.zshrc && ./gradlew ..."` from the relevant Gradle root.

```bash
# Phone — from mobile/android
zsh -c "source ~/.zshrc && ./gradlew :app:assembleFossDebug"
zsh -c "source ~/.zshrc && ./gradlew :app:testFossDebugUnitTest"
zsh -c "source ~/.zshrc && ./gradlew :app:lintFossDebug"

# TV — from tv/android
zsh -c "source ~/.zshrc && ./gradlew :player:app:assembleFossDebug"
zsh -c "source ~/.zshrc && ./gradlew test"
zsh -c "source ~/.zshrc && ./gradlew lint"

# Desktop — from desktop
flutter test
flutter analyze

# Rust workspace — from repository root
cargo fmt --all -- --check
cargo test --workspace --all-targets --locked
cargo clippy --workspace --all-targets --locked -- -D warnings

# Browser extension — from extension
pnpm typecheck
pnpm test
pnpm build

# Static website — from web/site
pnpm check
pnpm build

# Prefer a focused test while iterating
zsh -c "source ~/.zshrc && ./gradlew :app:testFossDebugUnitTest --tests \"fully.qualified.TestClass.methodName\""
flutter test test/path_to_test.dart
```

The root `shared/` directory has no standalone Gradle wrapper. Validate shared changes through both Android Gradle roots when they affect both consumers.

## Repository rules

- Follow Kotlin conventions and existing local style; no ktlint/detekt formatter is configured.
- Use explicit imports, remove unused imports, prefer non-nullable types, and expose Compose state through `StateFlow`.
- Use Conventional Commits.
- Preserve unrelated user changes in a dirty worktree; stage only files belonging to the requested task.
- Debug-only, non-persisted logs may include full URLs and all request/response header
  names and values for troubleshooting. This exception applies only to debug builds
  and output that is not retained or exposed through diagnostics endpoints.
- Debug builds may log the complete JSON of play, playlist and queue commands a
  receiver gets (item URLs, headers, metadata), so a failed cast can be traced to
  what the sender or website actually sent. Gate it with `kDebugMode` (or the
  platform's debug-build check) and write it to the terminal only, never to a
  persisted log or a diagnostics export. Release and profile builds never do this.
  Do not log pairing, authentication or signing frames this way. Desktop:
  `debugLogIncomingPlayCommand` in `desktop/lib/extension_request_debug_log.dart`.
- Release logs and persisted logs require extra caution: never record tokens,
  signing or pairing credentials, authenticated stream URLs, sensitive header values,
  or other secrets. Redact URLs and header values before persistence.

## Critical cross-project constraints

### Protocol ripple

Changes to `shared/src/commonMain/kotlin/com/playbridge/shared/protocol/Message.kt` must be checked against:

- `mobile/android/app/src/main/java/com/playbridge/sender/connection/ConnectionViewModel.kt`
- `tv/android/player/app/src/main/java/com/playbridge/player/server/ServerService.kt`
- `cast/receiver/` and `desktop/lib/receiver_server.dart`, which host Desktop receiver handling through the Rust runtime
- Apple phone/TV Swift JSON consumers and Rust sender clients
- `desktop/lib/native_host.dart` and `extension/src/native-bridge.ts`, if native-messaging payloads change (the extension talks native messaging to Desktop and does not consume receiver WSS or `Message.kt` directly)

### Native receiver runtime ripple

Changes to the PlayBridge receiver wire behavior, `cast/receiver/` public API, or
the receiver C ABI must be checked across:

- `cast/core/src/playbridge.rs`
- `cast/ffi/src/receiver_runtime.rs` and `cast/ffi/include/playbridge_cast_core.h`
- `packages/playbridge_cast_core_dart/lib/src/receiver_runtime.dart`
- `desktop/lib/receiver_server.dart`, `desktop/lib/cert_manager.dart`, and `desktop/lib/pairing_store.dart`
- `cli/src/receive.rs`

Rust owns TLS/WSS, pairing, authentication, resource limits, and typed command
delivery. Consumer applications own playback, UI, discovery lifecycle, and
platform services. Preserve existing TLS identities/SPKI pins, accept compatible
raw and SHA-256 token records during migrations, and never log the raw token
emitted by a successful pairing. Bump the receiver ABI version for incompatible
C/Dart changes, rebuild Desktop libraries with `cast/build-desktop.sh`, and run
the native receiver smoke test.

### Cast session and sender-services ABI ripple

Changes to Cast Core discovery/session behavior, the `pb_session_*` API, the
`pb_sender_services_*` API, their JSON command/event contracts, or proxy upstream
callbacks must be checked across:

- `cast/core/src/session.rs`, `cast/core/src/castv2.rs`, and `cast/ffi/src/lib.rs`
- `cast/ffi/src/sender_services.rs` and `cast/ffi/include/playbridge_cast_core.h`
- `packages/playbridge_cast_core_dart/lib/src/`
- `mobile/android/app/src/main/java/com/playbridge/sender/cast/googlecast/`
- `desktop/lib/tv_transport.dart`, `desktop/lib/tv_sender_controller.dart`, and bundled native libraries
- `mobile/apple/PlayBridge Phone/PlayBridge Phone/Network/GoogleCastSession.swift`
- `cli/src/google_cast.rs` and `cli/src/send.rs`

Keep Google Cast readiness tied to application launch/join plus media
`GET_STATUS`, keep media `STOP` separate from ending the receiver application,
discard stale sessions after receiver exit, and preserve Android's explicit
local-network handle around split-tunnel VPNs. Bump the matching Cast Core or
sender-services ABI version for incompatible C/JSON changes. Rebuild affected
artifacts with `cast/build-android.sh`, `cast/build-desktop.sh`, and/or
`cast/build-apple.sh`; do not assume one platform's checked-in binary updates the
others.

### GeckoView detector ripple

The phone's built-in detector is generated from `extension/src/core/` and
`extension/src/geckoview/`. Do not hand-edit the generated JavaScript under
`mobile/android/app/src/main/assets/extensions/video_detector/`. Run
`pnpm build` from `extension/`, and when detector payload fields or lifecycle
semantics change, check the Kotlin consumer in `VideoDetector.kt`, page-generation
handling, ranking, and cast-sheet tests together.

### Website playback bridge

`docs/bridged-apps.md` describes the page API shared by the Android GeckoView and
iOS WebKit hosts. Changes to playback destinations, linked sessions, queues,
subtitles or document authority must check both hosts and their page scripts.
Companion Streams and Jellyfin clients live in the separate `bridged-apps` repo;
load that repo's guide/skill when changing those clients. The public `web/site/`
project does not own companion app UI.

### Android sender scope

The phone has no built-in content catalog or provider-script resolver. Preserve browser casting,
phone files, IPTV, collections and user-added bridged apps. Upgrade cleanup and backup import must
keep retired content settings out while preserving these features and receiver credentials.

### Shared dependency versions

Phone and TV consume the root `gradle/libs.versions.toml`. Keep GeckoView/Media3 changes compatible with both Android projects and the shared decoder AARs under `prebuilt/media3/`.

### TV networking

The TV app intentionally permits cleartext stream traffic, including a blanket cleartext base configuration, because direct and torrent streams may use HTTP. Do not “harden” this away without an explicit product decision. Local/private URL checks scope the exceptional TLS behavior in `ContentSniffer.kt`; do not broaden it to public hosts.

## Adaptive code exploration

When the Serena MCP is available, use it as the default code-navigation and
symbol-analysis tool. Start with its file overviews, symbol lookup, references,
implementations, and diagnostics; otherwise use `rg` and focused file reads.
Use focused reads as well for exact text, generated files, or unsupported surfaces.

Use the `code-review-graph` MCP tools when the task involves repository-wide impact,
cross-project protocol or ABI changes, execution flows, architecture discovery,
large refactors, regression review, or high-risk debugging:

1. Start with `get_minimal_context` for the task.
2. Use `detect_changes`, `semantic_search_nodes`, and `query_graph` for discovery and relationships.
3. Use `get_impact_radius` or `get_affected_flows` when blast radius matters.
4. Confirm graph results with Serena when available, focused source reads, and relevant tests.

Do not invoke both systems mechanically for every task. Use Serena first for local
work when available, and add the graph when the task's scope or risk justifies it.
The graph updates through repository hooks; do not impose fixed tool-call or token
quotas when more evidence is needed.

## Environment

- Android compile SDK 37; target SDK 36; phone/TV min SDK 26
- Gradle 9.5.1; AGP 9.2.1; Kotlin 2.4.0
- CI bootstraps JDK 17; the phone Gradle daemon criteria resolve JetBrains JDK 21; Android source/target compatibility is Java 11
- Rust stable 1.91+ (current workspace lockfile dependencies); Dart SDK `^3.6.0`; extension Node.js 20+ with pnpm 9.15.2; web CI uses Node.js 22
- Root version catalog: `gradle/libs.versions.toml`
