# Changelog — PlayBridge Desktop (receiver)

Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.17.0+35] — 2026-12-01

> **Works best together**: Watch Together needs PlayBridge 0.17.0 on every device in the party. The phone and TV apps follow in their own 0.17.0 releases, so it works fully once they're updated. When the desktop casts to a TV, cast refusal messages need PlayBridge TV Player 0.17.0 or any Apple TV version.

### Added
- **Redesigned app**: Home, Bookmarks, Devices, Watch Together and Settings replace the Receive/Send sidebar. Home plays files or links on this computer or the chosen TV through one "Plays on" picker; one playback bar covers local and TV playback; Devices groups TVs as Saved, Nearby and "Not available now" next to paired phones, the browser receiver and extension setup; Settings has General, Playback, Advanced and About tabs.
- **Bookmarks**: Replace Favorites. Bookmark any cast, including local files and private casts (B key). Cards show the cast's artwork or a frame from the video.
- **Player**: One control row with Stop and Bookmark, side panels for subtitles and audio, queue and more, and Resume or Start over when there's a saved place. **Repeat this video** in the More panel (or the L key) loops the current video.
- **Watch Together**: Start a party (on the shared relay or your own), join with a link, or show a code so a phone can add this computer. "Watch on this computer" plays along; play, pause, seek and stop from the keyboard, media keys, the extension or a phone go to the party. As host, add your connected TV or another TV by code, lock the party, choose who can change the video and answer requests.
- **Recent parties**: Every party you start or join is kept in the system's secret store (Keychain, DPAPI or Secret Service) until it ends, at most 20. The ⋮ menu in Watch Together lists them with **Rejoin as host** or **Rejoin**, and **Remove**.
- **Try a demo video**: Watch Together's ⋮ menu has **Try a demo video**, a quick check that the app and your TV work. As host of a party it plays Big Buck Bunny for everyone; otherwise it tells you to start a party as host first.
- **Failed cast notifications**: When a cast fails while the window is hidden or not focused, a system notification says why. When a TV refuses a cast, the desktop shows the reason.

### Changed
- **Tray menu**: Devices now sit in a "Play on" submenu, with "This computer" (replaces Disconnect), Send mode and Find or manage devices inside it. Its title shows where casts go. The phones status line only appears when a phone is involved.
- **No Recent list**: Bookmarks replace Recent for now. Stored history is kept but hidden.
- **Updates and notices**: Updates download and install from a corner card instead of blocking the window. Failed casts and reconnecting notices are corner cards; "Stop trying" disconnects the TV and plays on this computer.
- **Drops follow "Plays on"**: Dropped and picked files go to the chosen TV; if it's offline the app says so instead of playing locally.
- **Pairing requests**: Appear as a card without leaving the video.
- **Tray menu**: Lists only devices that are available now.
- **Controlled by**: While a website controls the player, its name and **Unlink** sit in the player's title row and hide with the controls, instead of a bar that stayed over the video.
- **Pre-play**: Shows the title over the full artwork, with nothing else on screen. The title pulses while the video opens, then fills from left to right as the countdown runs, and playback starts when it is full. Enter, Space or a click starts at once, and with a saved place Down starts from the beginning. The title is the logo the sender passes, or plain text when there is none.
- **Pre-play is opt-in**: The pre-play screen now appears only when the sender asks for it with `preplay` and the cast has artwork. Artwork alone, and single play commands, go straight to playback. A sender's skip-pre-play choice still wins.

### Fixed
- **Long links in mpv**: Very long signed links (such as DASH from YouTube-style front ends) play through the proxy instead of failing with 403.
- **Windows window and startup**: The title bar matches the app with working minimise, maximise and close, the PlayBridge icon shows in the window and tray, and launch at login works.
- **Forgotten phones**: When the desktop forgets a phone, that phone now asks to pair again instead of saying "Couldn't connect".
- **Unanswered playlists**: The desktop receiver answers every playlist with a request id, so phones learn when it can't start one.
- **Seeking in a party**: Browser-only headers such as `Range` are no longer shared or passed to the player, so other devices don't restart from the beginning on every seek.
- **Seeking ended the video**: Seeking far ahead in a website video could close the player. The player now reconnects when a server drops the connection, and if a video still ends well before its length, it reloads at that point (a few times at most, then it says "The video stopped loading").

