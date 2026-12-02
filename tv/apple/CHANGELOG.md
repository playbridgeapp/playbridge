# Changelog — PlayBridge TV (tvOS)

Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.17.0] — 2026-12-01 (build 12)

> **Works best together**: Watch Together and phone subtitle style and fonts need PlayBridge Phone 0.17.0 on Android or iPhone, which follows in its own 0.17.0 release. Everyone in a party should use 0.17.0.

### Added
- **Redesigned app**: Home shows readiness, the name phones see, the number of connected phones and a Bookmarks row; first run shows the QR code and steps until a phone is paired. Settings is grouped into Playback, Subtitles, Skip, Phones, Appearance, About and Advanced, with the right-hand pane following focus.
- **Bookmarks**: Hold a bookmark to resume, start over or remove it.
- **One player look**: mpv and AVPlayer share the same controls: pill buttons, side panels for audio, subtitles, speed and settings, corner cards, skip intro/recap and "Paused from <phone>" confirmations.
- **Watch Together**: Join a party with the code shown on the TV, or be added by a paired phone. The TV follows the party's play, pause, seek, speed and stop, shows who's in the party, and returns to the party screen when a video stops or ends. Only Back, Close or Leave party leaves.
- **Subtitle style and fonts**: Size, Font, Background, Edge and "Use this style on pre-styled subtitles too", with a preview, on the TV or from a paired phone. A paired phone can install up to five custom fonts (30 MB in all).
- **Preferred languages**: Both players follow the audio and subtitle languages sent with a cast, then the TV's own languages. A track you pick by hand stays for the rest of the cast, a saved "off" for subtitles wins, and each playlist item uses its own languages.
- **Pre-play**: Shows the title over the full artwork, with nothing else on screen. The title pulses while the video loads, then fills from left to right as the countdown runs, and playback starts when it is full. Select starts at once, and with a saved place Down starts from the beginning. The title is the logo the sender passes, or plain text when there is none.
- **Pre-play is opt-in**: The pre-play screen now appears only when the sender asks for it with `preplay` and the cast has artwork. Artwork alone, and single play commands, go straight to playback. A sender's skip-pre-play choice still wins.

### Fixed
- **Cut streams in mpv**: When a server closes the connection early, mpv asks for the rest. If playback still stops moving, the player reloads at the last good position, at most twice without progress and six times per video, then shows "The video stopped loading" instead of freezing.
- **Compressed HLS playlists in mpv**: Sites that serve gzip-compressed playlists play with video and a normal seek bar instead of audio only.
- **Memory growth in long website casts**: Playing a long video from a website no longer makes the app use more and more memory until the system closes it after an hour or so.
- **Audio dropouts with surround sound**: 5.1 audio no longer cuts out for a moment now and then. On an HDMI connection that supports eight channels, surround soundtracks are sent to the TV as 7.1.
- **Watch party after a failed video**: If a party video fails and you close the error, the party screen now offers **Rejoin video**, which reloads the video at the party's current position, instead of only Leave party.
- **Seek bar after a seek**: On AVPlayer, the seek bar circle no longer goes forward, back and forward again after you seek in an HLS stream. It stays on the target until playback gets there.

## [0.16.0] — 2026-10-31 (build 11)

> **mpv is now the default player.** A saved choice is kept; if you never picked one, playback now uses mpv. AVPlayer stays available in Settings, and mpv takes over when AVPlayer fails.

### Added
- **Redesigned mpv controls**: An Apple-style transport with a white seek bar, chapter gaps, skip-segment bands and the buffered range; Loop, Speed, Switch, Subtitles, Audio and Playlist buttons; an Info panel on Down with Info, Chapters (as thumbnail cards) and Settings; and touch scrubbing on the Siri Remote while paused.
- **Chapters**: Chapter navigation on the TV in both players, and chapter and buffered-range data sent to phones for their seek bar.
- **Skip intro and credits**: Skip segments from IntroDB and TheIntroDB with a Skip button in both players. Choose the provider in Settings.
- **Player settings on the TV and from the phone**: Speed, Fit/Zoom/Fill scaling and subtitle sync, from the Settings tab and AVPlayer's menus or from the phone remote.
- **Images and music**: Mixed playlists with images (including slideshows with a display duration, and pan, zoom and rotate from the phone) and music with artwork, title, artist and album.
- **Error screen**: When mpv can't play an item it shows the reason with Try Again, Next and Close instead of failing silently, and reports the error to the phone.
- **Phone controls the whole app**: The phone remote's D-pad, OK, Back and Home move around the app while it's idle. Allowing or denying a pairing still needs the Siri Remote.
- **Website casts through a built-in proxy**: Video, subtitles and images a website sends (page casts and linked pages) play through a proxy inside the app that only reaches public addresses and the local-network addresses the website was allowed. Videos you pick in the phone's cast sheet still play directly.
- **Receiver capabilities**: The app tells phones which remote keys and player settings it supports, so their remotes only show working controls. It keeps the queue item ids phones send.

