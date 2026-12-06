# PlayBridge

<p align="center">
  <img src="https://img.shields.io/badge/status-alpha-orange" alt="Status: Alpha">
  <img src="https://img.shields.io/badge/license-MPL--2.0-blue" alt="License: MPL-2.0">
  <a href="https://discord.gg/4U6WPSdSa9"><img src="https://img.shields.io/badge/Discord-Join%20Chat-5865F2?logo=discord&logoColor=white" alt="Discord Community"></a>
  <a href="https://ko-fi.com/playbridgeapp"><img src="https://img.shields.io/badge/Ko--fi-Support%20us-F16061?logo=ko-fi&logoColor=white" alt="Support PlayBridge on Ko-fi"></a>
</p>

<p align="center">
  <a href="https://github.com/playbridgeapp/playbridge/releases?q=phone&expanded=true"><img src="https://img.shields.io/badge/Phone-releases-3DDC84?logo=android&logoColor=white" alt="Phone releases"></a>
  <a href="https://github.com/playbridgeapp/playbridge/releases?q=tv-player&expanded=true"><img src="https://img.shields.io/badge/TV%20Player-releases-3DDC84?logo=android&logoColor=white" alt="TV Player releases"></a>
  <a href="https://github.com/playbridgeapp/playbridge/releases?q=geckoview&expanded=true"><img src="https://img.shields.io/badge/TV%20Browser-releases-3DDC84?logo=firefoxbrowser&logoColor=white" alt="TV Browser releases"></a>
  <a href="https://testflight.apple.com/join/W4mM7jkd"><img src="https://img.shields.io/badge/iPhone-TestFlight-0D96F6?logo=apple&logoColor=white" alt="iPhone TestFlight"></a>
  <a href="https://testflight.apple.com/join/WgjHrskB"><img src="https://img.shields.io/badge/Apple%20TV-TestFlight-0D96F6?logo=apple&logoColor=white" alt="Apple TV TestFlight"></a>
  <a href="https://github.com/playbridgeapp/playbridge/releases?q=desktop&expanded=true"><img src="https://img.shields.io/badge/Desktop-releases-0078D4?logo=flutter&logoColor=white" alt="Desktop releases"></a>
  <a href="https://github.com/playbridgeapp/playbridge/releases?q=cli+NOT+desktop&expanded=true"><img src="https://img.shields.io/badge/CLI-releases-555555?logo=rust&logoColor=white" alt="CLI releases"></a>
  <a href="https://github.com/playbridgeapp/playbridge/releases?q=extension&expanded=true"><img src="https://img.shields.io/badge/Extension-releases-FF7139?logo=firefoxbrowser&logoColor=white" alt="Extension releases"></a>
</p>

<p align="center">
  <img src="docs/screenshots/cast-flow.png" alt="Find media on a phone and play it on a TV" width="720">
</p>

PlayBridge is an open-source casting suite. You find media on a phone, desktop computer, or web browser, and you play it on a larger screen.

PlayBridge sends media from the built-in browser or local storage to **Android TV**, **Fire TV**, **Apple TV**, or **Desktop** (macOS, Windows, and Linux). PlayBridge also sends media to any **DLNA TV** without a receiver app. All traffic stays on your local network. PlayBridge does not use accounts or cloud servers.

> [!WARNING]
> **PlayBridge is alpha software.** Expect bugs, incomplete features, and breaking changes between releases. You can send feedback and bug reports on GitHub or Discord.

## Table of Contents