## [0.16.0+34] — 2026-10-31

> **Works best together**: Phones show the desktop's new remote settings, chapters, volume level and failure reasons with PlayBridge Phone 0.16.0. When the desktop controls a TV, live control updates and failure reasons need PlayBridge TV Player 0.16.0.

### Added
- **Windows one-line installer**: `irm https://playbridge.app/desktop.ps1 | iex` installs or updates PlayBridge Desktop for the current user (no administrator rights) in `%LOCALAPPDATA%\Programs\PlayBridge`, after verifying the release's SHA-256. It adds a Start menu shortcut and an Installed apps entry; uninstalling also removes the browser-extension and Explorer "Play on TV" registrations but keeps your settings and pairings. Set `PLAYBRIDGE_VERSION` to install a specific version.
- **Minimal control bar**: While playing, the built-in player shows a one-row bar (play/pause, stop, times, seek bar, audio, subtitles, fullscreen) instead of hiding every control. In fullscreen it hides with the cursor after 3 seconds without mouse movement.
- **Remote player settings**: Phone remotes can change speed, loop, Fit/Zoom/Fill scaling and subtitle timing on the desktop player, and stay in sync with the desktop's own controls.
- **Chapters**: The player's seek bars show chapter gaps, Page Up/Page Down jump between chapters with an on-screen label, and hovering the seek bar shows the time and chapter. Phones get chapters, skip segments and the buffered range for their seek bar.
- **Volume level**: The desktop reports its system volume and mute state to connected phones (CoreAudio on macOS, Core Audio on Windows, wpctl/pactl/amixer on Linux). On macOS an in-app overlay shows volume changes. When the desktop controls a TV, Now Casting shows the TV's volume and mute state.
- **Playback failure reasons**: When the desktop's player can't open an item cast to it, phones are told why in a fixed, safe sentence. When the desktop casts to a TV that gives up on a video, it shows the TV's reason in a snackbar and on the Send to TV and Now Casting screens.
- **Receiver capabilities**: The desktop tells phones which controls it supports, so their remotes only show working controls. When it controls a TV, it offers only the controls the TV reports and follows live updates from the TV.