### Changed
- **Playlist**: A bottom sheet of artwork cards replaces the side list, and Playlist is hidden for a one-item queue.
- **Preplay artwork**: Sharp 4K backdrops and posters, without the blur.
- **Subtitles from senders**: Subtitles sent with their own headers and labels (`subtitleResources`) now load, show their label, and can be picked from the phone.

### Fixed
- **AVPlayer failures**: When AVPlayer fails after loading, or before an item was ever ready, mpv takes over at the same position instead of hanging on a spinner.
- **Stalled playback**: Playback that keeps buffering without progress moves to mpv or shows the error screen.
- **Volume between casts**: The app volume keeps its level from one cast to the next.
- **Remote and controls**: Phone ±15 s works while paused, Back steps out one level at a time, Play/Pause always toggles, audio picks carry to the next item, and the Skip Segments setting is focusable.
- **Subtitles you add from the phone**: A subtitle added during a website cast, such as a file served by the phone, loads instead of being refused.
- **Pairing requests on any screen**: A pairing code now appears above whatever the TV is showing, including during playback, instead of only on Pair Device. Back cancels it.
- **Pairing and sidebar**: The pairing screen shows the port without a separator, sidebar titles stay on one line, and Remove All asks for confirmation.

## [0.15.0] — 2026-10-09 (build 6)

### Added
- **Playback controls**: Receiver-owned queue controls, late subtitle attachment, an explicit player-switching menu and native playback progress callbacks.
- **Still watching**: Configurable reminders during long playback sessions.
- **Top Shelf and About**: Add Apple TV 4K @2x Top Shelf images and an About section with the privacy policy address and app version.

### Changed
- **MPV playback**: Use standard LGPL MPVKit 1.0.0, aligned with the phone, with gpu-next video and AVFoundation audio; remove the old AudioUnit patch and VLC engine.
- **Platform support**: Lower the minimum tvOS version from 26.4 to 17.0; dependencies, including SwiftProtobuf, now use Swift Package Manager without CocoaPods.
- **Private casts**: Honor the receiver-history preference and preserve cast progress across episode transitions.

### Fixed
- **HDR output**: Switch the display to HDR10/HLG after MPV identifies the media's color information instead of playing HDR in SDR mode.
- **Playback continuity**: Improve subtitle selection, track preferences and sender status during episode changes and player switching.
- **Store validation**: Clamp embedded frameworks' minimum OS version to the deployment target.

### Security
- **Pairing credentials**: Protect persisted pairing tokens and avoid echoing authentication secrets in receiver responses.

## [0.3.0] — 2026-06-28 (build 5)

### Added
- **SAS Pairing Handshake**: Implemented the Secure Association Service (SAS) pairing handshake, generating and displaying short authentication strings for secure out-of-band authentication. (#66)
- **Pairing View**: Updated the pairing UI with verification screens and controls to validate connecting senders. (#66)

## [0.2.0] — 2026-06-21 (build 4)

### Added
- **Gated History**: Option to disable casting history under Settings. (#49)
- **Security-First Cast Connections**: Enforced `wss://` secure websocket connections exclusively and removed plaintext WS fallbacks. (#41)

### Fixed
- Fixed IPv6 connection wrapping/parsing issues. (#44)

### 

## [1.0.1] — 2026-06-12 (build 3)

### Added
- Honor `start_position_ms` (resume) in all three engines — AVPlayer, VLC, and MPV — via initial seek time. (#12)
- Emit `playlist_status` (Android-compatible format) on queue changes and client connect, enabling phone-side queue re-attach and watch-progress tracking. (#12)
- Session-scoped track preferences: audio/subtitle picks carry across episodes in all engines despite per-item player recreation. (#12)

### Changed
- **MPV player instances reused across episodes**: faster episode transitions in binge sessions. (#14)

## [1.0] — 2026-06 (build 2)

Initial tvOS receiver: WebSocket server with pairing, AVPlayer/VLC/MPV engines with in-player switching, now-playing context broadcast, MPVKit/VLCKit 4.0 (AV1) support.