- [Installation and Store Listings](#installation-and-store-listings)
- [How to Connect and Cast](#how-to-connect-and-cast)
- [Screenshots](#screenshots)
- [Features](#features)
- [Sender Feature Matrix](#sender-feature-matrix)
- [Receiver Feature Matrix](#receiver-feature-matrix)
- [Components](#components)
- [Documentation](#documentation)
- [Build Instructions](#build-instructions)
- [Contributing](#contributing)
- [AI Policy](#ai-policy)
- [Acknowledgments](#acknowledgments)
- [License](#license)
- [Contact](#contact)

<a id="installation"></a>
<a id="installation--store-listings"></a>

## Installation and Store Listings

<a id="store-listings"></a>

### Official Store Listings

You can install PlayBridge senders, receivers, and browser extensions from these official stores:

* **Android Phone (Sender)**:
  * <a href="https://play.google.com/store/apps/details?id=com.playbridge.sender"><img src="https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png" alt="Get PlayBridge on Google Play" height="80"></a>
  * Or download the latest `phone` APK from [GitHub Releases](https://github.com/playbridgeapp/playbridge/releases).
* **iPhone and iPad (Sender, TestFlight beta)**:
  * <a href="https://testflight.apple.com/join/W4mM7jkd"><img src="https://img.shields.io/badge/Join_the_beta-TestFlight-0D96F6?style=for-the-badge&logo=apple&logoColor=white" alt="Join the iPhone beta on TestFlight" height="44"></a>
* **Browser Extension (Sender for Firefox and Chrome)**:
  * **Firefox Add-ons**: <a href="https://addons.mozilla.org/en-US/firefox/addon/playbridge-video-detector/"><img src="https://img.shields.io/badge/Firefox_Add--ons-FF7139?style=for-the-badge&logo=firefox-browser&logoColor=white" alt="Firefox Add-ons" height="44"></a>
  * **Chrome Web Store**: <a href="https://chromewebstore.google.com/detail/playbridge-video-detector/gofdcnocpnieoonficfnfccolcocoaim?hl=en"><img src="https://img.shields.io/badge/Chrome_Web_Store-4285F4?style=for-the-badge&logo=google-chrome&logoColor=white" alt="Chrome Web Store" height="44"></a>
* **Android TV (Player, Open Testing)**:
  * <a href="https://play.google.com/store/apps/details?id=com.playbridge.player"><img src="https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png" alt="Get PlayBridge for Android TV on Google Play" height="80"></a>
* **Apple TV (Player, TestFlight beta)**:
  * <a href="https://testflight.apple.com/join/WgjHrskB"><img src="https://img.shields.io/badge/Join_the_beta-TestFlight-0D96F6?style=for-the-badge&logo=apple&logoColor=white" alt="Join the Apple TV beta on TestFlight" height="44"></a>

### Receiver and Manual Installation

- **Android TV and Fire TV (receiver)**:
  - Open the **Downloader** app on your TV. Enter code `9557748` to install the TV Player directly.
  - Or download the latest `tv-player` APK from [GitHub Releases](https://github.com/playbridgeapp/playbridge/releases). Then sideload the APK on your TV.
  - *Note:* On first launch, the TV app requests the "Display over other apps" permission. The receiver needs this permission to move to the foreground when a cast arrives.
  - Optional: Download the **TV Browser** APK (GeckoView with uBlock Origin) from [TV Browser Releases](https://github.com/playbridgeapp/playbridge/releases). This APK adds an ad-blocked web browser to the TV Player.
- **Apple TV (receiver)**:
  - Install the TestFlight app on your Apple TV.
  - Open the [TestFlight beta link](https://testflight.apple.com/join/WgjHrskB) on an iPhone, iPad, or Mac that uses the same Apple Account. The PlayBridge app then appears in TestFlight on your Apple TV.
  - Or build and install the app from Xcode. See the [TV README](tv/).
  - If you only have an Apple TV, you cannot open the public link on the TV. Send an email to [hello@playbridge.app](mailto:hello@playbridge.app) to request an invite. Then enter the invite code under **Redeem** in TestFlight on your Apple TV.
- **Desktop (receiver and sender)**:
  - Download the build for your OS from [GitHub Releases](https://github.com/playbridgeapp/playbridge/releases) (`playbridge-desktop-windows-*.zip`, `-linux-*.tar.gz`, or `-macos-*.zip`).
  - On Linux, install `libmpv2` before you run the app.
  - The macOS build does not have a code signature. On first launch, right-click the app and select **Open**.
- **CLI (sender and receiver)**:
  - On macOS or Linux, run `curl -fsSL https://playbridge.app/install.sh | sh`.
  - On Windows PowerShell, run `irm https://playbridge.app/install.ps1 | iex`.
  - You can also download manual archives from [GitHub Releases](https://github.com/playbridgeapp/playbridge/releases).
- **DLNA TVs**:
  - You do not need to install an app on a DLNA TV. The phone app finds DLNA renderers on your local network automatically.
- **In-app updates**:
  - The phone app and the Android TV app check for new releases. You can install updates inside each app so sideloaded builds stay current.

<a id="how-to-connect--cast"></a>

## How to Connect and Cast

You can find receivers and cast media from a phone, a browser extension, the Desktop app, or the CLI.

### 1. Connect to the Same Wi-Fi Network

Connect your sender device and your target receiver to the **same local Wi-Fi network**.

Senders include the Phone app, the Desktop app, the Browser Extension, and the Rust CLI. Receivers include Android TV, Apple TV, the Desktop app, and DLNA Smart TVs.

### 2. Find and Pair a Receiver

- **Automatic discovery**: Open PlayBridge on your phone or Desktop app. Tap the **device chip** to see receivers on your network (via mDNS and UPnP).
- **Manual IP connection**: If a receiver does not appear in the list, enter the IP address of the receiver. The receiver shows this IP address on its home screen.
- **Secure 6-digit pairing**: On your first connection to a PlayBridge receiver, the receiver shows a **6-digit pairing PIN**. Enter this PIN on your sender to start an encrypted `wss://` connection. Paired devices reconnect automatically in future sessions.
- **DLNA and UPnP Smart TVs**: PlayBridge finds DLNA and UPnP renderers on your local network automatically. These TVs do not need a pairing PIN.

### 3. Choose a Sender

- 📱 **Android Phone App**: Use the built-in browser with an ad blocker to open video websites. You can also load IPTV playlists or cast local phone files.
- 📱 **iPhone and iPad App**: Use the built-in browser with an ad blocker to open video websites. You can also load M3U playlists or cast local files.
- 🖥️ **Desktop App (Receiver and Sender)**: Play incoming casts from phone senders and the browser extension. You can also cast local video files (with drag-and-drop) or stream URLs to TVs.
- 🧩 **Browser Extension (Firefox and Chrome)**: Detect streams in active browser tabs. Send those streams to your TV through the Desktop app.
- 💻 **Rust CLI (`playbridge`)**: Use the terminal dashboard to find receivers and cast local files or URLs. You can also host a browser receiver or receive casts with `mpv`:
  ```bash
  playbridge                         # Open the dashboard
  playbridge discover                # Open dashboard discovery
  playbridge send video.mp4          # Open Cast with media preselected
  playbridge browser video.mp4       # Host and pair a browser receiver
  playbridge receiver                # Start the mpv receiver in the dashboard
  ```

## Screenshots

**Browse and cast from a phone**

| Console hub | Built-in browser |
|:---:|:---:|
| <img src="docs/screenshots/phone-hub.jpg" alt="Console hub connected to the TV" width="170"> | <img src="docs/screenshots/phone-browser.jpg" alt="Built-in browser with cast" width="170"> |

**Use a phone as the remote**

| Context-aware remote | Touchpad remote | D-Pad remote | Keyboard remote |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/phone-remote-context.jpg" alt="Context-aware remote" width="170"> | <img src="docs/screenshots/phone-remote-touchpad.jpg" alt="Touchpad mode" width="170"> | <img src="docs/screenshots/phone-remote-dpad.jpg" alt="D-Pad mode" width="170"> | <img src="docs/screenshots/phone-remote-keyboard.jpg" alt="Keyboard input mode" width="170"> |

**Android TV receiver**

| Pairing screen | Player and details | Settings |
|:---:|:---:|:---:|
| <img src="docs/screenshots/tv-pairing.png" alt="Android TV pairing screen" width="230"> | <img src="docs/screenshots/tv-preplay.jpg" alt="Android TV player and details" width="230"> | <img src="docs/screenshots/tv-settings.png" alt="Android TV settings screen" width="230"> |

| Favorites | History |
|:---:|:---:|
| <img src="docs/screenshots/tv-favourite.png" alt="Android TV favorites" width="230"> | <img src="docs/screenshots/tv-history.png" alt="Android TV history" width="230"> |

**Apple TV receiver**

| Pairing screen | Player and details | Settings |
|:---:|:---:|:---:|
| <img src="docs/screenshots/apple-tv-pairing.jpg" alt="Apple TV pairing screen" width="230"> | <img src="docs/screenshots/apple-tv-preplay.jpg" alt="Apple TV player and details" width="230"> | <img src="docs/screenshots/apple-tv-settings.jpg" alt="Apple TV settings screen" width="230"> |

| Favorites | History |
|:---:|:---:|
| <img src="docs/screenshots/apple-tv-favourite.jpg" alt="Apple TV favorites" width="230"> | <img src="docs/screenshots/apple-tv-history.jpg" alt="Apple TV history" width="230"> |

**Desktop receiver**

| Pairing screen | Player and details | Settings |
|:---:|:---:|:---:|
| <img src="docs/screenshots/desktop-pairing.jpg" alt="Desktop pairing screen" width="230"> | <img src="docs/screenshots/desktop-preplay.jpg" alt="Desktop player and details" width="230"> | <img src="docs/screenshots/desktop-settings.jpg" alt="Desktop settings screen" width="230"> |

| Favorites | History |
|:---:|:---:|
| <img src="docs/screenshots/desktop-favourite.jpg" alt="Desktop favorites" width="230"> | <img src="docs/screenshots/desktop-history.jpg" alt="Desktop history" width="230"> |

**Browser extension**

| Connected | Detected streams | Detected subtitles | Open URL options |
|:---:|:---:|:---:|:---:|
| <img src="docs/screenshots/ext-connected.jpg" alt="Extension connected" width="170"> | <img src="docs/screenshots/ext-video-streams.jpg" alt="Detected video streams" width="170"> | <img src="docs/screenshots/ext-subtitles.jpg" alt="Detected subtitles" width="170"> | <img src="docs/screenshots/ext-open-url.jpg" alt="Open URL options" width="170"> |

## Features

- **Built-in browser and detection**: The Android phone app includes a GeckoView browser with an ad blocker. It detects direct files, HLS, DASH, and MSE or blob players and casts them with one tap.
- **Multi-platform receivers**: PlayBridge provides native receivers for Android TV, Fire TV, Apple TV, and desktop computers. You can also cast to any DLNA or UPnP renderer without a receiver app.
- **Playlists**: Queue detected browser media and local phone files to play on a receiver.
- **Phone remote**: Control the receiver with a touchpad, a D-pad, a keyboard, and playback buttons. The remote adapts to the active browser or player screen.
- **Local files and IPTV**: Cast video files from phone storage to any receiver. Load M3U and IPTV playlists.
- **Downloads**: Save streams to your phone with a WorkManager queue. PlayBridge transmuxes HLS to MP4 during download and saves the video to your gallery.
- **Dual player engines**: The Android TV receiver uses ExoPlayer and MPV. It switches engines automatically when a stream fails.
- **Secure pairing**: PlayBridge pairs devices with a 6-digit code. It encrypts connections over `wss://` with certificate pinning.
- **Local-network privacy**: All traffic stays on your local network. PlayBridge uses no accounts, no cloud servers, and the MPL-2.0 license.

## Sender Feature Matrix

| Feature | Android phone | iPhone and iPad | Desktop app | Browser extension |
|---|---|---|---|---|
| Supported platforms | Android | iOS, iPadOS | macOS, Windows, Linux | Firefox and Chromium browsers |
| Receiver targets | PlayBridge receivers, DLNA renderers, and UPnP renderers | PlayBridge receivers | PlayBridge receivers | Receiver selected in Desktop, or Desktop itself |
| Secure receiver pairing | ✓ | ✓ | ✓ | Desktop handles pairing |
| Built-in browser and stream detection | GeckoView. Detects direct files, HLS, DASH, and MSE or blob players. | WKWebView. Detects direct files, HLS, and DASH. | Through the browser extension | Detects direct files, HLS, DASH, and MSE players in browser tabs. |
| Stream quality selection | ✓ | ✓ | Through the browser extension | HLS quality selection |
| Subtitle detection and attachment | ✓ | ✓ | No | Detects subtitles only. Does not send attached subtitles to Desktop yet. |
| Local file casting | ✓ | ✓ | ✓. Supports drag-and-drop and multi-file playlists. | No |
| IPTV and custom collections | ✓ | ✓ | No | No |
| Downloads | ✓ | No | No | No |
| Ad blocking | uBlock Origin | WebKit content blocker with EasyList and custom rules | No | No |
| Queue support | ✓. Supports website and local-file playlists. | ✓ | Multi-file playlists | Single detected item |
| Remote controls | Transport, seek, volume, D-pad, touchpad, keyboard, and track selection | Transport, seek, D-pad, touchpad, and track selection | Transport, seek, and playlist navigation | Use Desktop or a phone remote |
| Local playback on the sender | ✓. Uses the native phone player. | ✓. Uses the native phone player. | ✓ | Plays in Desktop when no receiver is active |
| Companion app required | No | No | No | PlayBridge Desktop |

Stream detection depends on the data that each browser exposes. Some protected streams need captured request headers. Some MSE or blob players play only inside their original web page.

## Receiver Feature Matrix

| Feature | Android TV and Fire TV | Apple TV | Desktop | DLNA and UPnP TV |
|---|---|---|---|---|
| Supported platforms | Android TV, Fire TV | tvOS | macOS, Windows, Linux | Compatible smart TVs and renderers |
| Receiver installation | PlayBridge TV app | PlayBridge TV app ([TestFlight](https://testflight.apple.com/join/WgjHrskB)) | PlayBridge Desktop app | None |
| Playback engines | Media3, ExoPlayer, and MPV | AVPlayer and MPV | MPV | Built-in TV player |
| Direct streams, HLS, DASH, and local files | ✓ | ✓ | ✓ | Depends on the renderer. The phone proxies local files and header-protected HLS. |
| Secure, encrypted pairing | ✓ | ✓ | ✓ | Not applicable. Uses standard local-network DLNA. |
| Phone playback controls | Transport, seek, volume, and track selection | Transport, seek, and track selection | Transport, seek, system volume, and track selection | Play, pause, stop, and seek. No volume or track selection. |
| Episode queue and auto-advance | ✓ | ✓ | ✓ | The phone manages the queue. The phone must stay active. |
| Resume and watch-progress tracking | ✓ | ✓ | ✓ | ✓. Works when the renderer reports usable playback status. |
| External subtitles and audio or subtitle selection | ✓ | ✓ | ✓ | Not supported through PlayBridge |
| Receiver history and bookmarks | ✓ | ✓ | ✓ | No receiver UI. Progress stays on the phone. |
| Web playback on the receiver | Optional GeckoView plugin or system WebView | No | Browser-extension bridge | No |
| In-app updates | ✓ | No | ✓ | Not applicable |

Media and codec support depends on the playback engine, the operating system, and the device hardware. DLNA behavior varies between TV manufacturers and models.

## Components

PlayBridge uses one repository for all projects. Each component has its own documentation:

1. **[Phone App](mobile/)** (`mobile/`): Sender app with a built-in browser, local files, video detection, and remote controls. [Changelog](mobile/android/CHANGELOG.md)
2. **[TV Apps](tv/)** (`tv/`): Receivers for Android TV (player and browser APKs) and Apple TV. [Changelog](tv/android/CHANGELOG.md) · [tvOS changelog](tv/apple/CHANGELOG.md)
3. **[Desktop App](desktop/)** (`desktop/`): Flutter desktop receiver and sender that plays casts with libmpv. [Changelog](desktop/CHANGELOG.md)
4. **[Browser Extension](extension/)** (`extension/`): Firefox and Chromium extension that casts media from desktop browser tabs.
5. **[Rust Cast](cast/)** (`cast/core/`, `cast/receiver/`, `cast/ffi/`): Portable discovery and casting core, secure receiver runtime, and UniFFI, C, JNI, and Dart bindings.
6. **[Rust Stream Proxy](stream-proxy-rust/)** (`stream-proxy-rust/`): High-performance Rust stream proxy with MediaFlow AES-256 encryption.
7. **[Rust CLI](cli/)** (`cli/`): Command-line client (`playbridge`) for Rust Core.
8. **[Shared Module](shared/)** (`shared/`): Shared Kotlin module for the phone and TV Android builds. It uses the Kotlin Multiplatform plugin for player engines and protocol bindings.
9. **[Protocol](protocol/)** (`protocol/`): AsyncAPI WSS contract, connection flow documentation, and protobuf bindings.

## Documentation

Read these documents for project details:

- **[Design System](DESIGN.md)**: Visual language, color tokens, typography, and component specifications.
- **[Contributing](CONTRIBUTING.md)**: Setup instructions and contribution rules.
- **[Security Policy](SECURITY.md)**: Security rules and vulnerability reporting.
- **[WSS Protocol Flow](protocol/docs/WSS_FLOW.md)**: Discovery, TLS pinning, SAS pairing, authentication, commands, status events, and compatibility rules. See also the [AsyncAPI contract](protocol/asyncapi.yaml).
- **[Feature Gap Matrix](docs/FEATURE_GAPS.md)**: Code-backed parity matrix for senders and receivers (shipped, partial, stub, or absent). The tables above summarize user features.

### Cast Demo Page

Websites can cast directly with `window.playbridge.cast()`. Websites can also open a lazy queue with `window.playbridge.linkCast()`. The website manages that queue while the page stays open. A linked session can replace items, append items, jump inside the TV playlist, and answer bounded `needitems` events. Playback controls stay in the PlayBridge Remote. The user approves each exact website origin and can remove that permission under **Settings → Browser → Website casting permissions**.

Websites that reference LAN media servers declare up to 16 exact `privateNetworkOrigins`. Each entry specifies a scheme, a host, and a port with no wildcards or subnets. PlayBridge asks for separate grants between the website and each media origin. PlayBridge keeps webpage headers on the exact origin of each resource. Native receivers also check manifest children and redirects again. When you reset private-origin grants, PlayBridge keeps the basic casting permission for that website.

The unified `play()` API also supports local playback on the phone and external destinations, based on their capabilities. See [Bridged Apps](docs/bridged-apps.md#unified-playback-destinations).

Open **[playbridge.app/cast-demo](https://playbridge.app/cast-demo/)** in the PlayBridge phone browser to test direct payloads, linked lazy queues, and browser detection. The demo source is in [`web/site/static/cast-demo/`](web/site/static/cast-demo/index.html).

## Build Instructions

### Prerequisites

- **Android apps**: Android Studio, JDK 17 or newer (the Gradle toolchain for the phone uses JDK 21), and Android SDK 37.
- **Desktop**: Flutter SDK (Dart `^3.6`) and `libmpv`.
- **Apple TV**: Xcode. Swift Package Manager resolves the dependencies. See [tv/](tv/).
- **Browser Extension**: Node.js and `pnpm`.
- **Rust Core and Proxy**: Rust 1.91 or newer (`cargo`). The current workspace `Cargo.lock` needs this version.

### Building

Run these commands from the repository root:

```bash
# Phone app
(cd mobile/android && ./gradlew :app:assembleFossDebug)

# TV player & browser
(cd tv/android && ./gradlew :player:app:assembleFossDebug :geckoview-plugin:app:assembleDebug)

# Desktop
(cd desktop && flutter pub get && flutter run)    # -d macos | windows | linux

# Browser extension
(cd extension && pnpm install && pnpm build)

# Rust core & stream proxy
cargo build --workspace
cargo test --workspace
```

## Contributing

PlayBridge welcomes contributions. See [CONTRIBUTING.md](CONTRIBUTING.md) for setup instructions and contribution rules.

## AI Policy

PlayBridge targets phones, TVs, desktop computers, and browsers. The project uses AI tools to build and maintain this cross-platform scope while PlayBridge stays open source and free.

AI is a development tool, not a replacement for engineering judgment. All contributions must meet the same standards, with or without AI tools:

- **Ownership**: Understand, test, and take responsibility for every change that you submit.
- **Reviewability**: Keep each change focused, clear, and easy to review.
- **Maintainability**: Do not submit generated code that you cannot explain or maintain.
- **Quality**: Meet all security, compatibility, and test requirements of the project.

## Acknowledgments

PlayBridge drew design ideas and lessons from these open-source projects. We thank their authors and communities:

- **[Swiftfin](https://github.com/jellyfin/Swiftfin)** and **[Streamyfin](https://github.com/streamyfin/streamyfin)**
- **[VLC for iOS and tvOS](https://github.com/videolan/vlc-ios)**
- **[mpvEx](https://github.com/marlboro-advance/mpvEx)**, **[mpvNova](https://github.com/Laskco/mpvNova)**, and **[Player](https://github.com/moneytoo/Player)**

All trademarks and copyrights belong to their owners.

## License

PlayBridge uses the **Mozilla Public License 2.0 (MPL-2.0)** for its own source code. See [LICENSE](LICENSE). Third-party components keep their own licenses. See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) for notices and distribution rules.

> This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
> If a copy of the MPL was not distributed with this file, You can obtain one at
> https://mozilla.org/MPL/2.0/.

The player APK for Android TV includes GPL-3.0 components (`mpv-android` and `nextlib`). Because of these components, GPL-3.0 terms apply to that distributed APK as a whole. This does not change the MPL-2.0 license of the PlayBridge source code. The TV browser includes uBlock Origin (GPL-3.0) as a separate component with its own notices and source rules. Other native media builds also need license checks for each release.

The PlayBridge name and logos identify the official apps. See [TRADEMARKS.md](TRADEMARKS.md) for the fork and redistribution policy. Contributors must read and sign [CLA.md](CLA.md). See [CONTRIBUTING.md](CONTRIBUTING.md) for details. Read [docs/licensing.md](docs/licensing.md) to see why PlayBridge uses MPL-2.0 and a CLA.

## Contact

For questions, feedback, or support, send an email to [hello@playbridge.app](mailto:hello@playbridge.app).

To support development, [donate on Ko-fi](https://ko-fi.com/playbridgeapp).

For security issues, read the [Security Policy](SECURITY.md).