### Changed
- **Signed and notarized on macOS**: The macOS app is signed with Developer ID and notarized by Apple, so it opens without the Gatekeeper warning or the right-click → Open workaround.
- **New macOS bundle id**: The macOS app is now `app.playbridge.desktop`, matching the iPhone and Apple TV apps. On first launch it copies your settings, pairing and TLS identity from the previous id, so paired phones keep working, and moves launch at login over. macOS may ask once more for local network access.
- **Browser receivers**: Casting several files or a playlist to a TV's web browser is refused with "Web browser receivers play one file at a time." instead of loading only the first item.
- **Skip segments**: TheIntroDB lookups use API v4, keep saved custom and versioned API URLs, and keep intro/recap ranges that start at the beginning (#379). Requests identify the app version.
- **Licence**: PlayBridge's own code is now under MPL-2.0.

### Fixed
- **Phone shows "Casting" after stopping on the desktop**: The desktop now tells connected phones when its player starts or goes idle, including stopping a video on the desktop, the queue ending and closing the player. Previously only a stop from the phone did.
- **Stalled playback**: A video that keeps buffering without progress is reported as failed instead of spinning.
- **Launch at login**: The tray menu and Settings now control the same login item. They previously wrote separate entries and could disagree.
- **Duplicate DLNA devices**: A UPnP renderer appears once instead of several times; saved devices keep matching.
- **Queue item ids**: The desktop receiver keeps the item ids phones send, so phone lists stay in step with the queue.

### Security
- **Saved diagnostics log**: Stream proxy session tokens and local-file grants are redacted in the saved log.

## [0.15.1+33] — 2026-10-11

> **Works best together**: Use PlayBridge browser extension 0.15.0 or later to choose the playback device from the browser and to let websites play through PlayBridge.

### Added
- **Website playback API**: Linked browser sessions control This computer and PlayBridge TV queues, with lazy item supply, progress events, destination checks and a Controlled by / Unlink banner and tray action. External receivers support single-item playback with explicit queue/subtitle limits.
- **Extension device selection**: Share a persisted This computer/TV destination with browser casting, including saved and discovered receivers, pairing in the app, device refresh and explicit app launch from the native host.

### Fixed
- **Extension state updates**: Suppress identical consecutive state pushes per client while always replying to authentication and device-list requests.
- **Extension reconnection and pairing cancellation**: Browser commands reconnect after manual app startup or restart. Cancelling new TV pairing preserves the saved playback destination.
- **Offline destinations**: Reconnect the selected TV before browser casts and report an offline destination instead of silently playing locally. Explicit one-off local playback leaves the saved selection intact.

## [0.15.0+32] — 2026-10-09

### Added
- **Player controls**: Playback speed, hold-to-seek, remaining time, remembered audio/subtitle languages, Fit/Zoom/Fill scaling and subtitle delay.
- **Episode skips**: IntroDB-powered intro, recap and outro skip controls.
- **Sender controls**: Tray playback controls and saved devices grouped by protocol; receiver-owned queues, late subtitle attachment and native playback progress callbacks.
- **Memory diagnostics**: Optional memory diagnostics for troubleshooting playback.

### Changed
- **Private casts**: Honor the sender's preference to keep casts out of receiver history and resume records.

### Fixed
- **Playback continuity**: Keep controls visible until playback starts, make double-click fullscreen reliable, and apply scaling consistently.
- **Casting reliability**: Improve DLNA discovery across network interfaces, Google Cast readiness/reconnects, receiver relaunches and bounded connection recovery.
- **Media routing**: Preserve playback resources through retries and handle HLS byte ranges and unusual playlist content types correctly.

### Security
- **Scoped media access**: Keep authenticated media credentials on their original origin and restrict proxy resources, subtitles and private-network access to the active playback session.

## [0.13.0+31] — 2026-08-23

> **Works best together**: Screen mirroring, mixed-media playlists, and the skip pre-play preference are cross-device features introduced in this coordinated release. Use PlayBridge Phone 0.13.0+ and TV Player 0.13.0+ on the other side for full support.

### Added
- **Android screen mirroring**: Receive H.264 WebRTC screen mirrors from Android phones with lifecycle-safe signaling and correctly fitted portrait or landscape video.
- **Native PlayBridge receiver runtime**: Use the secure Rust-backed TLS/WSS receiver with SAS pairing, persisted credentials, typed commands, and integrated pairing UI.
- **Mixed-media playlists**: Play combined audio/video/image playlists with a dedicated media presentation surface, plus history and favorites support for playlist items.
- **Skip pre-play preference**: Honor the sender's skip pre-play cast preference when loading playback requests.

### Changed
- **Google Cast sessions**: Use persistent Cast sessions and the shared CAF receiver, with resilient receiver refresh, replacement loads, and serialized media operations.
- **Page media request policy**: Enforce page-casting network policy through the playback request preparer, receiver server, and stream proxy upstream fetchers.
- **Compact progress visibility**: Keep the playback progress bar visible in the compact player view.

### Fixed
- **Low-latency HLS casting**: Cast demuxed LL-HLS streams through synthetic master playlists so receivers load the selected audio and video renditions reliably.
- **Remote pointer input**: Smooth high-frequency pointer input and anchor image transforms to the touch midpoint during remote-control sessions.

## [0.8.1+29] — 2026-07-19

### Added
- **Linux Playback Stabilization**: Added media-kit initialization and playback lifecycle handling to improve Linux rendering, tray behavior, pairing persistence, and player recovery.
- **Chrome Store Native Host Support**: Updated the bundled native-messaging host registration and documentation for Chrome Web Store extension installs.

### Fixed
- **Proxy Authentication**: Require explicit non-default proxy passwords and keep local proxy authentication behavior consistent across Desktop and standalone proxy deployments.

## [0.8.0+28] — 2026-07-15

### Added
- **Cast Proxy Routing Control**: Adds a checkbox to Send to TV and a playback proxy route toggle to force routing remote casts through the local proxy.
- **Protocol Vendoring**: Integrates the protocol definitions and generated Kotlin/Dart/Swift bindings directly in the monorepo, removing the submodule dependency.

### Changed
- **Dynamic HLS Playlist Rewriting**: Rewrite HLS playlists using the requested host IP instead of hardcoding `127.0.0.1` so that TV receivers can access the proxy.

## [0.7.0+27] — 2026-07-14

### Added
- **In-process Stream Proxy Server**: Integrated the `playbridge_stream_proxy` server directly in-process. Runs seamlessly inside the app, handles CORS, and intercepts HLS and DASH manifests to propagate session tokens and prevent `403` errors.
- **Proxy Mode Configuration**: Adds a Proxy Mode selector in Settings (Off, Auto, Always) to route traffic through loopback for CDNs that block direct player requests.
- **"Open in External Player" Dialog**: Adds a dialog to easily copy proxied stream URLs, view command lines for `mpv` and `vlc`, or launch them automatically.
- **HLS Stream Preselection**: Adds an opt-in setting to pre-select HLS media playlists.
- **Safer extension bridge logging**: Removes Debrid tokens and auth payloads from the logs.

## [0.6.8+26] — 2026-07-11

### Fixed
- **Windows MSVC compatibility**: Allow the `flutter_media_session` plugin's legacy experimental coroutine header to compile with Visual Studio 18 / MSVC 14.51 while the dependency migrates to standard C++ coroutines.

## [0.6.7+25] — 2026-07-11

### Fixed
- **Cast / local open stability**: Delay mpv audio-route arming until playback is stable (~2s) so open-time device flaps no longer pause casts mid-buffer; only re-enable video when the track is stuck on `"no"` (forcing `VideoTrack.auto()` mid-open could disrupt demux on token CDNs). (#103)
- **False end-of-file**: Ignore early `completed` while still near position 0 so progressive HTTP streams that emit demuxer EOF during buffer do not tear down the session. (#103)

## [0.6.6+24] — 2026-07-08

### Fixed
- **macOS Installer Security**: Clear quarantine flag (`xattr -c`) and apply ad-hoc signatures (`codesign -s - --force`) when preparing the context menu and native host installation scripts to bypass macOS security blocks.

## [0.6.4+22] — 2026-07-07

### Added
- **Self-Update**: In-place self-update, mirroring the Android apps' update flow. Checks `playbridge.app/download/<os>` silently on launch (and manually from Settings), downloads the release archive, swaps the install via a detached helper script, and relaunches. Falls back to opening the downloads page when the install location isn't writable.

### Fixed
- **Theme Consistency**: Bundled the Poppins font and aligned the desktop theme with the refreshed cross-app styling. (#85)
- **About Version**: The Settings About tile showed a hardcoded `v1.0.0`; it now shows the real app version.

## [0.6.3+21] — 2026-07-03

### Added
- **HLS Master Resolver**: Dynamic HLS master playlist parser for choosing optimal audio/video sub-streams in the MPV player engine.

### Fixed
- **MPV Seek Clamping**: Clamped forward and backward seek operations to prevent seeking out of bounds or to negative position offsets.


## [0.6.2+20] — 2026-06-30

### Fixed
- **Multiple Senders Pairing**: Corrected the pairing state machine precedence check so the PIN entry screen is visible when a second phone attempts pairing while another is already active.

## [0.6.1+19] — 2026-06-29

### Fixed
- **SAS Pairing Handshake**: Resolved socket thread initialization, pairing screen controller reset states, and authentication string validation.

## [0.6.0+18] — 2026-06-28

### Added
- **SAS Pairing Handshake**: Implemented the Secure Association Service (SAS) pairing flow, prompting the user with a short authentication string matching the phone for secure out-of-band receiver authentication. (#66)
- **Pairing UI**: Integrated verification screens and validation flows into the pairing screen setup. (#66)

## [0.5.0+17] — 2026-06-22

### Added
- **Logs Screen**: Added an in-app Logs viewer screen and log store to track app operations and assist in debugging. (#55)

### Changed
- Overhauled the Remote Control UI, volume handlers, and Now Playing card. (#55)

## [0.4.0+16] — 2026-06-21

### Added
- **Gated History**: Option to disable saving new items to history under Settings. (#50)
- **Forget Paired TVs**: Button in the pairing screen to forget paired TV receivers. (#51)
- **Security-First Cast Connections**: Enforce `wss://` secure websocket connections exclusively and remove plaintext WS fallbacks. (#41)

### Fixed
- Fixed IPv6 connection wrapping/parsing issues. (#44)

## [0.3.1+15] — 2026-06-17

### Added
- **Host OS Volume Control**: Remote volume commands from the phone now drive the host system's OS volume (via `osascript` on macOS, `wpctl`/`pactl`/`amixer` on Linux, and `SendKeys` on Windows), falling back to in-app player volume. (#39)
- Support for handling remote seek and volume control websocket commands. (#39)

### Changed
- Hide the **Now Playing** sidebar tab when no media is casting. (#38)

## [0.3.0+14] — 2026-06-16

### Added
- **Send to TV (sender role):** discover and pair PlayBridge TVs on the LAN over a
  pinned `wss://` link; cast local files served over tokenized LAN HTTP.
- **Drag-and-drop + multi-file casting:** drop one or more media files onto the
  Send to TV screen (or pick several) to cast them as a playlist.
- **Now Playing tab:** the now-casting card (title, interactive seek, transport)
  plus the TV playlist with tap-to-jump; auto-opens when a cast starts.
- **Browser bridge:** the extension casts through this app via a token-gated
  loopback bridge + native-messaging host (host auto-registered on launch;
  Windows via HKCU registry, macOS/Linux via manifest files).
- **"Play on TV" OS context menu:** right-click a media file → cast it (Windows
  `SystemFileAssociations`, macOS Quick Action, Linux Nautilus script).
- **Setting:** "Full screen on play" (Settings → Playback), enabled by default.
- Sidebar grouped into **Receive** and **Send** sections.

### Fixed
- Seeking jumped to the end of the file: browser-only request headers
  (`Range`, `Sec-*`, etc.) are now stripped before handing the URL to mpv.
- First play after launch now reliably enters full screen (retry once after the
  transition settles).
- The now-casting card hides immediately on Stop and on TV-side end/idle.

## [0.2.1+13] — 2026-06-12

### Added
- Honor `start_position_ms` (resume), consumed per queue item. (#12)
- Full control surface: play/pause toggle, real stop, seek back/forward/to, and `audio_track:` / `sub_track:` selection. (#12)
- Broadcast track lists (change-detected) and metadata-rich `playlist_status` (season/episode/imdbId/bingeGroup) so phone queue re-attach and watch-progress tracking work. (#12)
- Pre-play screen (backdrop, poster, chips, overview, countdown) and fullscreen title scrim. (#12)

### Changed
- Audio/subtitle track picks persist across episodes (language-based re-apply in MpvEngine). (#12)
- Performance: shell no longer rebuilds on 5 Hz position ticks; mpv tuned (decoder+vo framedrop, 30 s readahead, 1 s audio buffer). (#12)
- Code style: `dart format` across lib/, lint fixes (`avoid_print`, curly braces). No behavior change.

### Fixed
- `queue_add` now appends to the live queue (was silently dropped unless idle). (#12)
