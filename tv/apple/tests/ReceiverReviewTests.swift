import CryptoKit
import Foundation
import CoreGraphics

// Host runner exercises the production queue without importing the protobuf package.
#if !canImport(SwiftProtobuf)
struct Playbridge_PlayPayload {
    private var suppliedID: String?
    var preferredAudioLanguage: String?
    var preferredSubtitleLanguage: String?
    var hasItemID: Bool { suppliedID != nil }
    var itemID: String {
        get { suppliedID ?? "" }
        set { suppliedID = newValue }
    }
}
#endif

private struct TestHistoryKeyProvider: HistoryKeyProvider {
    let key: SymmetricKey
    func loadOrCreateKey() throws -> SymmetricKey { key }
}

private struct UnavailableHistoryKeyProvider: HistoryKeyProvider {
    func loadOrCreateKey() throws -> SymmetricKey { throw NSError(domain: "HistoryTest", code: 1) }
}

@main
struct ReceiverReviewTests {
    static func main() {
        var credentials = PairingCredentialState()
        credentials.authorize(deviceUUID: "phone-a", deviceName: "A", token: "test-a")
        credentials.authorize(deviceUUID: "phone-b", deviceName: "B", token: "test-b")
        var connections = ConnectionAuthorization<Int>()
        connections.authorize(1, token: "test-a")
        assert(connections.isAuthorized(1, credentials: credentials))
        assert(!connections.isAuthorized(2, credentials: credentials), "An authenticated phone must not authorize another socket")
        connections.authorize(2, token: "test-b")
        credentials.forgetDevice(deviceUUID: "phone-a")
        assert(!connections.isAuthorized(1, credentials: credentials))
        assert(connections.isAuthorized(2, credentials: credentials))
        connections.remove(2)
        assert(!connections.isAuthorized(2, credentials: credentials))
        connections.authorize(3, token: "test-b")
        credentials.authorize(deviceUUID: "phone-b", deviceName: "B", token: "replacement")
        assert(!connections.isAuthorized(3, credentials: credentials), "Re-pairing revokes old sessions")
        connections.authorize(4, token: "replacement")
        connections.removeAll()
        assert(!connections.isAuthorized(4, credentials: credentials))
        connections.authorize(5, token: "replacement")
        credentials.forgetAllDevices()
        assert(!connections.isAuthorized(5, credentials: credentials))
        print("PASS: per-socket auth, disconnect, re-pairing, revocation and stop")

        let suite = "PlayBridgeTVReviewTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let keyProvider = TestHistoryKeyProvider(key: SymmetricKey(size: .bits256))
        let store = HistoryStore(defaults: defaults, keyProvider: keyProvider)
        let url = URL(string: "https://example.com/video.mp4?token=private-url-test-token")!
        store.addToHistory(url: url, title: "First", headers: ["Authorization": "Bearer private-test-token"])
        assert(store.history.count == 1)
        assert(defaults.data(forKey: "pb_playback_history") == nil)
        let encrypted = defaults.data(forKey: "pb_playback_history_encrypted_v1")!
        assert(encrypted.range(of: Data("private-test-token".utf8)) == nil,
               "History credentials must not be stored in plaintext")
        assert(encrypted.range(of: Data("private-url-test-token".utf8)) == nil,
               "Authenticated URLs must not be stored in plaintext")
        store.toggleFavorite(item: store.history[0])
        store.addToHistory(url: url, title: "Replay", headers: nil)
        assert(store.history.count == 1 && store.history[0].isFavorite)
        store.updateProgress(url: url, positionMs: 120_000, durationMs: 600_000)
        store.flushProgress()
        let restored = HistoryStore(defaults: defaults, keyProvider: keyProvider)
        assert(restored.history == store.history, "Restore must complete before subsequent mutations")
        assert(restored.history[0].resumePositionMs == 120_000)
        restored.updateProgress(url: url, positionMs: 29_000, durationMs: 600_000)
        assert(restored.history[0].resumePositionMs == nil)
        restored.updateProgress(url: url, positionMs: 120_000, durationMs: 600_000)
        restored.updateProgress(url: url, positionMs: 570_000, durationMs: 600_000)
        assert(restored.history[0].resumePositionMs == nil)
        restored.clearHistory()
        // Bookmarked entries survive clearHistory(); unbookmarking removes them before clearing.
        assert(HistoryStore(defaults: defaults, keyProvider: keyProvider).history.count == 1)
        restored.toggleFavorite(item: restored.history[0])
        restored.clearHistory()
        assert(HistoryStore(defaults: defaults, keyProvider: keyProvider).history.isEmpty)
        defaults.set(false, forKey: "enable_history")
        restored.addToHistory(url: url, title: nil, headers: nil)
        assert(restored.history.isEmpty)
        defaults.set(true, forKey: "enable_history")
        for index in 0..<110 {
            restored.addToHistory(url: URL(string: "https://example.com/\(index)")!, title: nil, headers: nil)
        }
        assert(restored.history.count == 100)
        assert(restored.history.first?.url.lastPathComponent == "109")
        restored.clearHistory()
        assert(HistoryStore(defaults: defaults, keyProvider: keyProvider).history.isEmpty)

        // A legacy plaintext record is migrated only after an encrypted copy is written.
        let legacyItem = PlaybackHistoryItem(
            url: url, title: "Legacy", timestamp: Date(), isFavorite: true,
            headers: ["Authorization": "Bearer legacy-token"], positionMs: nil, durationMs: nil)
        let encodedLegacy = try! JSONEncoder().encode([legacyItem])
        var legacyJSON = try! JSONSerialization.jsonObject(with: encodedLegacy) as! [[String: Any]]
        legacyJSON[0].removeValue(forKey: "positionMs")
        legacyJSON[0].removeValue(forKey: "durationMs")
        defaults.set(try! JSONSerialization.data(withJSONObject: legacyJSON), forKey: "pb_playback_history")
        let migrated = HistoryStore(defaults: defaults, keyProvider: keyProvider)
        assert(migrated.history.count == 1 && migrated.history[0].isFavorite)
        assert(defaults.data(forKey: "pb_playback_history") == nil)
        assert(defaults.data(forKey: "pb_playback_history_encrypted_v1") != nil)
        migrated.clearHistory()

        migrated.addToHistory(url: url, title: "Protected", headers: nil)
        let protectedData = defaults.data(forKey: "pb_playback_history_encrypted_v1")!
        let wrongKey = HistoryStore(
            defaults: defaults,
            keyProvider: TestHistoryKeyProvider(key: SymmetricKey(size: .bits256)))
        assert(wrongKey.storageUnavailable && wrongKey.history.isEmpty)
        wrongKey.addToHistory(url: url, title: "Must not overwrite", headers: nil)
        assert(defaults.data(forKey: "pb_playback_history_encrypted_v1") == protectedData)
        defaults.set(encodedLegacy, forKey: "pb_playback_history")
        let partialMigration = HistoryStore(
            defaults: defaults,
            keyProvider: TestHistoryKeyProvider(key: SymmetricKey(size: .bits256)))
        assert(partialMigration.storageUnavailable && partialMigration.history.count == 1)
        partialMigration.clearHistory()
        assert(!partialMigration.storageUnavailable)

        defaults.set(encodedLegacy, forKey: "pb_playback_history")
        let unavailable = HistoryStore(defaults: defaults, keyProvider: UnavailableHistoryKeyProvider())
        assert(unavailable.storageUnavailable && unavailable.history.count == 1)
        assert(defaults.data(forKey: "pb_playback_history") == encodedLegacy)
        unavailable.clearHistory()
        print("PASS: encrypted history, legacy migration, progress, restore/clear and bounds")

        for invalid in [Double.nan, .infinity, -.infinity, -1, Double.greatestFiniteMagnitude, Double(Int.max)] {
            assert(PlaybackTime.milliseconds(invalid) == 0)
            assert(PlaybackTime.seconds(invalid) == 0)
        }
        assert(PlaybackTime.milliseconds(1.25) == 1250)
        assert(PlaybackTime.seconds(3661.9) == 3661)
        print("PASS: unknown/overflow playback times cannot crash integer conversion")

        var timelineGate = PlaybackUIUpdateGate()
        assert(timelineGate.shouldUpdate(at: 0))
        assert(!timelineGate.shouldUpdate(at: 0.01))
        assert(!timelineGate.shouldUpdate(at: 0.09))
        assert(timelineGate.shouldUpdate(at: 0.11))
        assert(!timelineGate.shouldUpdate(at: 0.12))
        assert(!timelineGate.shouldUpdate(at: .nan))
        assert(!timelineGate.shouldUpdate(at: .infinity))
        timelineGate.reset()
        assert(timelineGate.shouldUpdate(at: 0.13))
        assert(timelineGate.shouldUpdate(at: 0)) // a clock reset cannot freeze the HUD
        print("PASS: playback timeline UI updates are bounded and reset for a new item")

        assert(PlaybackPauseCommand.targetPaused(for: "play", isPlaying: true) == false)
        assert(PlaybackPauseCommand.targetPaused(for: "play", isPlaying: false) == false)
        assert(PlaybackPauseCommand.targetPaused(for: "pause", isPlaying: true) == true)
        assert(PlaybackPauseCommand.targetPaused(for: "pause", isPlaying: false) == true)
        assert(PlaybackPauseCommand.targetPaused(for: "toggle", isPlaying: true) == true)
        assert(PlaybackPauseCommand.targetPaused(for: "play_pause", isPlaying: false) == false)
        assert(PlaybackPauseCommand.targetPaused(for: "stop", isPlaying: true) == nil)
        print("PASS: idempotent MPV play/pause and explicit toggle behavior")

        assert(PlaybackEngine.allCases.map(\.name) == ["AVPlayer", "MPV"])
        assert(PlaybackEngine.allCases.map(\.menuID) == [0, 2])
        assert(PlaybackEngine.capabilityPlayers == ["avplayer", "mpv"])
        assert(PlaybackEngine.defaultEngine == .mpv, "mpv plays the widest range; AVPlayer stays selectable")
        assert(PlaybackEngine.menuOrder(current: .avplayer) == [.avplayer, .mpv])
        assert(PlaybackEngine.menuOrder(current: .mpv) == [.mpv, .avplayer])
        assert(PlaybackEngine(command: "native") == .avplayer)
        assert(PlaybackEngine(command: "exo") == .avplayer)
        assert(PlaybackEngine(command: "vlc") == .mpv)
        assert(PlaybackEngine(command: "VLC") == .mpv)
        assert(PlaybackEngine(command: "mpv") == .mpv)
        assert(PlaybackEngine(command: "unsupported") == nil)
        let preferenceSuite = "playbridge-engine-migration-\(UUID().uuidString)"
        let engineDefaults = UserDefaults(suiteName: preferenceSuite)!
        defer { engineDefaults.removePersistentDomain(forName: preferenceSuite) }
        for legacy in ["vlc", "VLC"] {
            engineDefaults.set(legacy, forKey: "preferredPlayer")
            PlaybackEngine.migrateLegacyPreference(in: engineDefaults)
            assert(engineDefaults.string(forKey: "preferredPlayer") == "mpv")
            PlaybackEngine.migrateLegacyPreference(in: engineDefaults)
            assert(engineDefaults.string(forKey: "preferredPlayer") == "mpv")
        }
        for unchanged in ["avplayer", "mpv", "unsupported"] {
            engineDefaults.set(unchanged, forKey: "preferredPlayer")
            PlaybackEngine.migrateLegacyPreference(in: engineDefaults)
            assert(engineDefaults.string(forKey: "preferredPlayer") == unchanged)
        }
        engineDefaults.removeObject(forKey: "preferredPlayer")
        PlaybackEngine.migrateLegacyPreference(in: engineDefaults)
        assert(engineDefaults.string(forKey: "preferredPlayer") == nil)
        print("PASS: two engines/capabilities/menu targets and idempotent legacy VLC-to-MPV preference/command migration")

        var reusedAudioOptions = ["aid": "3", "mute": "yes", "volume": "75"]
        for (name, value) in MPVAudioPolicy.loadOptions(isPreBuffering: false) { reusedAudioOptions[name] = value }
        assert(reusedAudioOptions["aid"] == "auto" && reusedAudioOptions["mute"] == "no")
        assert(reusedAudioOptions["volume"] == "75")
        for (name, value) in MPVAudioPolicy.loadOptions(isPreBuffering: true) { reusedAudioOptions[name] = value }
        assert(reusedAudioOptions["aid"] == "auto" && reusedAudioOptions["mute"] == "yes")
        // Surround goes out as 7.1 when the route has 8 channels; everything else stays auto-safe.
        assert(MPVAudioPolicy.outputChannels(sourceChannels: 6, maxOutputChannels: 8) == "7.1")
        assert(MPVAudioPolicy.outputChannels(sourceChannels: 8, maxOutputChannels: 8) == "7.1")
        assert(MPVAudioPolicy.outputChannels(sourceChannels: 6, maxOutputChannels: 6) == "auto-safe")
        assert(MPVAudioPolicy.outputChannels(sourceChannels: 6, maxOutputChannels: 2) == "auto-safe")
        assert(MPVAudioPolicy.outputChannels(sourceChannels: 2, maxOutputChannels: 8) == "auto-safe")
        assert(MPVAudioPolicy.outputChannels(sourceChannels: 1, maxOutputChannels: 8) == "auto-safe")
        assert(MPVAudioPolicy.outputChannels(sourceChannels: 0, maxOutputChannels: 8) == "auto-safe")
        assert(MPVAudioPolicy.muteValue(isPreBuffering: false) == "no")
        assert(MPVAudioPolicy.muteValue(isPreBuffering: true) == "yes")
        assert(MPVAudioPolicy.muteValue(isPreBuffering: false, appMuted: true) == "yes")
        assert(MPVAudioPolicy.muteValue(isPreBuffering: true, appMuted: true) == "yes")
        let audioTestPath = "https://example.test/video?parts=1,2"
        assert(MPVAudioPolicy.loadArguments(path: audioTestPath, isPreBuffering: false) ==
               ["loadfile", audioTestPath, "replace", "-1", "aid=auto,mute=no"])
        assert(MPVAudioPolicy.loadArguments(path: "/tmp/movie.mp4", isPreBuffering: true) ==
               ["loadfile", "/tmp/movie.mp4", "replace", "-1", "aid=auto,mute=yes"])
        assert(MPVAudioPolicy.loadArguments(path: "/tmp/movie.mp4", isPreBuffering: false, appMuted: true) ==
               ["loadfile", "/tmp/movie.mp4", "replace", "-1", "aid=auto,mute=yes"])
        print("PASS: MPV per-file audio resets stale track IDs/preplay mute without touching outgoing tracks or volume")

        let playbackHeaders = MPVHTTPHeaders.fields(from: [
            "Range": "bytes=0-", "If-Range": "captured-etag",
            "User-Agent": "Browser UA", "Referer": "https://video.example.com/",
            "Authorization": "Bearer test-token", "Cookie": "session=test",
            "Accept": "video/mp4,video/*", "X-Test": "a\\b,c"
        ])
        assert(playbackHeaders == "Accept: video/mp4\\,video/*,Authorization: Bearer test-token,Cookie: session=test,Referer: https://video.example.com/,X-Test: a\\\\b\\,c")
        for name in ["range", "RANGE", "rAnGe", "if-range", "IF-RANGE", "uSeR-aGeNt"] {
            assert(MPVHTTPHeaders.fields(from: [name: "captured"]) == "")
        }
        assert(MPVHTTPHeaders.fields(from: nil) == "")
        assert(MPVHTTPHeaders.fields(from: [:]) == "")
        assert(MPVHTTPHeaders.fields(from: ["User-Agent": "Browser UA", "Range": "bytes=10-20"]) == "")
        assert(MPVHTTPHeaders.fields(from: ["Referer": "https://next.example.com/"]) == "Referer: https://next.example.com/")
        print("PASS: MPV owns byte ranges; playback headers preserve credentials/escaping and clear between items")

        let subtitles = ExternalSubtitleCatalog(urls: [
            "https://example.com/first.srt", "https://example.com/second.vtt",
            "https://example.com/first.srt", "not a valid URL"
        ])
        assert(subtitles.options.count == 2)
        assert(subtitles.options.map(\.id) == [-2, -3])
        assert(subtitles.option(for: -1) == nil)
        assert(subtitles.option(for: -3)?.name == "External subtitle 2")
        assert(subtitles.unloadedTracks(excluding: ["https://example.com/first.srt"]).map(\.id) == [-3])
        let (expanded, lateOption) = subtitles.appending(
            url: "https://example.com/late.vtt", name: "Detected English")
        assert(lateOption.id == -4 && lateOption.name == "Detected English")
        assert(expanded.option(for: -2)?.url == "https://example.com/first.srt")
        assert(expanded.appending(url: "https://example.com/late.vtt", name: "Again").0.options.count == 3)
        assert(ExternalSubtitleCatalog(urls: ["file:///tmp/local.srt"]).options.count == 1)
        assert(ExternalSubtitleCatalog(urls: ["javascript:alert(1)"]).options.isEmpty)
        print("PASS: external subtitle choices stay distinct from loaded tracks and Off")

        let subtitleRequest = ExternalSubtitleDownload.request(
            for: URL(string: "https://sub.example.com/track.vtt")!,
            playbackHeaders: [
                "Origin": "https://video.example.com",
                "User-Agent": "PlayBridge Test",
                "Authorization": "Bearer must-not-leak",
                "Cookie": "session=must-not-leak",
                "Referer": "https://video.example.com/?secret=must-not-leak"
            ])
        assert(subtitleRequest.value(forHTTPHeaderField: "Origin") == "https://video.example.com")
        assert(subtitleRequest.value(forHTTPHeaderField: "User-Agent") == "PlayBridge Test")
        assert(subtitleRequest.value(forHTTPHeaderField: "Authorization") == nil)
        assert(subtitleRequest.value(forHTTPHeaderField: "Cookie") == nil)
        assert(subtitleRequest.value(forHTTPHeaderField: "Referer") == nil)
        assert(ExternalSubtitleDownload.subtitleExtension(for: Data("WEBVTT\n\n00:00:01.000 --> 00:00:02.000".utf8)) == "vtt")
        assert(ExternalSubtitleDownload.subtitleExtension(for: Data("1\n00:00:01,000 --> 00:00:02,000\nHi".utf8)) == "srt")
        assert(ExternalSubtitleDownload.subtitleExtension(for: Data("<html>Forbidden</html>".utf8)) == nil)
        assert(ExternalSubtitleDownload.subtitleExtension(for: Data("#EXTM3U\n".utf8)) == nil)
        let subtitleURL = URL(string: "https://sub.example.com/track.vtt")!
        let subtitleFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("playbridge-test-\(UUID().uuidString).vtt")
        try! Data("WEBVTT\n\n00:01.000 --> 00:02.000\nHello".utf8).write(to: subtitleFile)
        let forbidden = HTTPURLResponse(url: subtitleURL, statusCode: 403, httpVersion: nil, headerFields: nil)!
        do {
            _ = try ExternalSubtitleDownload.prepare(file: subtitleFile, response: forbidden)
            assertionFailure("A 403 response must never be attached to the player")
        } catch ExternalSubtitleDownloadError.httpStatus(403) {
            // The original file remains available for the success-path assertion below.
        } catch { assertionFailure("Unexpected error: \(error)") }
        let ok = HTTPURLResponse(url: subtitleURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let prepared = try! ExternalSubtitleDownload.prepare(file: subtitleFile, response: ok)
        assert(prepared.pathExtension == "vtt")
        try! FileManager.default.removeItem(at: prepared)
        print("PASS: external subtitle download forwards only safe headers and validates text format")

        let vtt = ExternalSubtitleCues(data: Data("""
        WEBVTT

        NOTE Ignore this block
        not a subtitle

        intro
        00:01.000 --> 00:03.000 align:start
        <v Speaker>Hello &amp; welcome</v>

        00:02.000 --> 00:04.000
        Second line
        """.utf8))!
        assert(vtt.text(at: 0.9) == nil)
        assert(vtt.text(at: 1.5) == "Hello & welcome")
        assert(vtt.text(at: 2.5) == "Hello & welcome\nSecond line")
        assert(vtt.text(at: 3.5) == "Second line")
        assert(vtt.text(at: 5) == nil)
        assert(vtt.text(at: .nan) == nil)
        let srt = ExternalSubtitleCues(data: Data("1\n00:00:01,500 --> 00:00:02,500\nHi\n".utf8))!
        assert(srt.text(at: 2) == "Hi")
        assert(ExternalSubtitleCues(data: Data("not captions".utf8)) == nil)
        print("PASS: WebVTT/SRT timing, overlap, seek positions and plain-text rendering")

        runMusicPresentationTests()
        runImagePresentationTests()
        runMediaContractTests()
        runAppFocusTests()
        runRemoteNavigationTests()
        runTransportChromeTests()
        runTouchScrubTests()
        runPlaybackFailureSessionTests()
        runPlaybackStallTests()
        runPlayerControlsAuditTests()
        runPlayerSettingsTests()
        runPlayerTuningTests()
        runPlayerSettingsMenuTests()
        runAppVolumeTests()
        runTimelineReportTests()
        runChapterNavigationTests()
        runChapterRemoteTests()
        runSkipSegmentTests()
        runSkipSegmentFetchTests()
        runPreferredLanguageTests()
    }
}

private func pumpMain() {
    let until = Date().addingTimeInterval(0.05)
    while Date() < until {
        RunLoop.current.run(mode: .default, before: until)
    }
}

private func runPlayerControlsAuditTests() {
    // HUD visibility and pause state do not delegate Select; only a focused
    // Skip/action button or a list does. Play/Pause always controls playback.
    for owned in [false, true] {
        assert(PlayerRemoteNavigation.physicalPlaybackEffect(for: .playPause,
            scrubbing: false, selectActivatesFocusedControl: owned) == .togglePlayback)
        assert(PlayerRemoteNavigation.physicalPlaybackEffect(for: .playPause,
            scrubbing: true, selectActivatesFocusedControl: owned) == .commitScrub)
        assert(PlayerRemoteNavigation.physicalPlaybackEffect(for: .select,
            scrubbing: false, selectActivatesFocusedControl: owned) == (owned ? .ignored : .togglePlayback))
        assert(PlayerRemoteNavigation.physicalPlaybackEffect(for: .select,
            scrubbing: true, selectActivatesFocusedControl: owned) == (owned ? .ignored : .commitScrub))
    }
    print("PASS: Select toggles on the video/seek bar, focused buttons retain Select, and hold-scrub commits")

    // Both physical MPV Back and phone Back now enter this same policy. The
    // playlist belongs to the player screen and must precede the engine HUD.
    var chrome = PlayerChromeState(sessionMatches: true, scrubbing: true, playlist: true, controlsVisible: true, infoPanel: true)
    for expected: PlayerRemoteEffect in [.dismissInfoPanel, .dismissScrub, .dismissPlaylist, .dismissControls] {
        let effect = PlayerRemoteNavigation.effect(for: "back", chrome: chrome)
        assert(effect == expected)
        PlayerRemoteNavigation.closing(effect, in: &chrome)
    }
    assert(PlayerRemoteNavigation.effect(for: "back", chrome: chrome) == .exitPlayback)
    var pausedHUD = PlayerChromeState(sessionMatches: true, controlsVisible: true)
    let firstBack = PlayerRemoteNavigation.effect(for: "back", chrome: pausedHUD)
    assert(firstBack == .dismissControls)
    PlayerRemoteNavigation.closing(firstBack, in: &pausedHUD)
    assert(PlayerRemoteNavigation.effect(for: "back", chrome: pausedHUD) == .exitPlayback)
    print("PASS: shared physical/phone Back closes menus, scrub, playlist and HUD before exiting")
}

private func runRemoteNavigationTests() {
    let overlays: [(String, WritableKeyPath<PlayerChromeState, Bool>, PlayerRemoteEffect)] = [
        ("still watching", \.stillWatching, .dismissStillWatching),
        ("info panel", \.infoPanel, .dismissInfoPanel),
        ("engine menu", \.engineMenu, .dismissEngineMenu),
        ("settings sheet", \.settingsSheet, .dismissSettingsSheet),
        ("scrub", \.scrubbing, .dismissScrub),
        ("playlist", \.playlist, .dismissPlaylist),
        ("controls", \.controlsVisible, .dismissControls),
    ]

    for (name, path, expected) in overlays {
        var only = PlayerChromeState(sessionMatches: true)
        only[keyPath: path] = true
        let effect = PlayerRemoteNavigation.effect(for: "back", chrome: only)
        assert(effect == expected, "Back should close \(name)")
        var closed = only
        PlayerRemoteNavigation.closing(effect, in: &closed)
        assert(closed[keyPath: path] == false, "Back should clear \(name)")
        assert(closed.sessionMatches, "Closing \(name) should stay in the player")
        for (otherName, otherPath, _) in overlays where otherPath != path {
            assert(closed[keyPath: otherPath] == false, "Closing \(name) should leave \(otherName) untouched")
        }
        assert(PlayerRemoteNavigation.effect(for: "home", chrome: only) == .exitPlayback,
               "Home should leave from \(name)")

        var stacked = PlayerChromeState(
            sessionMatches: true,
            stillWatching: true,
            engineMenu: true,
            settingsSheet: true,
            scrubbing: true,
            playlist: true,
            controlsVisible: true,
            infoPanel: true
        )
        stacked[keyPath: path] = false
        // The highest remaining overlay is the one Back closes.
        if let top = overlays.first(where: { stacked[keyPath: $0.1] }) {
            assert(PlayerRemoteNavigation.effect(for: "back", chrome: stacked) == top.2,
                   "Back with \(name) already closed should close \(top.0)")
        }
    }

    let everything = PlayerChromeState(
        sessionMatches: true,
        stillWatching: true,
        engineMenu: true,
        settingsSheet: true,
        scrubbing: true,
        playlist: true,
        controlsVisible: true,
        infoPanel: true
    )
    var walk = everything
    for (_, path, expected) in overlays {
        let effect = PlayerRemoteNavigation.effect(for: "back", chrome: walk)
        assert(effect == expected, "Stacked Back should close one level at a time")
        let beforeClose = walk
        PlayerRemoteNavigation.closing(effect, in: &walk)
        assert(walk[keyPath: path] == false)
        for (_, otherPath, _) in overlays where otherPath != path {
            assert(walk[keyPath: otherPath] == beforeClose[keyPath: otherPath],
                   "Back should leave the other overlays open")
        }
    }
    assert(PlayerRemoteNavigation.effect(for: "back", chrome: walk) == .exitPlayback,
           "Back with nothing open should exit")
    assert(PlayerRemoteNavigation.effect(for: "home", chrome: everything) == .exitPlayback)
    assert(PlayerRemoteNavigation.effect(for: "home", chrome: PlayerChromeState(sessionMatches: true)) == .exitPlayback)

    var stale = everything
    stale.sessionMatches = false
    let staleBefore = stale
    assert(PlayerRemoteNavigation.effect(for: "back", chrome: stale) == .ignored)
    assert(PlayerRemoteNavigation.effect(for: "home", chrome: stale) == .ignored)
    assert(stale == staleBefore, "A stale key leaves every overlay where it is")
    for key in ["volume_up", "Back", "Home", ""] {
        assert(PlayerRemoteNavigation.effect(for: key, chrome: everything) == .ignored,
               "\(key) stays outside Back/Home")
    }
    print("PASS: Back closes one overlay, Home exits, stale and other keys are ignored")
    runRemoteDirectionTests()

    let gate = PlayerRemoteExitGate()
    gate.note(engine: .avplayer, generation: 1)
    var exits = 0
    gate.scheduleExit(engine: .avplayer, generation: 1) { exits += 1 }
    gate.note(engine: .mpv, generation: 2)
    pumpMain()
    assert(exits == 0 && !gate.didExit, "A key queued for the previous item must not exit")
    gate.scheduleExit(engine: .mpv, generation: 2) { exits += 1 }
    pumpMain()
    assert(exits == 1 && gate.didExit)
    gate.scheduleExit(engine: .mpv, generation: 2) { exits += 1 }
    assert(gate.beginExit() == false)
    pumpMain()
    assert(exits == 1, "A second Home after exit must not run the owner path again")
    print("PASS: stale generation and a repeated exit are ignored")

    var events: [[String: Any]] = []
    let webhook = PlaybackProgressWebhook(send: { _, _, data in
        events.append(try! JSONSerialization.jsonObject(with: data) as! [String: Any])
    })
    webhook.configure(url: "https://example.com/progress", token: "test-token", playbackID: "cast-remote")
    let identity: [String: Any] = ["type": "movie", "contentId": "movie", "videoId": "movie-1"]
    webhook.sample(itemID: "movie-1", content: identity, state: "playing", position: 120_000, duration: 600_000)

    let suite = "PlayBridgeTVRemoteExit.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let provider = TestHistoryKeyProvider(key: SymmetricKey(size: .bits256))
    let store = HistoryStore(defaults: defaults, keyProvider: provider)
    let url = URL(string: "https://example.com/remote-exit.mp4")!
    store.addToHistory(url: url, title: "Remote", headers: nil)
    store.updateProgress(url: url, positionMs: 120_000, durationMs: 600_000)
    let beforeFlush = HistoryStore(defaults: defaults, keyProvider: provider)
    assert(beforeFlush.history.first?.resumePositionMs == nil,
           "Progress stays unsaved until the exit flush")

    var progressFinishes = 0
    var historyFlushes = 0
    var idleBroadcasts = 0
    let owner = PlayerRemoteExitGate()
    owner.note(engine: .avplayer, generation: 4)
    func ownerExit() {
        guard owner.beginExit() else { return }
        PlayerSessionExit.perform(
            finishProgress: {
                progressFinishes += 1
                webhook.finish(clear: true)
            },
            flushHistory: {
                historyFlushes += 1
                store.flushProgress()
            },
            leaveToIdle: {
                // The screen dismiss finishes progress again and publishes idle once.
                webhook.finish(clear: true)
                idleBroadcasts += 1
            }
        )
    }
    ownerExit()
    ownerExit()
    assert(progressFinishes == 1 && historyFlushes == 1 && idleBroadcasts == 1)
    assert(events.compactMap { $0["event"] as? String } == ["started", "stopped"])
    let afterFlush = HistoryStore(defaults: defaults, keyProvider: provider)
    assert(afterFlush.history.first?.resumePositionMs == 120_000)
    let saved = defaults.data(forKey: "pb_playback_history_encrypted_v1")
    ownerExit()
    assert(defaults.data(forKey: "pb_playback_history_encrypted_v1") == saved)
    assert(progressFinishes == 1 && historyFlushes == 1 && idleBroadcasts == 1)
    print("PASS: exit saves progress and history once and broadcasts idle once")
}

private func runRemoteDirectionTests() {
    func effect(_ key: String, _ chrome: PlayerChromeState) -> PlayerRemoteEffect {
        PlayerRemoteNavigation.effect(for: key, chrome: chrome)
    }

    func assertTransport(_ chrome: PlayerChromeState, _ name: String) {
        assert(effect("dpad_left", chrome) == .seekBackward, "\(name) Left seeks")
        assert(effect("dpad_right", chrome) == .seekForward, "\(name) Right seeks")
        assert(effect("dpad_up", chrome) == .adjustAppVolume(steps: 1), "\(name) Up steps app volume")
        assert(effect("dpad_down", chrome) == .adjustAppVolume(steps: -1), "\(name) Down steps app volume")
        assert(effect("dpad_center", chrome) == .togglePlayback, "\(name) Center toggles playback")
        assert(effect("volume_up", chrome) == .adjustAppVolume(steps: 1), "\(name) volume up steps app volume")
        assert(effect("volume_down", chrome) == .adjustAppVolume(steps: -1), "\(name) volume down steps app volume")
        assert(effect("mute", chrome) == .toggleAppMute, "\(name) mute toggles app mute")
    }

    let menu = PlayerChromeState(sessionMatches: true, infoPanel: true)
    assert(effect("dpad_up", menu) == .moveHighlight(delta: -1))
    assert(effect("dpad_down", menu) == .moveHighlight(delta: 1))
    assert(effect("dpad_center", menu) == .activateHighlight)
    assert(effect("dpad_left", menu) == .seekBackward)
    assert(effect("dpad_right", menu) == .seekForward)
    var rows = PlayerHighlightList(count: 4, index: 1)
    if case .moveHighlight(let delta) = effect("dpad_down", menu) { rows = rows.moving(delta) }
    assert(rows.index == 2, "Down moves one row")
    if case .moveHighlight(let delta) = effect("dpad_up", menu) { rows = rows.moving(delta) }
    assert(rows.index == 1, "Up moves one row")
    assert(PlayerHighlightList(count: 4, index: 0).moving(-1).index == 0, "Up clamps on the first row")
    assert(PlayerHighlightList(count: 4, index: 3).moving(1).index == 3, "Down clamps on the last row")
    assert(PlayerHighlightList(count: 0, index: 0).moving(1).index == 0)
    assert(effect("volume_up", menu) == .adjustAppVolume(steps: 1), "Volume up steps app volume while a menu is open")
    assert(effect("volume_down", menu) == .adjustAppVolume(steps: -1))
    assert(effect("mute", menu) == .toggleAppMute)
    for key in ["Back", "Home", ""] {
        assert(effect(key, menu) == .ignored, "\(key) stays ignored while a menu is open")
    }
    assert(effect("dpad_up", PlayerChromeState(sessionMatches: true, engineMenu: true)) == .moveHighlight(delta: -1))
    assert(effect("dpad_center", PlayerChromeState(sessionMatches: true, engineMenu: true)) == .activateHighlight)

    var menuAndPlaylist = PlayerChromeState(sessionMatches: true, playlist: true, infoPanel: true)
    assert(PlayerRemoteNavigation.listOwner(in: menuAndPlaylist) == .infoPanel)
    assert(effect("dpad_down", menuAndPlaylist) == .moveHighlight(delta: 1))
    assert(effect("dpad_center", menuAndPlaylist) == .activateHighlight)
    var playlistRows = PlayerHighlightList(count: 5, index: 2)
    let playlistBefore = playlistRows
    if PlayerRemoteNavigation.listOwner(in: menuAndPlaylist) == .playlist,
       case .moveHighlight(let delta) = effect("dpad_down", menuAndPlaylist) {
        playlistRows = playlistRows.moving(delta)
    }
    assert(playlistRows == playlistBefore, "An open menu keeps the playlist highlight where it is")
    menuAndPlaylist.infoPanel = false
    assert(PlayerRemoteNavigation.listOwner(in: menuAndPlaylist) == .playlist)
    assert(effect("dpad_up", menuAndPlaylist) == .moveHighlight(delta: -1))
    assert(effect("dpad_down", menuAndPlaylist) == .moveHighlight(delta: 1))
    assert(effect("dpad_center", menuAndPlaylist) == .activateHighlight)
    assert(effect("dpad_left", menuAndPlaylist) == .seekBackward)
    assert(effect("dpad_right", menuAndPlaylist) == .seekForward)
    assert(effect("volume_up", menuAndPlaylist) == .adjustAppVolume(steps: 1),
           "Volume up steps app volume while the playlist is open")
    assert(effect("dpad_up", menuAndPlaylist) == .moveHighlight(delta: -1))
    if case .moveHighlight(let delta) = effect("dpad_down", menuAndPlaylist) {
        playlistRows = playlistRows.moving(delta)
    }
    assert(playlistRows.index == 3)
    assert(PlayerHighlightList(count: 5, index: 0).moving(-1).index == 0)
    assert(PlayerHighlightList(count: 5, index: 4).moving(1).index == 4)

    assertTransport(PlayerChromeState(sessionMatches: true, controlsVisible: true), "visible chrome")
    assertTransport(PlayerChromeState(sessionMatches: true), "hidden chrome")
    assertTransport(PlayerChromeState(sessionMatches: true, controlsVisible: true), "paused row")
    let playing = PlayerChromeState(sessionMatches: true, controlsVisible: true)
    assert(effect("back", playing) == .dismissControls)
    assert(effect("home", playing) == .exitPlayback)
    let hidden = PlayerChromeState(sessionMatches: true)
    assert(effect("back", hidden) == .exitPlayback)
    assert(effect("home", hidden) == .exitPlayback)

    let prompt = PlayerChromeState(sessionMatches: true, stillWatching: true, controlsVisible: true)
    for key in ["dpad_up", "dpad_down", "dpad_center", "dpad_left", "dpad_right"] {
        assert(effect(key, prompt) == .resumeStillWatching, "\(key) resumes the still-watching prompt")
    }
    assert(effect("back", prompt) == .dismissStillWatching)
    assert(effect("home", prompt) == .exitPlayback)
    var promptRows = PlayerHighlightList(count: 1, index: 0)
    let promptBefore = promptRows
    if case .moveHighlight(let delta) = effect("dpad_down", prompt) { promptRows = promptRows.moving(delta) }
    assert(promptRows == promptBefore, "Still-watching Up/Down resume and leave the row alone")

    let scrub = PlayerChromeState(sessionMatches: true, scrubbing: true, controlsVisible: true)
    assert(effect("dpad_left", scrub) == .scrubBackward)
    assert(effect("dpad_right", scrub) == .scrubForward)
    assert(effect("dpad_center", scrub) == .commitScrub)
    assert(effect("dpad_up", scrub) == .adjustAppVolume(steps: 1))
    assert(effect("dpad_down", scrub) == .adjustAppVolume(steps: -1))
    assert(effect("volume_down", scrub) == .adjustAppVolume(steps: -1), "Scrub leaves Up and Down alone")
    assert(effect("back", scrub) == .dismissScrub)

    let sheet = PlayerChromeState(sessionMatches: true, settingsSheet: true, controlsVisible: true)
    for key in ["dpad_up", "dpad_down", "dpad_center", "dpad_left", "dpad_right"] {
        assert(effect(key, sheet) == .ignored, "\(key) stays out of a presented sheet")
    }
    assert(effect("volume_up", sheet) == .adjustAppVolume(steps: 1))
    assert(effect("back", sheet) == .dismissSettingsSheet)
    assert(effect("home", sheet) == .exitPlayback)

    var staleList = PlayerHighlightList(count: 4, index: 1)
    let staleMenu = PlayerChromeState(sessionMatches: false, playlist: true, controlsVisible: true, infoPanel: true)
    for key in ["dpad_up", "dpad_down", "dpad_center", "dpad_left", "dpad_right", "back", "home",
                "volume_up", "volume_down", "mute"] {
        let staleEffect = effect(key, staleMenu)
        assert(staleEffect == .ignored, "A stale \(key) is ignored")
        if case .moveHighlight(let delta) = staleEffect { staleList = staleList.moving(delta) }
    }
    assert(staleList.index == 1 && staleList.count == 4, "A stale key leaves the highlight where it is")

    assert(PlayerRemoteNavigation.menuRowIDs(trackIDs: [3, 5], includeOff: true) == [-1, 3, 5])
    assert(PlayerRemoteNavigation.menuRowIDs(trackIDs: [3, 5], includeOff: false) == [3, 5])
    let promptVolume = PlayerChromeState(sessionMatches: true, stillWatching: true)
    assert(effect("volume_up", promptVolume) == .ignored)
    assert(effect("volume_down", promptVolume) == .ignored)
    assert(effect("mute", promptVolume) == .ignored)
    print("PASS: Up/Down step app volume on playback, menus keep the highlight, and a stale session leaves the highlight")
}

private func jsonObject(at url: URL) -> [String: Any] {
    let data = try! Data(contentsOf: url)
    return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
}

private func canonicalJSON(_ object: [String: Any]) -> Data {
    try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

private func runPlayerSettingsTests() {
    let fixtureRoot = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let future = jsonObject(at: fixtureRoot.appendingPathComponent("future-apple-complete-settings.json"))
    let legacy = jsonObject(at: fixtureRoot.appendingPathComponent("legacy-complete-settings.json"))
    let loopOnly = jsonObject(at: fixtureRoot.appendingPathComponent("invalid-loop-only-settings.json"))

    let avplayer = PlayerPlaybackReport.settings(engine: "avplayer", loop: false)
    assert(PlayerPlaybackReport.isValidSnapshot(avplayer))
    assert(PlayerPlaybackReport.isValidSnapshot(future))
    assert(PlayerPlaybackReport.isValidSnapshot(legacy))
    assert(!PlayerPlaybackReport.isValidSnapshot(loopOnly), "A loop-only frame is not a snapshot")
    assert(!PlayerPlaybackReport.isValidSnapshot([
        "type": "status", "state": "playing", "position": 0, "duration": 0, "loop": true,
    ]), "Loop does not belong on status")
    assert(canonicalJSON(avplayer) == canonicalJSON(future))
    assert(PlayerPlaybackReport.requiredFields.allSatisfy { avplayer[$0] != nil })
    for key in ["speedAvailable", "scalingAvailable", "audioBoostAvailable", "qualityAvailable", "subtitleOffsetAvailable"] {
        assert(avplayer[key] as? Bool == false, "\(key) stays false")
    }
    assert(avplayer["engineAvailable"] as? Bool == true)
    assert(avplayer["loopAvailable"] as? Bool == true)
    assert(avplayer["speed"] as? Int == 1)
    assert(avplayer["scaling"] as? String == "Fit")
    assert(avplayer["audioBoost"] as? Bool == false)
    assert(avplayer["subtitleOffsetMs"] as? Int == 0)
    assert(avplayer["state"] == nil)

    let looping = PlayerPlaybackReport.settings(engine: "mpv", loop: true)
    assert(PlayerPlaybackReport.isValidSnapshot(looping))
    assert(looping["engine"] as? String == "mpv")
    assert(looping["loop"] as? Bool == true)
    assert(PlayerPlaybackReport.requiredFields.allSatisfy { looping[$0] != nil })

    let playerContext = PlayerPlaybackReport.context(active: "player", engine: "mpv")
    assert(playerContext["type"] as? String == "context")
    assert(playerContext["active"] as? String == "player")
    assert(playerContext["engine"] as? String == "mpv")
    assert(playerContext["loop"] == nil)
    assert(PlayerPlaybackReport.context(active: "player", engine: nil)["engine"] == nil)
    assert(PlayerPlaybackReport.context(active: "player", engine: "")["engine"] == nil)
    let idle = PlayerPlaybackReport.context(active: "idle", engine: "mpv")
    assert(idle["active"] as? String == "idle")
    assert(idle["engine"] == nil)
    assert(Set(idle.keys) == ["type", "active"])

    let reporter = PlayerSettingsReporter(engine: "avplayer", generation: 4)
    let avplayerIdentity = PlayerReportIdentity(engine: "avplayer", generation: 4)
    let staleEngine = PlayerReportIdentity(engine: "mpv", generation: 4)
    let staleItem = PlayerReportIdentity(engine: "avplayer", generation: 3)
    assert(reporter.resync(identity: avplayerIdentity)!["loop"] as? Bool == false)
    assert(reporter.resync(identity: staleEngine) == nil)
    assert(reporter.resync(identity: staleItem) == nil)
    assert(reporter.setLoop(true, identity: staleEngine) == nil)
    assert(reporter.loop == false, "A stale engine cannot change loop")
    assert(reporter.endOfFile(identity: staleEngine).0 == .ignored)
    assert(reporter.endOfFile(identity: staleItem).1 == nil)

    let enabled = reporter.setLoop(true, identity: avplayerIdentity)!
    assert(enabled["type"] as? String == "player_settings")
    assert(enabled["loop"] as? Bool == true)
    assert(enabled["engine"] as? String == "avplayer")
    assert(PlayerPlaybackReport.isValidSnapshot(enabled))
    assert(reporter.endOfFile(identity: avplayerIdentity).0 == .repeatCurrentItem)

    let switched = reporter.switchEngine(from: avplayerIdentity, to: "mpv")!
    assert(switched["engine"] as? String == "mpv")
    assert(switched["loop"] as? Bool == true, "Engine switch keeps repeat-one")
    assert(PlayerPlaybackReport.isValidSnapshot(switched))
    assert(reporter.switchEngine(from: avplayerIdentity, to: "mpv") == nil)
    assert(reporter.setLoop(false, identity: avplayerIdentity) == nil)
    assert(reporter.loop == true)

    let mpvIdentity = PlayerReportIdentity(engine: "mpv", generation: 4)
    let resync = reporter.resync(identity: mpvIdentity)!
    assert(resync["engine"] as? String == "mpv")
    assert(resync["loop"] as? Bool == true)
    assert(reporter.resync(identity: PlayerReportIdentity(engine: "mpv", generation: 5)) == nil)

    reporter.note(engine: "mpv", generation: 9)
    assert(reporter.loop == true, "The next item keeps repeat-one")
    assert(reporter.resync(identity: mpvIdentity) == nil, "The previous item cannot report")
    let nextItem = PlayerReportIdentity(engine: "mpv", generation: 9)
    assert(reporter.resync(identity: nextItem)!["loop"] as? Bool == true)
    let repeated = reporter.endOfFile(identity: nextItem)
    assert(repeated.0 == .repeatCurrentItem)
    assert(repeated.1?["loop"] as? Bool == true)
    assert(reporter.setLoop(false, identity: nextItem) != nil)

    func outcome(loopOn: Bool, hasNextItem: Bool, identity: PlayerReportIdentity) -> String {
        let decision = loopOn
            ? PlayerEndDecision.repeatCurrentItem
            : PlayerEndDecision.advanceOrLeave
        let actual = reporter.endOfFile(identity: identity).0
        guard actual == decision || actual == .ignored else {
            return "unexpected"
        }
        switch actual {
        case .repeatCurrentItem: return "repeat"
        case .advanceOrLeave: return hasNextItem ? "advance" : "leave"
        case .ignored: return "ignored"
        }
    }
    assert(outcome(loopOn: false, hasNextItem: true, identity: nextItem) == "advance")
    assert(outcome(loopOn: false, hasNextItem: false, identity: nextItem) == "leave")
    assert(reporter.setLoop(true, identity: nextItem) != nil)
    assert(outcome(loopOn: true, hasNextItem: true, identity: nextItem) == "repeat")
    assert(outcome(loopOn: true, hasNextItem: false, identity: nextItem) == "repeat")
    assert(outcome(loopOn: true, hasNextItem: true, identity: mpvIdentity) == "ignored")

    print("PASS: player settings snapshot, loop, engine switch, resync, and stale engine")

    // ReceiverCapabilities descriptor tests
    let descriptor = TvCapabilities.currentDescriptor
    assert(descriptor["version"] as? Int == 1, "Descriptor version must be 1")

    // 1. Host
    let host = descriptor["host"] as? [String: Any]
    assert(host?["osFamily"] as? String == "tvos", "Host osFamily must be tvos")
    assert(host?["deviceClass"] as? String == "tv", "Host deviceClass must be tv")

    // 2. App volume and CompanionHints
    guard let volume = descriptor["volume"] as? [String: Any] else {
        fatalError("descriptor.volume missing")
    }
    assert(volume["scope"] as? String == "app")
    assert(volume["operations"] as? [String] == [
        "relative_step", "absolute", "mute_toggle", "level_report", "mute_report",
    ])
    assert(volume["step"] as? Double == 0.05)
    assert(volume["fallbackScope"] == nil, "App volume has no fallback scope")
    assert(Set(volume.keys) == ["scope", "operations", "step"])
    assert(descriptor["companionHints"] == nil, "Companion hints must be omitted for Apple TV")

    // 3. Surfaces & Engines
    guard let surfaces = descriptor["surfaces"] as? [String: Any] else {
        fatalError("descriptor.surfaces missing")
    }
    assert(Set(surfaces.keys) == ["player", "app"])
    let app = (surfaces["app"] as? [String: Any])?["engines"] as? [String: Any]
    assert(Set(app?.keys.map { $0 } ?? []) == ["native"])
    let native = app?["native"] as? [String: Any]
    assert(native?["keys"] as? [String] == ["dpad_up", "dpad_down", "dpad_left", "dpad_right", "dpad_center", "back", "home"])
    assert(Set(native?.keys.map { $0 } ?? []) == ["keys"])
    guard let playerSurface = surfaces["player"] as? [String: Any],
          let engines = playerSurface["engines"] as? [String: Any] else {
        fatalError("player.engines missing")
    }
    assert(Set(engines.keys) == ["avplayer", "mpv"], "Must advertise both avplayer and mpv engines")

    let expectedTransport = ["play", "pause", "toggle", "stop", "seek_absolute", "seek_relative"]
    let expectedKeys = ["dpad_up", "dpad_down", "dpad_left", "dpad_right", "dpad_center", "back", "home"]
    let expectedSettings = ["avplayer": ["loop", "engine", "speed", "scaling", "subtitle_offset"],
                            "mpv": ["loop", "engine", "speed", "scaling", "subtitle_offset"]]
    let expectedTracks = ["audio_select", "subtitle_select", "subtitle_url_add", "subtitle_resource_add"]
    let expectedQueue = ["replace", "append", "jump_index", "jump_item", "remove", "move", "clear"]
    let expectedReporting = ["status", "context", "tracks", "playlist_status", "player_settings", "timeline", "buffered"]

    for engineName in ["avplayer", "mpv"] {
        guard let engineCaps = engines[engineName] as? [String: Any] else {
            assertionFailure("Missing capabilities for engine \(engineName)")
            continue
        }
        assert(engineCaps["transport"] as? [String] == expectedTransport, "Transport operations match")
        assert(engineCaps["keys"] as? [String] == expectedKeys, "Key operations match")
        assert(engineCaps["settings"] as? [String] == expectedSettings[engineName], "Settings operations match")
        assert(engineCaps["tracks"] as? [String] == expectedTracks, "Track operations match")
        assert(engineCaps["queue"] as? [String] == expectedQueue, "Queue operations match")
        assert(engineCaps["reporting"] as? [String] == expectedReporting, "Reporting operations match")

        // Verified non-presence of unhandled operation categories
        assert(engineCaps["pointer"] == nil, "Apple TV player must not declare pointer")
        assert(engineCaps["text"] == nil, "Apple TV player must not declare text")
        assert(engineCaps["imageTransforms"] as? [String] == ["pan", "scroll", "zoom", "rotate", "anchor", "reset"])
        assert(engineCaps["browser"] == nil, "Apple TV player must not declare browser")
    }

    // 4. Auth response and credential bundle carry identical descriptor
    let certFp = "sha256/test_fingerprint_hash"
    let token = "test_token_sample"
    let authResponse = TvCapabilities.buildAuthResponsePayload(certFingerprint: certFp)
    let credentialBundle = TvCapabilities.buildCredentialBundlePayload(token: token, certFingerprint: certFp)

    let authCaps = authResponse["capabilities"] as? [String: Any]
    let bundleCaps = credentialBundle["capabilities"] as? [String: Any]
    assert(authCaps != nil, "Auth response contains capabilities")
    assert(bundleCaps != nil, "Credential bundle contains capabilities")

    let authCapsData = try! JSONSerialization.data(withJSONObject: authCaps!, options: [.sortedKeys])
    let bundleCapsData = try! JSONSerialization.data(withJSONObject: bundleCaps!, options: [.sortedKeys])
    assert(authCapsData == bundleCapsData, "Auth response and credential bundle must carry identical descriptor")
    let authVolume = authCaps!["volume"] as? [String: Any]
    let bundleVolume = bundleCaps!["volume"] as? [String: Any]
    assert(authVolume != nil && bundleVolume != nil, "Auth and bundle both carry app volume")
    let authVolumeData = try! JSONSerialization.data(withJSONObject: authVolume!, options: [.sortedKeys])
    let bundleVolumeData = try! JSONSerialization.data(withJSONObject: bundleVolume!, options: [.sortedKeys])
    assert(authVolumeData == bundleVolumeData, "Auth and bundle app volume blocks match")
    assert(authVolume!["scope"] as? String == "app")
    assert(authVolume!["fallbackScope"] == nil)

    // 5. Legacy fields unchanged
    assert(authResponse["type"] as? String == "auth_response")
    assert(authResponse["success"] as? Bool == true)
    assert(authResponse["certFingerprint"] as? String == certFp)
    assert(authResponse["players"] as? [String] == ["avplayer", "mpv"])
    assert(authResponse["features"] as? [String] == TvCapabilities.defaultFeatures)
    assert(authResponse["browsers"] == nil, "Browsers must not be added to Apple TV auth")
    assert(authResponse["mediaKinds"] as? [String] == TvCapabilities.mediaKinds)
    assert(authResponse["screenMirrorWebRtc"] == nil, "screenMirrorWebRtc must not be added to Apple TV auth")

    assert(credentialBundle["token"] as? String == token)
    assert(credentialBundle["certFingerprint"] as? String == certFp)
    assert(credentialBundle["players"] as? [String] == ["avplayer", "mpv"])
    assert(credentialBundle["features"] as? [String] == TvCapabilities.defaultFeatures)
    assert(credentialBundle["browsers"] == nil)
    assert(credentialBundle["mediaKinds"] as? [String] == TvCapabilities.mediaKinds)
    assert(credentialBundle["screenMirrorWebRtc"] == nil)

    // 6. Byte identity of existing fields when capabilities is stripped
    let legacyAuth = TvCapabilities.buildAuthResponsePayload(certFingerprint: certFp, capabilities: nil)
    var strippedAuth = authResponse
    strippedAuth.removeValue(forKey: "capabilities")
    let legacyAuthData = try! JSONSerialization.data(withJSONObject: legacyAuth, options: [.sortedKeys])
    let strippedAuthData = try! JSONSerialization.data(withJSONObject: strippedAuth, options: [.sortedKeys])
    assert(legacyAuthData == strippedAuthData, "Auth response existing fields are identical when capabilities stripped")

    let legacyBundle = TvCapabilities.buildCredentialBundlePayload(token: token, certFingerprint: certFp, capabilities: nil)
    var strippedBundle = credentialBundle
    strippedBundle.removeValue(forKey: "capabilities")
    let legacyBundleData = try! JSONSerialization.data(withJSONObject: legacyBundle, options: [.sortedKeys])
    let strippedBundleData = try! JSONSerialization.data(withJSONObject: strippedBundle, options: [.sortedKeys])
    assert(legacyBundleData == strippedBundleData, "Credential bundle existing fields are identical when capabilities stripped")

    // Also test without certFingerprint (optional field)
    let authNoFp = TvCapabilities.buildAuthResponsePayload(certFingerprint: nil)
    assert(authNoFp["certFingerprint"] == nil)
    let bundleNoFp = TvCapabilities.buildCredentialBundlePayload(token: token, certFingerprint: nil)
    assert(bundleNoFp["certFingerprint"] == nil)

    print("PASS: receiver capabilities descriptor shape, both engines, identical auth/bundle descriptor, and legacy field preservation")
}

private func runAppVolumeTests() {
    let volumeDefaults = UserDefaults(suiteName: "ReceiverReviewTests.appVolume")!
    volumeDefaults.removePersistentDomain(forName: "ReceiverReviewTests.appVolume")
    assert(PlayerAppVolume.storedLevel(in: volumeDefaults) == 1, "No stored level starts at full")
    PlayerAppVolume.storeLevel(0.35, in: volumeDefaults)
    assert(PlayerAppVolume.storedLevel(in: volumeDefaults) == 0.35, "The last level carries to the next cast")
    PlayerAppVolume.storeLevel(0, in: volumeDefaults)
    assert(PlayerAppVolume.storedLevel(in: volumeDefaults) == 0, "A stored zero level is kept")
    volumeDefaults.set(42, forKey: PlayerAppVolume.storedLevelKey)
    assert(PlayerAppVolume.storedLevel(in: volumeDefaults) == 1, "An out-of-range stored value falls back to full")
    volumeDefaults.set("loud", forKey: PlayerAppVolume.storedLevelKey)
    assert(PlayerAppVolume.storedLevel(in: volumeDefaults) == 1, "A non-number stored value falls back to full")
    volumeDefaults.removePersistentDomain(forName: "ReceiverReviewTests.appVolume")

    assert(PlayerAppVolume.step == 0.05)
    assert(PlayerAppVolume.scope == "app")
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: 0.35) == 0.35)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: 0) == 0)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: 1) == 1)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: 1.0) == 1)
    assert(PlayerAppVolume.absoluteLevel(in: ["scope": "app", "level": NSNumber(value: 0.35)]) == 0.35)
    assert(PlayerAppVolume.absoluteLevel(scope: "system", level: 0.35) == nil)
    assert(PlayerAppVolume.absoluteLevel(scope: "hdmi-cec", level: 0.2) == nil)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: 35) == nil)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: -0.01) == nil)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: 1.01) == nil)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: Double.nan) == nil)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: Double.infinity) == nil)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: true) == nil)
    assert(PlayerAppVolume.absoluteLevel(scope: "app", level: NSNumber(value: true)) == nil)
    let trueLevel = try! JSONSerialization.jsonObject(with: Data(#"{"scope":"app","level":true}"#.utf8)) as! [String: Any]
    assert(PlayerAppVolume.absoluteLevel(in: trueLevel) == nil, "A JSON boolean is not a level")
    let intLevel = try! JSONSerialization.jsonObject(with: Data(#"{"scope":"app","level":1}"#.utf8)) as! [String: Any]
    assert(PlayerAppVolume.absoluteLevel(in: intLevel) == 1)
    assert(PlayerAppVolume.absoluteLevel(scope: nil, level: 0.5) == nil)
    assert(PlayerAppVolume.absoluteLevel(in: ["level": 0.5]) == nil)

    assert(PlayerAppVolume.mpvVolumeString(level: 1) == "100.000")
    assert(PlayerAppVolume.mpvVolumeString(level: 0) == "0.000")
    assert(PlayerAppVolume.mpvVolumeString(level: 0.35) == "35.000")
    assert(PlayerAppVolume.avPlayerVolume(0) == 0)
    assert(PlayerAppVolume.avPlayerVolume(1) == 1)
    assert(abs(PlayerAppVolume.avPlayerVolume(0.35) - 0.042875) < 0.000001)
    assert(PlayerAppVolume.avPlayerVolume(0.5) == 0.125)
    assert(PlayerAppVolume.avPlayerVolume(-1) == 0)
    assert(PlayerAppVolume.avPlayerVolume(2) == 1)
    assert(PlayerAppVolume.indicatorText(level: 0.35, muted: false) == "App volume 35%")
    assert(PlayerAppVolume.indicatorText(level: 1, muted: false) == "App volume 100%")
    assert(PlayerAppVolume.indicatorText(level: 0, muted: false) == "App volume 0%")
    assert(PlayerAppVolume.indicatorText(level: 0.35, muted: true) == "App volume muted")

    let volume = PlayerAppVolumeController(engine: "avplayer", generation: 4)
    let avplayer = PlayerReportIdentity(engine: "avplayer", generation: 4)
    let staleEngine = PlayerReportIdentity(engine: "mpv", generation: 4)
    let staleItem = PlayerReportIdentity(engine: "avplayer", generation: 3)
    assert(volume.level == 1)
    assert(volume.muted == false)
    assert(volume.step(-1, identity: staleEngine) == nil)
    assert(volume.step(-1, identity: staleItem) == nil)
    assert(volume.setAbsolute(0.2, identity: staleEngine) == nil)
    assert(volume.toggleMute(identity: staleItem) == nil)
    assert(volume.resync(identity: staleEngine) == nil)
    assert(volume.level == 1 && volume.muted == false, "A stale engine cannot change app volume")

    var written: [String] = []
    for _ in 0..<3 {
        let frame = volume.step(-1, identity: avplayer)!
        assert(frame["type"] as? String == "volume_state")
        assert(frame["scope"] as? String == "app")
        assert(frame["muted"] as? Bool == false)
        assert(PlayerAppVolume.isValidVolumeState(frame))
        written.append(PlayerAppVolume.mpvVolumeString(level: volume.level))
    }
    assert(written == ["95.000", "90.000", "85.000"], "Rapid steps publish absolute mpv volumes in order")
    assert(volume.level == 0.85)
    let up = volume.step(1, identity: avplayer)!
    assert(up["level"] as? Double == 0.9)
    assert(up["muted"] as? Bool == false)

    let muted = volume.toggleMute(identity: avplayer)!
    assert(muted["muted"] as? Bool == true)
    assert(muted["level"] as? Double == 0.9, "Mute keeps the stored level")
    assert(PlayerAppVolume.indicatorText(level: volume.level, muted: volume.muted) == "App volume muted")
    let whileMuted = volume.step(-1, identity: avplayer)!
    assert(whileMuted["level"] as? Double == 0.85)
    assert(whileMuted["muted"] as? Bool == true, "A level change keeps mute")
    let absolute = volume.setAbsolute(0.35, identity: avplayer)!
    assert(absolute["level"] as? Double == 0.35)
    assert(absolute["muted"] as? Bool == true, "An absolute level keeps mute")
    assert(volume.setAbsolute(0.35, identity: avplayer) == nil, "The same level is not a change")
    assert(volume.setAbsolute(1.5, identity: avplayer) == nil)
    assert(volume.setAbsolute(Double.nan, identity: avplayer) == nil)
    assert(volume.level == 0.35 && volume.muted)
    let unmuted = volume.toggleMute(identity: avplayer)!
    assert(unmuted["muted"] as? Bool == false)
    assert(unmuted["level"] as? Double == 0.35, "Unmute restores the stored level")
    assert(PlayerAppVolume.indicatorText(level: volume.level, muted: volume.muted) == "App volume 35%")

    volume.note(engine: "mpv", generation: 4)
    assert(volume.level == 0.35 && volume.muted == false, "An engine switch keeps app volume")
    assert(volume.step(1, identity: avplayer) == nil)
    assert(volume.level == 0.35)
    let mpv = PlayerReportIdentity(engine: "mpv", generation: 4)
    let switched = volume.resync(identity: mpv)!
    assert(switched["scope"] as? String == "app")
    assert(switched["level"] as? Double == 0.35)
    assert(switched["muted"] as? Bool == false)
    assert(PlayerAppVolume.isValidVolumeState(switched))
    assert(!PlayerAppVolume.isValidVolumeState([
        "type": "volume_state", "scope": "app", "level": 0.35, "muted": false, "playbackId": "x",
    ]), "volume_state does not carry extra fields")
    assert(!PlayerAppVolume.isValidVolumeState(["type": "volume_state", "scope": "system", "level": 0.35]))
    assert(!PlayerAppVolume.isValidVolumeState(["type": "volume_state", "scope": "app"]))

    volume.note(engine: "mpv", generation: 9)
    assert(volume.level == 0.35 && volume.muted == false, "The next item keeps app volume")
    assert(volume.resync(identity: mpv) == nil, "The previous item cannot report volume")
    assert(volume.setAbsolute(0.5, identity: mpv) == nil)
    let next = PlayerReportIdentity(engine: "mpv", generation: 9)
    let nextFrame = volume.resync(identity: next)!
    assert(nextFrame["level"] as? Double == 0.35)
    assert(nextFrame["engine"] == nil)

    let topped = PlayerAppVolumeController(engine: "avplayer", generation: 1, level: 0.98)
    let topID = PlayerReportIdentity(engine: "avplayer", generation: 1)
    let raised = topped.step(1, identity: topID)!
    assert(raised["level"] as? Double == 1)
    assert(topped.step(1, identity: topID) == nil)
    assert(topped.muted == false)
    let floored = PlayerAppVolumeController(engine: "avplayer", generation: 1, level: 0.02)
    let floorID = PlayerReportIdentity(engine: "avplayer", generation: 1)
    let lowered = floored.step(-1, identity: floorID)!
    assert(lowered["level"] as? Double == 0)
    assert(lowered["muted"] as? Bool == false, "Level 0 is not mute")
    assert(floored.step(-1, identity: floorID) == nil)
    assert(floored.toggleMute(identity: floorID)!["level"] as? Double == 0)
    assert(floored.muted)
    assert(floored.toggleMute(identity: floorID)!["level"] as? Double == 0)

    let fresh = PlayerAppVolumeController(engine: "mpv", generation: 0)
    assert(fresh.level == 1 && fresh.muted == false, "A new session starts unattenuated and unmuted")

    print("PASS: app volume step, absolute, mute, clamp, engine switch, and stale volume_state")
}

private func runPlayerTuningTests() {
    assert(PlayerTuning.parse("speed:1.25") == .speed(1.25))
    assert(PlayerTuning.parse("speed:1.0") == .speed(1))
    assert(PlayerTuning.parse("speed:1") == .speed(1))
    assert(PlayerTuning.parse("sub_offset:-100") == .subtitleOffsetDelta(-100))
    assert(PlayerTuning.parse("sub_offset:+100") == .subtitleOffsetDelta(100))
    assert(PlayerTuning.parse("scaling:Zoom") == .scaling(.zoom))
    for invalid in ["speed:nan", "speed:inf", "speed:-inf", "speed:1e999", "speed:abc", "speed:",
                    "sub_offset:1.5", "sub_offset:9223372036854775808", "sub_offset:",
                    "scaling:zoom", "scaling:16:9", "scaling:", "audio_boost", "video_quality:auto"] {
        assert(PlayerTuning.parse(invalid) == nil, "Unsupported or malformed tuning must be ignored")
    }
    var tuning = PlayerTuning()
    assert(!tuning.apply(.speed(.nan)) && !tuning.apply(.speed(.infinity)))
    assert(!tuning.apply(.speed(1)))
    assert(tuning.apply(PlayerTuning.parse("speed:9")!) && tuning.speed == 2)
    assert(tuning.apply(PlayerTuning.parse("speed:0.1")!) && tuning.speed == 0.25)
    assert(!tuning.apply(.speed(-1)) && tuning.speed == 0.25)
    assert(tuning.apply(.subtitleOffsetDelta(100)))
    assert(tuning.apply(.subtitleOffsetDelta(500)) && tuning.subtitleOffsetMs == 600)
    assert(tuning.apply(.subtitleOffsetDelta(-100)) && tuning.subtitleOffsetMs == 500)
    assert(tuning.apply(.subtitleOffsetDelta(-tuning.subtitleOffsetMs)) && tuning.subtitleOffsetMs == 0)
    assert(!tuning.apply(.subtitleOffsetDelta(0)))
    assert(tuning.apply(.subtitleOffsetDelta(100)))
    assert(tuning.apply(PlayerTuning.parse("sub_offset:9223372036854775807")!) && tuning.subtitleOffsetMs == 120_000)
    assert(!tuning.apply(.subtitleOffsetDelta(Int.max)))
    assert(tuning.apply(.subtitleOffsetDelta(-240_000)) && tuning.subtitleOffsetMs == -120_000)
    assert(!tuning.apply(.subtitleOffsetDelta(Int.min)))
    assert(tuning.apply(.subtitleOffsetDelta(-tuning.subtitleOffsetMs)) && tuning.subtitleOffsetMs == 0)
    assert(tuning.apply(.scaling(.fill)) && !tuning.apply(.scaling(.fill)))
    print("PASS: tuning command parsing, speed bounds, accumulated signed subtitle deltas, overflow saturation and Reset")

    assert(PlayerTuning.mpvNumber(1.25) == "1.25")
    assert(PlayerTuning.mpvSubDelay(ms: 250) == "0.25")
    assert(PlayerTuning.mpvSubDelay(ms: -500) == "-0.5")
    for (mode, aspect, panscan) in [(PlayerScaling.fit, "yes", "0"), (.zoom, "yes", "1.0"), (.fill, "no", "0")] {
        let properties = Dictionary(uniqueKeysWithValues: PlayerTuning.mpvScalingProperties(mode))
        assert(properties == ["video-unscaled": "no", "keepaspect": aspect, "panscan": panscan])
    }
    assert(PlayerTuning.overlayCueTime(position: 10, offsetMs: 500) == 9.5)
    assert(PlayerTuning.overlayCueTime(position: 10, offsetMs: -500) == 10.5)
    assert(PlayerTuning.overlayCueTime(position: .nan, offsetMs: 500).isNaN)
    let cues = ExternalSubtitleCues(data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n".utf8))!
    assert(cues.text(at: PlayerTuning.overlayCueTime(position: 1.1, offsetMs: 500)) == nil)
    assert(cues.text(at: PlayerTuning.overlayCueTime(position: 2.1, offsetMs: 500)) == "Hello")
    assert(cues.text(at: PlayerTuning.overlayCueTime(position: 0.6, offsetMs: -500)) == "Hello")
    print("PASS: mpv number/scaling mappings and positive-later external subtitle cue timing")

    let fixtures = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let reporter = PlayerSettingsReporter(engine: "mpv", generation: 4)
    let mpv = PlayerReportIdentity(engine: "mpv", generation: 4)
    func checked(_ frame: [String: Any]?) -> [String: Any] {
        guard let frame else { fatalError("Expected a changed settings snapshot") }
        assert(PlayerPlaybackReport.isValidSnapshot(frame))
        return frame
    }
    _ = checked(reporter.apply(.speed(1.5), identity: mpv))
    _ = checked(reporter.apply(.scaling(.zoom), identity: mpv))
    let mpvFrame = checked(reporter.apply(.subtitleOffsetDelta(250), identity: mpv))
    assert(canonicalJSON(mpvFrame) == canonicalJSON(jsonObject(at: fixtures.appendingPathComponent("apple-tv-player-settings-mpv.json"))))
    assert(reporter.apply(.speed(1.5), identity: mpv) == nil)
    let retained = reporter.tuning
    let stale = PlayerReportIdentity(engine: "mpv", generation: 3)
    assert(reporter.apply(.subtitleOffsetDelta(100), identity: stale) == nil && reporter.tuning == retained)
    assert(reporter.setSidecarOverlay(true, identity: stale) == nil && !reporter.sidecarOverlayActive)
    _ = checked(reporter.switchEngine(from: mpv, to: "avplayer"))
    let avplayer = PlayerReportIdentity(engine: "avplayer", generation: 4)
    assert(reporter.tuning == retained && !reporter.sidecarOverlayActive)
    assert(reporter.apply(.subtitleOffsetDelta(100), identity: avplayer) == nil && reporter.tuning == retained)
    assert(reporter.apply(.speed(2), identity: mpv) == nil)
    _ = checked(reporter.apply(.speed(1.25), identity: avplayer))
    let avFrame = checked(reporter.apply(.scaling(.fill), identity: avplayer))
    assert(canonicalJSON(avFrame) == canonicalJSON(jsonObject(at: fixtures.appendingPathComponent("apple-tv-player-settings-avplayer.json"))))
    let active = checked(reporter.setSidecarOverlay(true, identity: avplayer))
    assert(active["subtitleOffsetAvailable"] as? Bool == true && active["subtitleOffsetMs"] as? Int == 250)
    assert(reporter.setSidecarOverlay(true, identity: avplayer) == nil)
    reporter.note(engine: "avplayer", generation: 4) // body renders must not withdraw overlay availability
    assert(reporter.sidecarOverlayActive)
    _ = checked(reporter.apply(.subtitleOffsetDelta(-100), identity: avplayer))
    let inactive = checked(reporter.setSidecarOverlay(false, identity: avplayer))
    assert(inactive["subtitleOffsetAvailable"] as? Bool == false && inactive["subtitleOffsetMs"] as? Int == 0)
    assert(reporter.tuning.subtitleOffsetMs == 150)
    _ = checked(reporter.setSidecarOverlay(true, identity: avplayer))
    let nextTuning = reporter.tuning
    reporter.note(engine: "avplayer", generation: 5)
    assert(!reporter.sidecarOverlayActive && reporter.tuning == nextTuning)
    assert(reporter.setSidecarOverlay(true, identity: avplayer) == nil)
    let nextItem = PlayerReportIdentity(engine: "avplayer", generation: 5)
    let nextFrame = checked(reporter.resync(identity: nextItem))
    assert(nextFrame["speed"] as? Double == 1.25 && nextFrame["scaling"] as? String == "Fill")
    _ = checked(reporter.setSidecarOverlay(true, identity: nextItem))
    _ = checked(reporter.switchEngine(from: nextItem, to: "mpv"))
    assert(!reporter.sidecarOverlayActive && reporter.tuning == nextTuning)
    let newSession = PlayerSettingsReporter(engine: "mpv", generation: 0)
    assert(newSession.tuning == PlayerTuning())
    assert(PlayerSettingsAvailability.forEngine("unknown", sidecarOverlayActive: true) == .none)
    let unknown = PlayerSettingsReporter(engine: "unknown", generation: 0)
    assert(unknown.apply(.speed(1.5), identity: PlayerReportIdentity(engine: "unknown", generation: 0)) == nil)
    print("PASS: tuning snapshots match protocol fixtures, engine/overlay availability, session carry/reset, resync and stale-result fencing")
}

private func runTimelineReportTests() {
    // mpv chapter-list: seconds to ms, placeholder titles dropped, malformed entries skipped.
    let parsed = TimelineReport.parseMpvChapterList(
        #"[{"title":"Opening","time":0},{"title":"(unnamed)","time":312.5},{"time":"12"},{"title":"x"},{"time":true},{"time":600}]"#)
    assert(parsed == [TimelineChapter(startMs: 0, title: "Opening"), TimelineChapter(startMs: 312_500),
                      TimelineChapter(startMs: 600_000)])
    assert(TimelineReport.parseMpvChapterList("not json").isEmpty)

    // The frame sorts, trims and bounds chapters, and never invents segments.
    let long = String(repeating: "x", count: TimelineReport.maxTitleLength + 20)
    let frame = TimelineReport.frame(chapters: [TimelineChapter(startMs: 600_000, title: "  The Heist  "),
        TimelineChapter(startMs: 0, title: long), TimelineChapter(startMs: -5), TimelineChapter(startMs: 1_200_000, title: " ")])
    assert(frame["type"] as? String == "timeline")
    let chapters = frame["chapters"] as! [[String: Any]]
    assert(chapters.map { $0["startMs"] as! Int } == [0, 600_000, 1_200_000])
    assert((chapters[0]["title"] as! String).count == TimelineReport.maxTitleLength)
    assert(chapters[1]["title"] as? String == "The Heist" && chapters[2]["title"] == nil)
    assert((frame["segments"] as! [Any]).isEmpty)
    let many = TimelineReport.frame(chapters: (0..<300).map { TimelineChapter(startMs: $0 * 1000) })
    assert((many["chapters"] as! [Any]).count == TimelineReport.maxChapters)
    assert(JSONSerialization.isValidJSONObject(frame))

    // Buffered stays between position and duration and is absent when unknown or live.
    assert(TimelineReport.buffered(bufferedSeconds: 40, positionSeconds: 10, durationSeconds: 100) == 40_000)
    assert(TimelineReport.buffered(bufferedSeconds: 2, positionSeconds: 10, durationSeconds: 100) == 10_000)
    assert(TimelineReport.buffered(bufferedSeconds: 150, positionSeconds: 10, durationSeconds: 100) == 100_000)
    assert(TimelineReport.buffered(bufferedSeconds: 40, positionSeconds: 10, durationSeconds: 0) == nil)
    assert(TimelineReport.buffered(bufferedSeconds: 0, positionSeconds: 10, durationSeconds: 100) == nil)

    print("PASS: timeline chapters from mpv, bounded frame without segments, and buffered clamping")
}


private func runSkipSegmentTests() {
    func data(_ json: String) -> Data { Data(json.utf8) }
    let episode = SkipSegmentMetadata(imdbID: " tt0903747 ", tmdbID: "1396", season: 1, episode: 2)
    let movie = SkipSegmentMetadata(imdbID: "tt0137523", tmdbID: "550")
    func query(_ url: URL?) -> [String: String] {
        Dictionary(uniqueKeysWithValues: URLComponents(url: url!, resolvingAgainstBaseURL: false)!
            .queryItems!.map { ($0.name, $0.value!) })
    }
    assert(SkipSegmentFetcher.introDBURL(movie) == nil)
    assert(query(SkipSegmentFetcher.introDBURL(episode)) == ["imdb_id": "tt0903747", "season": "1", "episode": "2"])
    assert(query(SkipSegmentFetcher.theIntroDBURL(movie)) == ["tmdb_id": "550"])
    var coordinates = episode
    coordinates.tmdbID = nil
    assert(query(SkipSegmentFetcher.theIntroDBURL(coordinates)) == ["imdb_id": "tt0903747", "season": "1", "episode": "2"])
    coordinates.episode = nil
    assert(SkipSegmentFetcher.theIntroDBURL(coordinates) == nil)
    coordinates.season = nil
    coordinates.episode = 1
    assert(SkipSegmentFetcher.theIntroDBURL(coordinates) == nil)
    assert(SkipSegmentFetcher.theIntroDBURL(SkipSegmentMetadata()) == nil)
    assert(SkipSegmentFetcher.theIntroDBURL(movie, baseURL: "not a URL") == nil)
    assert(SkipSegmentFetcher.theIntroDBURL(movie, baseURL: "file:///tmp") == nil)
    assert(SkipSegmentFetcher.theIntroDBURL(movie, baseURL: " ")!.absoluteString == "https://api.theintrodb.org/v4/media?tmdb_id=550")
    for suffix in ["", "/", "/v1", "/v2/", "/v3", "/v3///", "/v4/"] {
        let url = SkipSegmentFetcher.theIntroDBURL(movie, baseURL: " https://example.test/proxy\(suffix) ")!
        assert(url.path == "/proxy/v4/media")
    }
    let custom = SkipSegmentFetcher.theIntroDBURL(movie,
        baseURL: "https://example.test/proxy%2Froute/v3/?key=a%26b&tvdb_id=123&season=8&episode=9#fragment")!
    assert(URLComponents(url: custom, resolvingAgainstBaseURL: false)!.percentEncodedPath == "/proxy%2Froute/v4/media")
    assert(query(custom) == ["key": "a&b", "tmdb_id": "550"] && custom.fragment == nil)
    let injected = SkipSegmentMetadata(imdbID: "tt1&mapping=dvd", season: 0, episode: 0)
    assert(query(SkipSegmentFetcher.theIntroDBURL(injected)) == ["imdb_id": "tt1&mapping=dvd", "season": "0", "episode": "0"])
    assert(query(SkipSegmentFetcher.introDBURL(injected))["imdb_id"] == "tt1&mapping=dvd")
    print("PASS: skip provider movie/episode URLs, ID preference, query encoding and partial-coordinate guards")

    let intro = SkipSegmentFetcher.parseIntroDB(data(#"{"intro":{"start_ms":1000,"end_ms":23000},"recap":{"start_sec":0.5,"end_sec":2.75},"outro":{"start_ms":-2,"end_ms":300}}"#))
    assert(intro == [SkipSegment(type: "intro", startMs: 1000, endMs: 23000),
                     SkipSegment(type: "recap", startMs: 500, endMs: 2750)])
    assert(SkipSegmentFetcher.parseIntroDB(data(#"{"intro":{"start_ms":0,"end_ms":null},"recap":{"start_ms":2,"end_ms":2},"outro":{"start_sec":true,"end_sec":3}}"#)).isEmpty)
    let secondary = SkipSegmentFetcher.parseTheIntroDB(data(#"{"tvdb_id":81189,"type":"tv","intro":[{"start_ms":null,"end_ms":23000},{"start_ms":30000,"end_ms":90000}],"recap":[{"start_ms":null,"end_ms":12000}],"credits":[{"start_ms":5801777,"end_ms":6371111},{"start_ms":6408000,"end_ms":null}],"preview":[{"start_ms":1680000,"end_ms":1740000}]}"#))
    assert(secondary == [SkipSegment(type: "intro", startMs: 0, endMs: 23000),
                         SkipSegment(type: "intro", startMs: 30000, endMs: 90000),
                         SkipSegment(type: "recap", startMs: 0, endMs: 12000),
                         SkipSegment(type: "outro", startMs: 5801777, endMs: 6371111),
                         SkipSegment(type: "outro", startMs: 6408000, endMs: nil),
                         SkipSegment(type: "preview", startMs: 1680000, endMs: 1740000)])
    assert(SkipSegmentFetcher.parseTheIntroDB(data(#"{"intro":[{"start_ms":null,"end_ms":0},{"start_ms":0},{"end_ms":2},{"start_ms":-1,"end_ms":2},{"start_ms":2,"end_ms":1},{"start_ms":true,"end_ms":5},{"start_ms":0,"end_ms":"bad"},{"start_ms":1e30,"end_ms":null}],"outro":{},"credits":[{"start_ms":null,"end_ms":5},{"start_ms":90000,"end_ms":null}]}"#)) == [SkipSegment(type: "outro", startMs: 90000, endMs: nil)])
    // Android gives an existing outro array precedence over the credits alias, even if empty.
    assert(SkipSegmentFetcher.parseTheIntroDB(data(#"{"outro":[],"credits":[{"start_ms":9,"end_ms":null}]}"#)).isEmpty)
    for malformed in ["not json", "[]", "null", #"{"episodes":[]}"#] {
        assert(SkipSegmentFetcher.parseIntroDB(data(malformed)).isEmpty)
        assert(SkipSegmentFetcher.parseTheIntroDB(data(malformed)).isEmpty)
    }
    let merged = SkipSegmentFetcher.merge(intro, secondary)
    assert(merged.filter { $0.type == "intro" } == [intro[0]])
    assert(merged.filter { $0.type == "recap" } == [intro[1]])
    assert(merged.map(\.startMs) == merged.map(\.startMs).sorted())
    assert(merged.contains { $0.type == "outro" && $0.endMs == nil })
    print("PASS: IntroDB milliseconds/seconds, TheIntroDB arrays/nulls/credits, malformed ranges and provider precedence")

    let invalid = [SkipSegment(type: "unknown", startMs: 0, endMs: 100),
                   SkipSegment(type: "intro", startMs: -1, endMs: 100),
                   SkipSegment(type: "intro", startMs: 20, endMs: 20),
                   SkipSegment(type: "intro", startMs: 20, endMs: 10)]
    let many = (0..<30).reversed().map { SkipSegment(type: "intro", startMs: $0 * 1000, endMs: $0 * 1000 + 500) }
    let bounded = TimelineReport.frame(chapters: [], segments: invalid + many)["segments"] as! [[String: Any]]
    assert(bounded.count == TimelineReport.maxSegments)
    assert(bounded.map { $0["startMs"] as! Int } == (0..<16).map { $0 * 1000 })
    let open = SkipSegment(type: "outro", startMs: 90_000, endMs: nil)
    let frame = TimelineReport.frame(chapters: [], segments: [open])
    assert((frame["segments"] as! [[String: Any]])[0]["endMs"] is NSNull)
    assert(JSONSerialization.isValidJSONObject(frame))
    assert(open.buttonTitle == "Skip Credits" && intro[0].buttonTitle == "Skip Intro")
    assert(!open.contains(seconds: 89) && open.contains(seconds: 90) && open.contains(seconds: 100))
    assert(!open.contains(seconds: .nan) && !open.contains(seconds: .infinity))
    assert(open.targetSeconds(duration: 100) == 100)
    assert(open.targetSeconds(duration: 0) == nil && open.targetSeconds(duration: .nan) == nil)
    assert(intro[0].contains(seconds: 1) && !intro[0].contains(seconds: 23))
    assert(intro[0].targetSeconds(duration: 20) == 20 && intro[0].targetSeconds(duration: 0) == 23)
    // Open-ended or within a second of the end advances to the next item (Android TV parity).
    assert(open.endsPlayback(duration: 100) && open.endsPlayback(duration: 0))
    let nearEnd = SkipSegment(type: "outro", startMs: 90_000, endMs: 99_500)
    assert(nearEnd.endsPlayback(duration: 100) && !nearEnd.endsPlayback(duration: 120))
    assert(!intro[0].endsPlayback(duration: 1_000) && !nearEnd.endsPlayback(duration: 0))
    print("PASS: timeline segment types, sorting, max 16, null ends, containment, duration-clamped skip targets and end-of-item skips")

    var state = SkipSegmentResultState()
    let firstA = state.reset()
    assert(state.accept(intro, token: firstA) && state.segments == intro.sorted { $0.startMs < $1.startMs })
    let itemB = state.reset()
    assert(state.segments.isEmpty)
    assert(!state.accept(secondary, token: firstA) && state.segments.isEmpty)
    let nextA = state.reset()
    assert(!state.accept(secondary, token: firstA) && !state.accept(secondary, token: itemB))
    assert(state.accept([open], token: nextA) && state.segments == [open])
    _ = state.reset() // teardown/cancel also revokes queued completions
    assert(!state.accept(intro, token: nextA) && state.segments.isEmpty)
    print("PASS: skip fetch stale-result fencing across item changes, A/B/A reuse and teardown")
}

/// No real provider requests: exercise HTTP/transport errors and provider selection
/// through URLSession, rather than testing only the parsers in isolation.
private final class SkipSegmentTestProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        assert(!Thread.isMainThread)
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems ?? []
        let id = query.first { ["imdb_id", "tmdb_id"].contains($0.name) }!.value!
        let ua = request.value(forHTTPHeaderField: "User-Agent") ?? ""
        assert(ua.hasPrefix("PlayBridgeTV/") && ua.hasSuffix(" (+https://github.com/playbridgeapp/playbridge)"))
        if id == "transport-fail" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let primary = url.host == "api.introdb.app"
        let body = id == "malformed" ? "not JSON" : primary
            ? #"{"intro":{"start_ms":1000,"end_ms":23000}}"#
            : #"{"intro":[{"start_ms":0,"end_ms":5000}],"credits":[{"start_ms":90000,"end_ms":null}]}"#
        let response = HTTPURLResponse(url: url, statusCode: id == "http-fail" ? 503 : 200,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func runSkipSegmentFetchTests() {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        func fetch(_ metadata: SkipSegmentMetadata, _ provider: SkipSegmentProvider) async -> [SkipSegment] {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [SkipSegmentTestProtocol.self]
            return await SkipSegmentFetcher.fetch(metadata, provider: provider, configuration: config)
        }
        let metadata = SkipSegmentMetadata(imdbID: "valid", tmdbID: "valid", season: 1, episode: 2)
        let primary = SkipSegment(type: "intro", startMs: 1000, endMs: 23000)
        let secondary = SkipSegment(type: "intro", startMs: 0, endMs: 5000)
        let credits = SkipSegment(type: "outro", startMs: 90000, endMs: nil)
        let both = await fetch(metadata, .both)
        assert(both == [primary, credits])
        let introDBOnly = await fetch(metadata, .introdb)
        assert(introDBOnly == [primary])
        let theIntroDBOnly = await fetch(metadata, .theintrodb)
        assert(theIntroDBOnly == [secondary, credits])
        let disabled = await fetch(metadata, .disabled)
        assert(disabled.isEmpty)
        for failure in ["http-fail", "transport-fail", "malformed"] {
            let failing = SkipSegmentMetadata(imdbID: failure, tmdbID: failure, season: 1, episode: 2)
            let empty = await fetch(failing, .both)
            assert(empty.isEmpty)
            let fallback = await fetch(SkipSegmentMetadata(imdbID: failure, tmdbID: "valid", season: 1, episode: 2), .both)
            assert(fallback == [secondary, credits], "One provider failing must not suppress the other")
        }
        done.signal()
    }
    assert(done.wait(timeout: .now() + 30) == .success)
    print("PASS: skip fetching off main, provider modes, User-Agent, HTTP/transport/JSON failures and fallback")
}

private func runChapterNavigationTests() {
    typealias Nav = ChapterNavigation
    let chapters = Nav.sorted([
        TimelineChapter(startMs: 600_000, title: "The Heist"),
        TimelineChapter(startMs: 0, title: "Opening"),
        TimelineChapter(startMs: -1, title: "Bad"),
        TimelineChapter(startMs: 1_200_000),
    ])
    assert(chapters.map(\.startMs) == [0, 600_000, 1_200_000], "Sorted like the timeline frame")
    func jump(_ positionMs: Int, _ forward: Bool) -> Int? {
        Nav.jumpTarget(chapters: chapters, positionMs: positionMs, forward: forward)?.number
    }

    // Next: the first start beyond position + 1 s lead.
    assert(jump(0, true) == 2)
    assert(jump(599_500, true) == 3, "A jump that has not landed yet does not pick the same chapter")
    assert(jump(598_000, true) == 2)
    assert(jump(1_200_000, true) == nil, "Past the last chapter there is no next")
    // Previous: restart after 5 s into a chapter, otherwise go back one, clamped to the first.
    assert(jump(610_000, false) == 2, "More than 5 s in restarts the chapter")
    assert(jump(605_000, false) == 1, "Exactly 5 s in goes back one")
    assert(jump(602_000, false) == 1)
    assert(jump(1_000, false) == 1, "The first chapter clamps")
    let late = [TimelineChapter(startMs: 30_000, title: "A"), TimelineChapter(startMs: 60_000)]
    assert(Nav.jumpTarget(chapters: late, positionMs: 10_000, forward: false)?.number == 1,
           "Before the first chapter, previous goes to chapter 1")
    let single = [TimelineChapter(startMs: 0, title: "Only")]
    assert(Nav.jumpTarget(chapters: single, positionMs: 0, forward: true) == nil)
    assert(Nav.jumpTarget(chapters: single, positionMs: 50_000, forward: false) == nil)
    assert(Nav.jumpTarget(chapters: [], positionMs: 0, forward: true) == nil)

    // Repeated presses chain from the pending target, not a stale reported position.
    var pending = 0
    for expected in [2, 3] {
        let target = Nav.jumpTarget(chapters: chapters, positionMs: pending, forward: true)!
        assert(target.number == expected)
        pending = target.chapter.startMs
    }
    assert(Nav.jumpTarget(chapters: chapters, positionMs: pending, forward: false)?.number == 2,
           "Previous right after landing goes back one chapter")

    // Labels and captions.
    let heist = Nav.jumpTarget(chapters: chapters, positionMs: 0, forward: true)!
    assert(Nav.label(heist) == "Chapter 2 · The Heist")
    // Muxer placeholder titles are not repeated after the number.
    assert(Nav.label(ChapterJumpTarget(number: 2, chapter: TimelineChapter(startMs: 0, title: "Chapter 2"))) == "Chapter 2")
    assert(Nav.label(ChapterJumpTarget(number: 2, chapter: TimelineChapter(startMs: 0, title: "chapter 02"))) == "Chapter 2")
    assert(Nav.label(ChapterJumpTarget(number: 2, chapter: TimelineChapter(startMs: 0, title: "Chapter 3"))) == "Chapter 2 · Chapter 3")
    assert(Nav.toast(heist) == "Chapter 2 · The Heist")
    assert(Nav.toast(Nav.jumpTarget(chapters: chapters, positionMs: 1_300_000, forward: true)) == "Last chapter")
    assert(Nav.label(ChapterJumpTarget(number: 3, chapter: TimelineChapter(startMs: 1, title: "  ")))
           == "Chapter 3", "A blank title reads as the number")
    assert(Nav.captionAt(chapters: chapters, positionMs: 1_250_000) == "Chapter 3")
    assert(Nav.captionAt(chapters: chapters, positionMs: 700_000) == "Chapter 2 · The Heist")
    assert(Nav.captionAt(chapters: late, positionMs: 1_000) == nil, "Nothing before the first chapter")
    assert(Nav.captionAt(chapters: single, positionMs: 9_000) == "Only", "A lone chapter shows only its title")
    assert(Nav.captionAt(chapters: [TimelineChapter(startMs: 0)], positionMs: 9_000) == nil)

    let segments = [SkipSegment(type: "intro", startMs: 10_000, endMs: 40_000),
                    SkipSegment(type: "outro", startMs: 1_700_000, endMs: nil)]
    func caption(_ ms: Int) -> String? {
        Nav.timelineCaption(chapters: chapters, segments: segments, positionMs: ms, durationMs: 1_800_000)
    }
    assert(caption(20_000) == "Intro", "A segment wins over the chapter")
    assert(caption(40_000) == "Chapter 1 · Opening", "A segment end is exclusive")
    assert(caption(1_750_000) == "Credits", "Outro reads Credits and open-ended runs to the end")
    assert(Nav.segmentLabel("recap") == "Recap" && Nav.segmentLabel("preview") == "Preview")
    assert(Nav.timelineCaption(chapters: [], segments: [], positionMs: 0, durationMs: 0) == nil)

    // Geometry: gaps skip the chapter at 0 and any at or past the end.
    let fractions = Nav.chapterFractions(
        chapters: chapters + [TimelineChapter(startMs: 1_800_000)], durationMs: 1_800_000)
    assert(fractions.count == 2 && abs(fractions[0] - 1.0 / 3) < 1e-9 && abs(fractions[1] - 2.0 / 3) < 1e-9)
    assert(Nav.chapterFractions(chapters: chapters, durationMs: 0).isEmpty, "No duration, no gaps")
    assert(Nav.chapterFractions(chapters: [TimelineChapter(startMs: 500)], durationMs: 1000).isEmpty,
           "One chapter has nothing to separate")
    let ranges = Nav.segmentRanges(segments: segments + [SkipSegment(type: "intro", startMs: 5, endMs: 5),
                                                         SkipSegment(type: "bogus", startMs: 0, endMs: 9)],
                                   durationMs: 2_000_000)
    assert(ranges == [0.005...0.02, 0.85...1.0], "Open-ended clamps to the end; invalid segments draw nothing")
    assert(Nav.segmentRanges(segments: [SkipSegment(type: "outro", startMs: 900, endMs: 5000)], durationMs: 1000)
           == [0.9...1.0], "Bands clamp to the duration")
    assert(Nav.segmentRanges(segments: segments, durationMs: 0).isEmpty)

    // AVPlayer Chapters panel entries.
    let markers = Nav.navigationMarkers(chapters: [TimelineChapter(startMs: 600_000), TimelineChapter(startMs: 0, title: " Opening ")],
                                        durationMs: 900_000)
    assert(markers == [ChapterNavigationMarker(startMs: 0, endMs: 600_000, title: "Opening"),
                       ChapterNavigationMarker(startMs: 600_000, endMs: 900_000, title: "Chapter 2")])
    let unknownEnd = Nav.navigationMarkers(chapters: chapters, durationMs: nil)
    assert(unknownEnd.last == ChapterNavigationMarker(startMs: 1_200_000, endMs: nil, title: "Chapter 3"))
    assert(Nav.navigationMarkers(chapters: single, durationMs: 900_000).isEmpty, "One chapter adds no Chapters tab")
    print("PASS: chapter jumps (lead, restart, clamp, chain), labels, captions, gaps, bands and AVPlayer markers")
}

private func runChapterRemoteTests() {
    for scrubbing in [false, true] {
        for visible in [false, true] {
            let chrome = PlayerChromeState(sessionMatches: true, scrubbing: scrubbing, controlsVisible: visible)
            assert(PlayerRemoteNavigation.effect(for: "dpad_up", chrome: chrome) == .adjustAppVolume(steps: 1))
            assert(PlayerRemoteNavigation.effect(for: "dpad_down", chrome: chrome) == .adjustAppVolume(steps: -1))
            var panel = chrome
            panel.infoPanel = true
            assert(PlayerRemoteNavigation.effect(for: "dpad_up", chrome: panel) == .moveHighlight(delta: -1))
            assert(PlayerRemoteNavigation.effect(for: "dpad_down", chrome: panel) == .moveHighlight(delta: 1))
            assert(PlayerRemoteNavigation.effect(for: "dpad_center", chrome: panel) == .activateHighlight)
            assert(PlayerRemoteNavigation.effect(for: "dpad_left", chrome: panel) == .seekBackward)
            assert(PlayerRemoteNavigation.effect(for: "dpad_right", chrome: panel) == .seekForward)
            var playlist = chrome
            playlist.playlist = true
            assert(PlayerRemoteNavigation.effect(for: "dpad_up", chrome: playlist) == .moveHighlight(delta: -1))
            assert(PlayerRemoteNavigation.effect(for: "dpad_down", chrome: playlist) == .moveHighlight(delta: 1))
        }
    }
    print("PASS: network Up/Down adjust volume outside lists, including hold-scrub, and panel rows own highlight/activation")
}

private func runTransportChromeTests() {
    assert(TransportBarMetrics.horizontalInset == 80 && TransportBarMetrics.bottomInset == 60)
    assert(TransportBarMetrics.frameHeight == 14 && TransportBarMetrics.lineHeight == 6)
    assert(TransportBarMetrics.thumbDiameter == 16)
    assert(TransportTimeLabels.elapsed(0) == "0:00")
    assert(TransportTimeLabels.elapsed(65.9) == "1:05")
    assert(TransportTimeLabels.elapsed(3723) == "1:02:03")
    assert(TransportTimeLabels.remaining(12, duration: 3723) == "−1:01:51")
    assert(TransportTimeLabels.remaining(3723, duration: 3723) == "−0:00")
    assert(TransportTimeLabels.remaining(4000, duration: 3723) == "−0:00")
    for invalid in [-1.0, .nan, .infinity, -.infinity] {
        assert(TransportTimeLabels.elapsed(invalid) == "0:00")
        assert(TransportTimeLabels.remaining(invalid, duration: 3723) == "−1:02:03")
        assert(TransportTimeLabels.remaining(12, duration: invalid).isEmpty)
    }
    assert(TransportTimeLabels.elapsed(.greatestFiniteMagnitude) == "0:00")
    assert(TransportTimeLabels.remaining(12, duration: 0).isEmpty)
    // AVPlayer clock and the label riding under the playhead.
    assert(TransportTimeLabels.clock(0) == "0:00" && TransportTimeLabels.clock(111) == "1:51")
    assert(TransportTimeLabels.clock(3723) == "1:02:03")
    assert(TransportTimeLabels.clockRemaining(111, duration: 301) == "-3:10")
    assert(TransportTimeLabels.clockRemaining(400, duration: 301) == "-0:00")
    assert(TransportTimeLabels.clockRemaining(12, duration: .nan).isEmpty)
    let start = TransportTimeLabels.playheadLabelLayout(fraction: 0, width: 1000, elapsedWidth: 80, remainingWidth: 90)
    assert(start.x == 0 && start.showsRemaining)
    let middle = TransportTimeLabels.playheadLabelLayout(fraction: 0.5, width: 1000, elapsedWidth: 80, remainingWidth: 90)
    assert(middle.x == 460 && middle.showsRemaining)
    let end = TransportTimeLabels.playheadLabelLayout(fraction: 1, width: 1000, elapsedWidth: 80, remainingWidth: 90)
    assert(end.x == 920 && !end.showsRemaining)
    assert(TransportTimeLabels.playheadLabelLayout(fraction: .nan, width: 1000, elapsedWidth: 80, remainingWidth: 90).x == 0)
    assert(TransportTimeLabels.playheadLabelLayout(fraction: 0.5, width: 0, elapsedWidth: 80, remainingWidth: 90).x == 0)
    assert(TransportTimeLabels.metadataSubtitle(title: "Show", year: "2024", season: 2, episode: 4,
                                               episodeTitle: "  The Heist  ") == "S2 E4 · The Heist")
    assert(TransportTimeLabels.metadataSubtitle(season: 2, episode: 4) == "S2 E4")
    assert(TransportTimeLabels.metadataSubtitle(season: 0, episode: 0, episodeTitle: "Special") == "S0 E0 · Special")
    assert(TransportTimeLabels.metadataSubtitle(season: 2, episode: 4, episodeTitle: " \n ") == "S2 E4")
    assert(TransportTimeLabels.metadataSubtitle(year: " 2024 ") == "2024")
    assert(TransportTimeLabels.metadataSubtitle(year: "2024", season: 2) == "2024")
    assert(TransportTimeLabels.metadataSubtitle(title: "Only the main title", episodeTitle: "No coordinates").isEmpty)
    assert(TransportTimeLabels.metadataSubtitle().isEmpty)
    print("PASS: transport metrics, elapsed/remaining time bounds, metadata presence and season-zero labels")

    assert(TransportScrub.clickSkipSeconds == 10 && TransportScrub.remoteSkipSeconds == 15)
    assert(TransportScrub.holdThreshold == 0.5)
    func proposal(_ translation: Double, velocity: Double = 0, duration: Double = 1000) -> Double {
        TransportScrub.proposal(origin: 500, translationX: translation, velocityX: velocity, duration: duration)
    }
    // 1000 s item: a full 1920 pt swipe spans the 600 s cap (0.3125 s per point).
    assert(proposal(0) == 500)
    assert(proposal(192) == 560 && proposal(-192) == 440)
    assert(proposal(192, velocity: 299) == 560 && proposal(192, velocity: -299) == 560)
    assert(proposal(192, velocity: 300) == 560)
    assert(proposal(192, velocity: 1150) == 590)
    assert(proposal(192, velocity: 2000) == 620 && proposal(192, velocity: -2000) == 620)
    assert(proposal(192, velocity: 10000) == 620, "Gain caps at 2x")
    assert(proposal(1920) == 1000 && proposal(-1920) == 0, "Full swipe covers the capped span")
    assert(proposal(.greatestFiniteMagnitude) == 1000 && proposal(-.greatestFiniteMagnitude) == 0)
    for invalid in [Double.nan, .infinity, -.infinity] {
        assert(proposal(invalid) == 500)
        assert(proposal(192, velocity: invalid) == 560)
        assert(proposal(192, duration: invalid) == 500)
    }
    assert(proposal(192, duration: 0) == 500 && proposal(192, duration: -1) == 500)
    // A 42-minute episode: a 300 pt swipe moves ~94 s, not to either end.
    assert(abs(TransportScrub.proposal(origin: 1000, translationX: 300, velocityX: 0, duration: 2520) - 1093.75) < 0.001)
    // Short items: the whole item per full swipe (60 s minimum span).
    assert(TransportScrub.proposal(origin: 5, translationX: 1920, velocityX: 0, duration: 10) == 10)
    assert(TransportScrub.proposal(origin: .nan, translationX: 0, velocityX: 0, duration: 10) == 0)
    print("PASS: transport click/remote/hold constants, scrub direction, velocity gain, clamps and invalid inputs")

    assert(TransportMetadata().isEmpty && !TransportMetadata(year: "1999").isEmpty
        && !TransportMetadata(genres: ["Drama"]).isEmpty)
    assert(TransportBarMetrics.skipVisibleInset == 240 && TransportBarMetrics.skipHiddenInset == 80)
    // Duplicate chapter starts collapse; card frames sit a little into each chapter.
    let duplicated = ChapterNavigation.sorted([TimelineChapter(startMs: 240_000, title: "Credits"),
        TimelineChapter(startMs: 0, title: "Opening"), TimelineChapter(startMs: 240_000, title: "Credits")])
    assert(duplicated.map(\.startMs) == [0, 240_000])
    let frames = ChapterNavigation.thumbnailTimes(chapters: [TimelineChapter(startMs: 0),
        TimelineChapter(startMs: 20_000), TimelineChapter(startMs: 200_000)], durationMs: 300_000)
    assert(frames.map(\.startMs) == [0, 20_000, 200_000])
    assert(frames.map(\.seconds) == [5, 30, 210])
    assert(ChapterNavigation.thumbnailTimes(chapters: [TimelineChapter(startMs: 0)], durationMs: 300_000).isEmpty)
    let many = (0..<60).map { TimelineChapter(startMs: $0 * 10_000) }
    assert(ChapterNavigation.thumbnailTimes(chapters: many, durationMs: 700_000).count == ChapterNavigation.maxThumbnails)
    print("PASS: panel chapter labels/targets/checks, selected-row focus, tab clamps, Skip clearance and auto-hide gates")

    var stack = PlayerChromeState(sessionMatches: true, engineMenu: true, scrubbing: true,
                                  playlist: true, controlsVisible: true, infoPanel: true)
    for expected: PlayerRemoteEffect in [.dismissInfoPanel, .dismissEngineMenu, .dismissScrub,
                                        .dismissPlaylist, .dismissControls, .exitPlayback] {
        let effect = PlayerRemoteNavigation.effect(for: "back", chrome: stack)
        assert(effect == expected)
        PlayerRemoteNavigation.closing(effect, in: &stack)
        if effect == .dismissInfoPanel {
            assert(!stack.infoPanel && stack.engineMenu && stack.scrubbing && stack.playlist && stack.controlsVisible)
        }
    }
    var panel = PlayerChromeState(sessionMatches: true, engineMenu: true, playlist: true,
                                 controlsVisible: true, infoPanel: true)
    assert(PlayerRemoteNavigation.listOwner(in: panel) == .infoPanel)
    assert(PlayerRemoteNavigation.effect(for: "home", chrome: panel) == .exitPlayback)
    panel.stillWatching = true
    assert(PlayerRemoteNavigation.effect(for: "back", chrome: panel) == .dismissStillWatching)
    assert(PlayerRemoteNavigation.listOwner(in: panel) == .stillWatching)
    panel.sessionMatches = false
    assert(PlayerRemoteNavigation.effect(for: "back", chrome: panel) == .ignored)
    assert(PlayerRemoteNavigation.effect(for: "home", chrome: panel) == .ignored)
    var transport = PlayerChromeState(sessionMatches: true, controlsVisible: true)
    let firstBack = PlayerRemoteNavigation.effect(for: "back", chrome: transport)
    assert(firstBack == .dismissControls)
    PlayerRemoteNavigation.closing(firstBack, in: &transport)
    assert(PlayerRemoteNavigation.effect(for: "back", chrome: transport) == .exitPlayback)
    let snapshot = PlayerEngineChromeSnapshot(controlsVisible: true, infoPanel: true)
    let copied = snapshot.chrome(sessionMatches: true, stillWatching: false, playlist: false)
    assert(copied.infoPanel && copied.controlsVisible)
    // Panel ownership replaces the old subtitle/audio menus.
    assert(PlayerRemoteNavigation.effect(for: "back", chrome: PlayerChromeState(
        sessionMatches: true, engineMenu: true, infoPanel: true)) == .dismissInfoPanel)
    print("PASS: info-panel Back/list priority, shared snapshot flags, paused-HUD exit levels, Home and stale keys")

    // The episode line is dropped when the title already carries it.
    assert(TransportTimeLabels.distinctSubtitle("S1 E5 · Little Pot Rock", title: "Below · S1E5 · Little Pot Rock").isEmpty)
    assert(TransportTimeLabels.distinctSubtitle("S1 E5 · Little Pot Rock", title: "Below") == "S1 E5 · Little Pot Rock")
    assert(TransportTimeLabels.distinctSubtitle("2024", title: "Movie") == "2024")
    assert(TransportTimeLabels.distinctSubtitle("", title: "Movie").isEmpty)
    // 4K artwork: TMDB sizes are upgraded, then the URL as sent is the fallback.
    let backdrop = ArtworkURL.candidates("https://image.tmdb.org/t/p/w780/abc.jpg", kind: .backdrop)
    assert(backdrop.map(\.absoluteString) == ["https://image.tmdb.org/t/p/original/abc.jpg",
                                               "https://image.tmdb.org/t/p/w780/abc.jpg"])
    let posterArt = ArtworkURL.candidates("https://image.tmdb.org/t/p/w342/p.jpg", kind: .poster)
    assert(posterArt.map(\.absoluteString).first == "https://image.tmdb.org/t/p/w780/p.jpg" && posterArt.count == 2)
    assert(ArtworkURL.candidates("https://image.tmdb.org/t/p/w1280/p.jpg", kind: .poster).count == 1, "Never shrinks")
    assert(ArtworkURL.candidates("https://image.tmdb.org/t/p/w300/b.jpg", kind: .card).first?.absoluteString
        == "https://image.tmdb.org/t/p/w780/b.jpg")
    assert(ArtworkURL.candidates("https://image.tmdb.org/t/p/w780/b.jpg", kind: .card).count == 1)
    // Playlist card text: episode lines, else the item title, else a numbered fallback.
    let episodeCard = PlaylistCardText.lines(title: "Below", season: 1, episode: 6, episodeTitle: "The Tide", index: 1)
    assert(episodeCard.eyebrow == "S1 · E6" && episodeCard.title == "The Tide")
    assert(PlaylistCardText.lines(title: "Below", season: 1, episode: 6, episodeTitle: " ", index: 1).title == "Below")
    assert(PlaylistCardText.lines(title: nil, season: 2, episode: 3, episodeTitle: nil, index: 0).title == "Episode 3")
    let movieCard = PlaylistCardText.lines(title: "Heat", season: nil, episode: nil, episodeTitle: nil, index: 0)
    assert(movieCard.eyebrow.isEmpty && movieCard.title == "Heat")
    assert(PlaylistCardText.lines(title: "", season: nil, episode: 4, episodeTitle: "x", index: 2).title == "Item 3")
    assert(ArtworkURL.candidates("https://image.tmdb.org/t/p/original/b.jpg", kind: .backdrop).count == 1)
    assert(ArtworkURL.candidates("https://images.metahub.space/background/medium/tt1/img", kind: .backdrop).count == 1)
    assert(ArtworkURL.candidates("https://image.tmdb.org/other/w780/b.jpg", kind: .backdrop).count == 1)
    assert(ArtworkURL.candidates("", kind: .poster).isEmpty && ArtworkURL.candidates("file:///x.jpg", kind: .poster).isEmpty)
    assert(!TransportMetadata(posterURL: "https://image.tmdb.org/t/p/w342/p.jpg").isEmpty, "A poster alone fills Info")
    assert(PlayerRemoteNavigation.physicalPlaybackEffect(for: .select, scrubbing: false,
        selectActivatesFocusedControl: true) == .ignored, "Action Select never toggles playback")
    print("PASS: metadata, artwork, playlist cards and remote navigation")

    let ready = TransportChrome(userPaused: true, duration: 100)
    assert(TransportKeyRoute.canTouchScrub(chrome: ready))
    for duration in [0.0, -1, .nan, .infinity] {
        var invalid = ready
        invalid.duration = duration
        assert(!TransportKeyRoute.canTouchScrub(chrome: invalid))
    }
    for path in [\TransportChrome.prebuffering, \.hasFailure, \.skipPillFocused,
                 \.navigation.stillWatching, \.navigation.infoPanel, \.navigation.engineMenu,
                 \.navigation.playlist,
                 \.navigation.settingsSheet, \.navigation.scrubbing] {
        var blocked = ready
        blocked[keyPath: path] = true
        assert(!TransportKeyRoute.canTouchScrub(chrome: blocked))
    }
    var playing = ready
    playing.userPaused = false
    assert(!TransportKeyRoute.canTouchScrub(chrome: playing))
    print("PASS: Up reaches actions, Down opens Info from the scrubber, panel/list priority and touch-scrub gates")

    let placement = TransportSubtitlePlacement.position
    assert(placement(0, 1080) == 100)
    assert(placement(360, 1080) < 70)
    assert(placement(880, 1080) < placement(360, 1080))
    assert(placement(360, 1080) == placement(720 + 24, 2160))
    assert(placement(2000, 1080) == TransportSubtitlePlacement.minimumPosition)
    for invalid in [0.0, -1, .nan, .infinity] {
        assert(placement(360, invalid) == 100)
        assert(placement(invalid, 1080) == 100)
    }
    assert(placement(0, 1080) == TransportSubtitlePlacement.normalPosition, "Hiding chrome restores subtitles")
    print("PASS: subtitle placement clears transport/panel, scales by viewport, clamps and restores when hidden")

    for cache in [false, true] {
        for enginePaused in [false, true] {
            let paused = PlaybackSurfaceState.resolve(cacheStalled: cache, userPaused: true,
                                                      prebuffering: false, enginePaused: enginePaused)
            assert(paused == .paused && !paused.showsSpinner)
            let preplay = PlaybackSurfaceState.resolve(cacheStalled: cache, userPaused: false,
                                                       prebuffering: true, enginePaused: enginePaused)
            assert(preplay == .paused && !preplay.showsSpinner)
            let active = PlaybackSurfaceState.resolve(cacheStalled: cache, userPaused: false,
                                                      prebuffering: false, enginePaused: enginePaused)
            assert(active == (cache ? .buffering : enginePaused ? .paused : .playing))
            assert(active.showsSpinner == cache)
        }
    }
    assert(PlaybackSurfaceState.buffering.rawValue == "buffering")
    print("PASS: playback surface reduction, user-pause/pre-play precedence and spinner visibility")

    let open = "The media couldn't be loaded"
    let generic = "The media couldn't be loaded"
    assert(PlaybackFailureMessage.sentence(forMpvCode: -13) == open)
    for code: Int32 in -11 ... -5 { assert(PlaybackFailureMessage.sentence(forMpvCode: code) == open) }
    for code: Int32 in [0, -1, -4, -12, -14, Int32.min, Int32.max] {
        assert(PlaybackFailureMessage.sentence(forMpvCode: code) == generic)
    }
    for sentence in [open, generic] { assert(!sentence.contains("://") && !sentence.contains("//")) }
    let cases: [(PlaybackFailureMessage.Category, String)] = [
        (.unsupported, "The link didn't return a playable video or the format isn't supported"),
        (.http(401), "The link was refused (HTTP 401)"), (.http(403), "The link was refused (HTTP 403)"),
        (.http(404), "The video wasn't found (HTTP 404)"), (.http(410), "The video wasn't found (HTTP 410)"),
        (.http(503), "The media couldn't be loaded (HTTP 503)"), (.http(999), generic),
        (.network, "The TV couldn't reach the video server"), (.stall, "The video stopped loading"),
        (.decoder, "The TV couldn't decode this video"), (.generic, generic),
    ]
    for (category, sentence) in cases {
        assert(PlaybackFailureMessage.sentence(for: category) == sentence)
        assert(PlaybackFailureMessage.sentence(forMpvCode: -13, category: category) == sentence)
        var attempt = PlaybackFailureSession()
        assert(attempt.present(code: -13, category: category, attempt: attempt.attempt))
        assert(attempt.sentence == sentence)
    }
    assert(PlaybackFailureMessage.sentence(forMpvCode: -17) == "The link didn't return a playable video or the format isn't supported")
    let logs: [(String, PlaybackFailureMessage.Category)] = [
        ("HTTP error 403 Forbidden https://private.example/token", .http(403)),
        ("Failed to resolve hostname private.example", .network),
        ("Failed to recognize file format https://private.example/token", .unsupported),
    ]
    for (text, category) in logs { assert(PlaybackFailureMessage.category(prefix: "cplayer", text: text) == category) }
    assert(PlaybackFailureMessage.category(prefix: "sub", text: "Failed to open subtitle") == nil)
    assert(PlaybackFailureMessage.category(prefix: "cplayer", text: "https://private.example/http_403") == nil)
    for prefix in ["vd", "ad", "cplayer", "ffmpeg", "ffmpeg/video"] {
        for text in ["Failed to initialize a decoder for codec", "Error while decoding frame!"] {
            assert(PlaybackFailureMessage.category(prefix: prefix, text: text) == nil)
        }
    }
    var failureLogs = PlaybackFailureLogState()
    failureLogs.record(prefix: "ffmpeg/https", level: 20, text: "HTTP error 404 subtitle missing")
    assert(failureLogs.category == .http(404))
    failureLogs.playbackHealthy() // First frame / PLAYBACK_RESTART.
    assert(failureLogs.category == nil)
    assert(PlaybackFailureMessage.sentence(forMpvCode: -13, category: failureLogs.category) == generic)
    failureLogs.record(prefix: "ffmpeg/https", level: 20, text: "HTTP error 404 segment missing")
    failureLogs.positionChanged(1)
    assert(failureLogs.category == nil, "Progress after a recovered HLS error clears the category")
    failureLogs.record(prefix: "ffmpeg/https", level: 20, text: "HTTP error 403 expired")
    failureLogs.positionChanged(1)
    assert(failureLogs.category == .http(403), "Frozen samples preserve current failure evidence")
    failureLogs.record(prefix: "ffmpeg/https", level: 30, text: "HTTP error 404 warning")
    assert(failureLogs.category == .http(403), "Debug warnings never classify failures")
    failureLogs.beginFile()
    assert(failureLogs.category == nil)
    failureLogs.record(prefix: "ffmpeg/tcp", level: 20, text: "Connection timed out private.example")
    assert(failureLogs.category == .network)
    print("PASS: recovered HTTP errors, native restart/progress resets and error-only classification")
    print("PASS: safe playback category, HTTP, mpv code, log classification and on-screen/session sentences")

    assert(PlaybackFailureModel.actions(hasNextItem: false) == [.tryAgain, .close])
    assert(PlaybackFailureModel.actions(hasNextItem: true) == [.tryAgain, .next, .close])
    assert(PlaybackFailureAction.tryAgain.rawValue == "Try Again")
    assert(PlaybackFailureAction.next.rawValue == "Next" && PlaybackFailureAction.close.rawValue == "Close")
    for hasNext in [false, true] {
        assert(PlaybackFailureModel.actions(hasNextItem: hasNext).first == PlaybackFailureModel.defaultAction)
    }
    assert(PlaybackFailureModel.autoCloseSeconds == 60)
    for elapsed in [-1.0, 0, 59.999, .nan, .infinity, -.infinity] {
        assert(!PlaybackFailureModel.shouldAutoClose(elapsedSeconds: elapsed))
    }
    assert(PlaybackFailureModel.shouldAutoClose(elapsedSeconds: 60))
    assert(PlaybackFailureModel.shouldAutoClose(elapsedSeconds: 61))
    let initial = PlaybackFailureModel.phoneReport(for: .presented(mpvCode: -13))
    assert(initial == .errorStatus(reason: open), "Presentation immediately reports the error, never idle")
    assert(PlaybackFailureModel.phoneReport(for: .tryAgain) == nil)
    assert(PlaybackFailureModel.phoneReport(for: .next) == nil)
    assert(PlaybackFailureModel.phoneReport(for: .presented(mpvCode: -999)) == .errorStatus(reason: generic))
    for closing: PlaybackFailureModel.Event in [.close, .phoneStop, .autoClose] {
        assert(PlaybackFailureModel.phoneReport(for: closing) == .idleContext)
    }
    let retryAndNext: [PlaybackFailureModel.Event] = [
        .presented(mpvCode: -13), .tryAgain, .presented(mpvCode: -999), .next,
    ]
    assert(retryAndNext.compactMap { PlaybackFailureModel.phoneReport(for: $0) }
           == [.errorStatus(reason: open), .errorStatus(reason: generic)])
    print("PASS: error actions/default focus, optional Next, 60-second auto-close and error-now/idle-on-close reporting")
}

private func runPlaybackFailureSessionTests() {
    var session = PlaybackFailureSession()
    let first = session.beginAttempt()
    assert(session.matches(first) && session.sentence == nil)
    assert(!session.close(attempt: first), "Normal playback is not an error-screen close")
    assert(session.present(code: -13, attempt: first))
    assert(session.sentence == PlaybackFailureMessage.sentence(forMpvCode: -13))
    assert(!session.present(code: -999, attempt: first), "Duplicate end/init errors cannot restart the 60-second timer")
    let retry = session.beginAttempt()
    assert(session.sentence == nil && !session.matches(first))
    assert(!session.present(code: -13, attempt: first), "A late result from the failed attempt must not replace its retry")
    assert(!session.close(attempt: first), "An old timeout cannot close the retry")
    assert(session.present(code: -999, attempt: retry))
    assert(session.sentence == PlaybackFailureMessage.sentence(forMpvCode: -999))
    assert(session.close(attempt: retry))
    assert(!session.matches(retry) && !session.close(attempt: retry))
    assert(!session.present(code: -13, attempt: retry), "Close is terminal for that attempt")
    let nextItem = session.beginAttempt()
    assert(session.sentence == nil && session.matches(nextItem))
    assert(!session.close(attempt: retry))
    assert(session.present(code: -13, attempt: nextItem))
    _ = session.beginAttempt() // item replacement or teardown
    assert(!session.matches(nextItem) && !session.present(code: -13, attempt: nextItem))
    print("PASS: error attempt fencing, duplicate failures, retry/item replacement, close and stale timeouts")
}

private func runPlayerSettingsMenuTests() {
    let mpv = PlayerSettingsAvailability.forEngine("mpv", sidecarOverlayActive: false)
    let avNoSidecar = PlayerSettingsAvailability.forEngine("avplayer", sidecarOverlayActive: false)
    let avSidecar = PlayerSettingsAvailability.forEngine("avplayer", sidecarOverlayActive: true)

    // Menu / row ids → PlayerTuning.Command (the design's examples).
    assert(PlayerSettingsItem.command(id: "speed:1.25", currentOffsetMs: 0) == .speed(1.25))
    assert(PlayerSettingsItem.command(id: "scaling:Zoom", currentOffsetMs: 0) == .scaling(.zoom))
    assert(PlayerSettingsItem.command(id: "sub_offset:+500", currentOffsetMs: 250) == .subtitleOffsetDelta(500))
    assert(PlayerSettingsItem.command(id: "sub_offset:-100", currentOffsetMs: 250) == .subtitleOffsetDelta(-100))
    assert(PlayerSettingsItem.command(id: "sub_offset:reset", currentOffsetMs: 250) == .subtitleOffsetDelta(-250))
    assert(PlayerSettingsItem.command(id: "sub_offset:reset", currentOffsetMs: -1_500) == .subtitleOffsetDelta(1_500))
    for invalid in ["", "speed:3", "speed:1.3", "scaling:zoom", "sub_offset:+250", "sub_offset:", "reset"] {
        assert(PlayerSettingsItem.command(id: invalid, currentOffsetMs: 0) == nil, "Unknown menu id must be ignored")
    }
    // Every id round-trips, and every command is one the engine accepts.
    for item in PlayerSettingsItem.items(availability: mpv) {
        assert(PlayerSettingsItem(id: item.id) == item)
        assert(mpv.allows(item.command(currentOffsetMs: 250)))
    }
    assert(PlayerSettingsItem.speeds == [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2])
    assert(PlayerSettingsItem.items(in: .speed).allSatisfy {
        guard case .speed(let value) = $0 else { return false }
        return PlayerTuning.speedRange.contains(value)
    })

    // Reset through the real tuning model returns the offset to zero.
    var tuning = PlayerTuning()
    assert(tuning.apply(PlayerSettingsItem.subtitleStep(500).command(currentOffsetMs: tuning.subtitleOffsetMs)))
    assert(tuning.apply(PlayerSettingsItem.subtitleStep(-100).command(currentOffsetMs: tuning.subtitleOffsetMs)))
    assert(tuning.subtitleOffsetMs == 400)
    assert(tuning.apply(PlayerSettingsItem.subtitleReset.command(currentOffsetMs: tuning.subtitleOffsetMs)))
    assert(tuning.subtitleOffsetMs == 0)
    assert(!tuning.apply(PlayerSettingsItem.subtitleReset.command(currentOffsetMs: 0)), "Reset at zero is a no-op")

    // Sections: Subtitle Sync last, and only while offset is available.
    assert(PlayerSettingsItem.sections(availability: mpv) == [.speed, .scaling, .subtitleSync])
    assert(PlayerSettingsItem.sections(availability: avNoSidecar) == [.speed, .scaling])
    assert(PlayerSettingsItem.sections(availability: avSidecar) == [.speed, .scaling, .subtitleSync])

    tuning = PlayerTuning(speed: 1.25, subtitleOffsetMs: 250, scaling: .zoom)

    // Labels the menus show beside their titles.
    assert(PlayerSettingsItem.currentLabel(.speed, tuning: tuning) == "1.25×")
    assert(PlayerSettingsItem.currentLabel(.scaling, tuning: tuning) == "Zoom")
    assert(PlayerSettingsItem.currentLabel(.subtitleSync, tuning: tuning) == "+250 ms")
    assert(PlayerSettingsItem.offsetLabel(0) == "0 ms" && PlayerSettingsItem.offsetLabel(-1_500) == "−1500 ms")
    assert(PlayerSettingsItem.speedLabel(1) == "1×" && PlayerSettingsItem.speedLabel(0.3) == "0.3×")
    print("PASS: Settings tab rows and AVPlayer tuning menus map to PlayerTuning commands, including Reset")
}

private func runTouchScrubTests() {
    let ready = TransportChrome(userPaused: true, duration: 1000)
    func accepts(_ x: Double, _ y: Double, _ chrome: TransportChrome = ready, action: Bool = false) -> Bool {
        TouchScrubSession.canBegin(chrome: chrome, actionFocused: action, translationX: x, translationY: y)
    }
    assert(accepts(12, 0) && accepts(-12, 5))
    assert(!accepts(11, 0) && !accepts(12, 12) && !accepts(12, 30))
    assert(!accepts(.nan, 0) && !accepts(20, .infinity))
    assert(!accepts(20, 0, action: true))
    for path in [\TransportChrome.prebuffering, \.hasFailure, \.skipPillFocused,
                 \.navigation.stillWatching, \.navigation.infoPanel, \.navigation.engineMenu,
                 \.navigation.settingsSheet, \.navigation.playlist, \.navigation.scrubbing] {
        var chrome = ready
        chrome[keyPath: path] = true
        assert(!accepts(20, 0, chrome))
    }
    var playing = ready
    playing.userPaused = false
    assert(!accepts(20, 0, playing))
    for duration in [0.0, -1, .nan, .infinity] {
        var invalid = ready
        invalid.duration = duration
        assert(!accepts(20, 0, invalid))
    }
    print("PASS: paused pan gates, horizontal slop, vertical swipe ownership, button/list/Skip focus and invalid durations")

    // 1000 s item: 320 pt of touchpad travel is 100 s (600 s per 1920 pt).
    var scrub = TouchScrubSession()
    let token = scrub.begin(position: 100, duration: 1000)!
    assert(scrub.begin(position: 100, duration: 1000) == nil, "Cannot begin another live pan")
    assert(scrub.update(token: token, translationX: 320, velocityX: 0))
    assert(scrub.proposal?.position == 200 && scrub.proposal?.origin == 100)
    scrub.click(by: TransportScrub.clickSkipSeconds)
    assert(scrub.proposal?.position == 210)
    assert(scrub.update(token: token, translationX: 480, velocityX: 0))
    assert(scrub.proposal?.position == 260, "Later pan samples preserve click adjustments")
    assert(scrub.update(token: token, translationX: 320, velocityX: 2000))
    assert(scrub.proposal?.position == 310, "Fast drag uses the twofold gain")
    scrub.click(by: 5000)
    assert(scrub.proposal?.position == 1000)
    scrub.click(by: -5000)
    assert(scrub.proposal?.position == 0)
    let duringDrag = scrub.commit()!
    assert(duringDrag == TouchScrubSession.Commit(position: 0, requiresSeek: true))
    assert(scrub.proposal == nil && scrub.commit() == nil)
    print("PASS: pan preview, gain, click accumulation, clamps and mid-pan commit without per-sample seeks")

    let releaseToken = scrub.begin(position: 100, duration: 1000)!
    assert(scrub.update(token: releaseToken, translationX: 320, velocityX: 0))
    assert(scrub.release(token: releaseToken) == 200)
    assert(scrub.proposal?.isPanning == false)
    assert(!scrub.update(token: releaseToken, translationX: 640, velocityX: 0), "Released drag ignores late movement")
    assert(scrub.commit() == TouchScrubSession.Commit(position: 200, requiresSeek: false),
           "Select/Play after release does not seek twice")
    let second = scrub.begin(position: 100, duration: 1000)!
    assert(scrub.update(token: second, translationX: 320, velocityX: 0))
    assert(scrub.release(token: second) == 200)
    let third = scrub.begin(position: 200, duration: 1000)!
    assert(scrub.proposal?.origin == 100, "Consecutive drags retain the original pause point")
    assert(scrub.update(token: third, translationX: 320, velocityX: 0))
    assert(scrub.release(token: third) == 300)
    assert(scrub.cancel() == 100 && scrub.proposal == nil)
    assert(scrub.cancel() == nil)
    print("PASS: release stays pending for confirmation, seeks once, consecutive drags and Back restore the paused origin")

    for interruption in ["phone relative seek", "phone absolute seek", "new item", "error", "teardown"] {
        let old = scrub.begin(position: 100, duration: 1000)!
        assert(scrub.update(token: old, translationX: 50, velocityX: 0))
        scrub.discard()
        scrub.click(by: TransportScrub.clickSkipSeconds)
        assert(scrub.proposal == nil, "A pending click cannot revive a discarded gesture")
        assert(!scrub.update(token: old, translationX: 200, velocityX: 2000), interruption)
        assert(scrub.release(token: old) == nil && scrub.cancel() == nil, interruption)
        let fresh = scrub.begin(position: 115, duration: 1000)!
        assert(fresh != old)
        assert(!scrub.update(token: old, translationX: 200, velocityX: 2000))
        assert(scrub.release(token: old) == nil)
        assert(scrub.proposal?.position == 115, "A late callback cannot override the phone's winning seek")
        scrub.discard()
    }
    var invalid = TouchScrubSession()
    assert(invalid.begin(position: .nan, duration: 1000) == nil)
    assert(invalid.begin(position: 100, duration: 0) == nil)
    print("PASS: phone seeks, item/error/teardown discard touch transactions and fence old pan callbacks")
}

private func runPlaybackStallTests() {
    for firstFrame in [false, true] {
        var d = PlaybackStallDetector()
        let timeout = firstFrame ? 45.0 : 30.0
        assert(!d.sample(now: 0, buffering: true, playbackRequested: true, hasFirstFrame: firstFrame, position: 0, bufferedAhead: 0))
        assert(!d.sample(now: timeout - 0.01, buffering: true, playbackRequested: true, hasFirstFrame: firstFrame, position: 0, bufferedAhead: 0))
        assert(d.sample(now: timeout, buffering: true, playbackRequested: true, hasFirstFrame: firstFrame, position: 0, bufferedAhead: 0))
        assert(!d.sample(now: timeout + 1, buffering: true, playbackRequested: true, hasFirstFrame: firstFrame, position: 0, bufferedAhead: 0))
    }
    for reason in ["position", "buffer", "pause", "seek", "playing"] {
        var d = PlaybackStallDetector()
        _ = d.sample(now: 0, buffering: true, playbackRequested: true, hasFirstFrame: false, position: 0, bufferedAhead: 0)
        let p = reason == "position" ? 1.0 : 0
        let b = reason == "buffer" ? 1.0 : 0
        assert(!d.sample(now: 29, buffering: reason != "playing", playbackRequested: reason != "pause", hasFirstFrame: false,
                         position: p, bufferedAhead: b, seeking: reason == "seek"))
        assert(!d.sample(now: 30, buffering: true, playbackRequested: true, hasFirstFrame: false, position: p, bufferedAhead: b))
        assert(!d.sample(now: 58.99, buffering: true, playbackRequested: true, hasFirstFrame: false, position: p, bufferedAhead: b))
        assert(d.sample(now: 60, buffering: true, playbackRequested: true, hasFirstFrame: false, position: p, bufferedAhead: b))
    }
    var session = PlaybackFailureSession()
    let attempt = session.attempt
    assert(session.presentStall(attempt: attempt))
    assert(session.sentence == "The video stopped loading")
    assert(!session.presentStall(attempt: attempt))
    assert(session.close(attempt: attempt))
    assert(!session.presentStall(attempt: attempt))
    print("PASS: stall startup/mid-play budgets, pause/seek/progress/buffer resets and failure fencing")
}

private func runMediaContractTests() {
    for ext in ["mp3", "m4a", "aac", "ogg", "oga", "opus", "wav", "flac", "weba"] {
        assert(MediaKind.resolve(explicit: nil, url: "https://example.com/a.\(ext.uppercased())?q=x#f", contentType: nil) == .audio)
    }
    for ext in ["jpg", "jpeg", "png", "webp", "avif", "gif", "bmp", "heic", "heif"] {
        assert(MediaKind.resolve(explicit: nil, url: "https://example.com/a.\(ext)", contentType: nil) == .image)
    }
    for ext in ["mp4", "m4v", "mkv", "webm", "avi", "mov", "wmv", "flv", "ts", "m2ts", "mpg", "mpeg", "unknown"] {
        assert(MediaKind.resolve(explicit: nil, url: "https://example.com/a.\(ext)", contentType: nil) == .video)
    }
    assert(MediaKind.resolve(explicit: " AUDIO ", url: "a.jpg", contentType: "video/mp4") == .audio)
    assert(MediaKind.resolve(explicit: "future", url: "a.mp3", contentType: " IMAGE/PNG; x=y") == .image)
    assert(MediaKind.resolve(explicit: nil, url: "opaque", contentType: "audio/mpeg") == .audio)
    assert(MediaKind.resolve(explicit: nil, url: "a.mp3", contentType: "video/mp4") == .video)
    assert(MediaKind.resolve(explicit: nil, url: "opaque", contentType: "application/vnd.apple.mpegurl") == .video)
    let status = MediaKind.image.enriching(["type": "status", "state": "paused", "position": 0, "duration": 0])
    let playlist: [String: Any] = ["type": "playlist_status", "items": [
        MediaKind.image.enriching(["index": 0, "itemId": "photo", "title": "Photo"]),
        MediaKind.audio.enriching(["index": 1, "itemId": "song", "title": "Song"]),
    ]]
    let statusJSON = try! JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: status)) as! [String: Any]
    let playlistJSON = try! JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: playlist)) as! [String: Any]
    assert(statusJSON["mediaKind"] as? String == "image")
    assert((playlistJSON["items"] as! [[String: Any]]).map { $0["mediaKind"] as! String } == ["image", "audio"])
    let media = PlayerMediaIdentity(playbackID: "queue-a", itemID: "photo")
    assert(media.matches(playbackID: "queue-a", itemID: "photo", active: true))
    assert(!media.matches(playbackID: "queue-a", itemID: "song", active: true))
    assert(!media.matches(playbackID: "queue-b", itemID: "photo", active: true))
    assert(!media.matches(playbackID: nil, itemID: nil, active: false))
    assert(!media.matches(playbackID: "queue-a", itemID: "photo", active: false))
    assert(!PlayerMediaIdentity(playbackID: nil, itemID: nil).matches(playbackID: nil, itemID: nil, active: true))
    let ids = QueueItemIDs.resolve(["sender-1", nil, " sender-2 "])!
    assert(ids[0] == "sender-1" && ids[2] == " sender-2 " && UUID(uuidString: ids[1]) != nil)
    assert(QueueItemIDs.resolve(["same", "same"]) == nil)
    assert(QueueItemIDs.resolve(["same"], existing: ["same"]) == nil)
    for invalid in ["", " \n\t", String(repeating: "x", count: 129), String(repeating: "😀", count: 65)] {
        assert(QueueItemIDs.resolve([nil, invalid]) == nil)
    }
    assert(QueueItemIDs.resolve([String(repeating: "x", count: 128)]) != nil)
    let queue = PlaylistStore()
    var supplied = Playbridge_PlayPayload()
    supplied.itemID = "sender-item"
    assert(queue.setPlaylist(items: [supplied, Playbridge_PlayPayload()], startIndex: 0))
    assert(queue.currentItemID == "sender-item" && queue.currentItem?.itemID == "sender-item")
    assert(UUID(uuidString: queue.itemIDs[1]) != nil && queue.items[1].itemID == queue.itemIDs[1])
    let before = queue.itemIDs
    let revision = queue.queueRevision
    let playback = queue.playbackID
    assert(!queue.setPlaylist(items: [supplied, supplied], startIndex: 0))
    assert(!queue.addToQueue(item: supplied))
    assert(!queue.addToQueue(items: [Playbridge_PlayPayload(), supplied]))
    assert(queue.itemIDs == before && queue.queueRevision == revision && queue.playbackID == playback)
    assert(queue.addToQueue(item: Playbridge_PlayPayload()))
    supplied.itemID = "sender-appended"
    assert(queue.addToQueue(items: [supplied]))
    assert(queue.itemIDs.last == "sender-appended")
    assert(queue.jumpTo(itemID: "sender-appended")?.itemID == "sender-appended")
    for invalid in ["", "  ", String(repeating: "x", count: 129)] {
        supplied.itemID = invalid
        assert(!queue.setPlaylist(items: [supplied], startIndex: 0))
        assert(!queue.addToQueue(item: supplied))
    }
    var subscriptions = ReceiverCapabilitySubscription<Int>()
    assert(subscriptions.subscribe(1, authorized: false) == nil && subscriptions.connections.isEmpty)
    let frame = subscriptions.subscribe(1, authorized: true)!
    let decoded = try! JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: frame)) as! [String: Any]
    assert(decoded["type"] as? String == "receiver_capabilities")
    assert(decoded["revision"] as? Int == 1 && decoded["revision"] as? String == nil)
    assert(decoded["capabilities"] is [String: Any])
    assert(subscriptions.subscribe(1, authorized: true) != nil && subscriptions.connections == [1])
    _ = subscriptions.subscribe(2, authorized: true)
    subscriptions.remove(1)
    assert(subscriptions.connections == [2])
    subscriptions.removeAll()
    assert(subscriptions.connections.isEmpty)
    assert(TvCapabilities.defaultFeatures.contains("receiver_capabilities_v1"))
    assert(TvCapabilities.defaultFeatures.contains("player_home_v1"))
    assert(TvCapabilities.defaultFeatures.contains("subtitle_style_v1"))
    assert(TvCapabilities.defaultFeatures.contains("subtitle_font_v1"))
    print("PASS: media resolver, media-kind reports, sender IDs/validation and per-socket numeric capabilities snapshot")
}

private func runImagePresentationTests() {
    var timer = ImagePresentationTimer(durationMs: 1000)
    timer.start(now: 0)
    assert(timer.isPlaying && !timer.isShown && timer.durationMs == 1000)
    assert(!timer.tick(now: 2) && timer.positionMs == 0)
    timer.shown(now: 2)
    assert(!timer.tick(now: 2.25) && timer.positionMs == 250)
    timer.setPlaying(false, now: 2.5)
    assert(timer.positionMs == 500 && !timer.isPlaying)
    assert(!timer.tick(now: 100) && timer.positionMs == 500)
    timer.setPlaying(true, now: 100)
    assert(!timer.tick(now: 100.25) && timer.positionMs == 750)
    assert(timer.tick(now: 100.5) && timer.positionMs == 1000 && !timer.isPlaying)
    assert(!timer.tick(now: 101), "Advance is emitted once")
    assert(!timer.setPlaying(true, now: 102) && !timer.isPlaying)
    for duration: Int64? in [nil, 0, -1, Int64.min] {
        var untimed = ImagePresentationTimer(durationMs: duration)
        untimed.start(now: 0)
        untimed.shown(now: 1)
        untimed.setPlaying(true, now: 2)
        assert(!untimed.tick(now: 1000) && !untimed.isPlaying)
        assert(untimed.positionMs == 0 && untimed.durationMs == 0)
        assert(untimed.status["state"] as? String == "paused")
    }
    assert(ImagePresentationTimer(durationMs: Int64.max).durationMs == 86_400_000)
    var fallback = ImagePresentationTimer(durationMs: 1000)
    fallback.start(now: 0)
    fallback.setPlaying(false, now: 1)
    assert(!fallback.tick(now: ImagePresentationTimer.loadTimeout) && fallback.isShown)
    assert(!fallback.tick(now: 100) && fallback.positionMs == 0)
    fallback.setPlaying(true, now: 100)
    assert(fallback.tick(now: 101))
    var pausedLoad = ImagePresentationTimer(durationMs: 1000)
    pausedLoad.start(now: 0)
    pausedLoad.setPlaying(false, now: 1)
    pausedLoad.shown(now: 2)
    assert(!pausedLoad.tick(now: 20) && pausedLoad.positionMs == 0)
    pausedLoad.setPlaying(true, now: 20)
    pausedLoad.shown(now: 20.5) // duplicate image load cannot reset the timer
    assert(pausedLoad.tick(now: 21))
    var atCommand = ImagePresentationTimer(durationMs: 1000)
    atCommand.start(now: 0)
    atCommand.shown(now: 0)
    assert(atCommand.setPlaying(false, now: 1), "A command at EOF must still advance")
    let settings = PlayerPlaybackReport.imageSettings(engine: "mpv")
    assert(PlayerPlaybackReport.isValidSnapshot(settings))
    for key in ["speedAvailable", "scalingAvailable", "subtitleOffsetAvailable", "isSeekable", "isLive", "engineAvailable", "loopAvailable"] {
        assert(settings[key] as? Bool == false)
    }
    func packet(_ type: UInt8, _ dx: Float, _ dy: Float) -> Data {
        var bytes: [UInt8] = [type]
        for value in [dx, dy] {
            let bits = value.bitPattern
            for shift in [24, 16, 8, 0] { bytes.append(UInt8((bits >> shift) & 255)) }
        }
        return Data(bytes)
    }
    for (index, event) in ImagePointer.events.enumerated() {
        assert(ImagePointer(packet: packet(UInt8(index), 1.25, -2.5)) == ImagePointer(event: event, dx: 1.25, dy: -2.5))
    }
    assert(ImagePointer(packet: packet(9, 0, 0)) == nil)
    assert(ImagePointer(packet: packet(0, .infinity, 0)) == nil)
    assert(ImagePointer(packet: packet(0, 0, .nan)) == nil)
    assert(ImagePointer(packet: Data(repeating: 0, count: 8)) == nil)
    assert(ImagePointer(packet: Data(repeating: 0, count: 10)) == nil)
    assert(ImagePointer(json: ["event": "reset"]) == ImagePointer(event: "reset", dx: 0, dy: 0))
    assert(ImagePointer(json: ["event": "zoom", "dx": 1.5, "dy": 0])?.dx == 1.5)
    assert(ImagePointer(json: ["event": "zoom", "dx": true, "dy": 0]) == nil)
    assert(ImagePointer(json: ["event": "zoom", "dx": Double.infinity, "dy": 0]) == nil)
    var transform = ImageTransform()
    func apply(_ event: String, _ x: Double, _ y: Double = 0) {
        transform.apply(ImagePointer(event: event, dx: x, dy: y)!, width: 1000, height: 500)
    }
    apply("move", 100, 100)
    assert(transform.x == 0 && transform.y == 0)
    apply("zoom", 2)
    apply("move", 99999, -99999)
    assert(transform.scale == 2 && transform.x == 500 && transform.y == -250)
    apply("reset", 0)
    apply("transform_anchor", 1, 0.5)
    apply("zoom", 2)
    assert(transform.x == -500 && transform.y == 0)
    apply("rotate", 90)
    assert(abs(transform.x - 500) < 0.001 && abs(transform.y + 1000) < 0.001)
    apply("transform_anchor", -1, -1)
    let x = transform.x, y = transform.y
    apply("rotate", 400)
    assert(transform.x == x && transform.y == y && transform.rotation == 180)
    for _ in 0..<10 { apply("zoom", 99) }
    assert(transform.scale == 8)
    for _ in 0..<10 { apply("zoom", 0.01) }
    assert(transform.scale == 1 && transform.x == 0 && transform.y == 0)
    apply("reset", 0)
    assert(transform.rotation == 0)
    let source = URL(string: "https://example.com/image.jpg")!
    let other = URL(string: "https://other.example/image.jpg")!
    let fields = ["X-Image-Context": "synthetic"]
    assert(MediaImageRequest.request(url: source, headerOrigin: source, headers: fields)?.value(forHTTPHeaderField: "X-Image-Context") == "synthetic")
    assert(MediaImageRequest.request(url: other, headerOrigin: source, headers: fields)?.allHTTPHeaderFields?.isEmpty != false)
    assert(MediaImageRequest.request(url: URL(string: "http://example.com/image.jpg")!, headerOrigin: source, headers: fields)?.value(forHTTPHeaderField: "X-Image-Context") == nil)
    assert(MediaImageRequest.request(url: URL(string: "file:///image.jpg")!, headerOrigin: source, headers: [:]) == nil)
    assert(MediaImageRequest.request(url: source, headerOrigin: source, headers: fields, detectedBy: "page_cast") == nil)
    assert(MediaImageRequest.request(url: source, headerOrigin: source, headers: fields, detectedBy: "linked_page", allowedPrivateOrigins: ["https://example.com"]) == nil)
    assert(MediaImageRequest.request(url: source, headerOrigin: source, headers: fields, allowedPrivateOrigins: ["https://example.com/path"]) == nil)
    print("PASS: image timer load/pause/resume/EOF/fallback/clamp, settings, JSON/binary pointers, transforms and origin-scoped image requests")
}

private func runMusicPresentationTests() {
    func metadata(title: String? = "Track", metadataTitle: String? = "Metadata track",
                  artwork: String? = "https://example.com/art.jpg", poster: String? = "https://example.com/poster.png",
                  backdrop: String? = "https://example.com/backdrop.webp") -> MusicPresentationMetadata {
        MusicPresentationMetadata(title: title, metadataTitle: metadataTitle, artist: "Artist", album: "Album",
                                  artworkURL: artwork, posterURL: poster, backdropURL: backdrop)
    }
    let music = metadata()
    assert(music.title == "Track" && music.artist == "Artist" && music.album == "Album")
    assert(music.artworkURLs.map(\.lastPathComponent) == ["art.jpg", "poster.png", "backdrop.webp"])
    assert(metadata(title: " ").title == "Metadata track")
    assert(metadata(title: nil, metadataTitle: nil).title == "Music")
    assert(metadata(artwork: nil).artworkURLs.first?.lastPathComponent == "poster.png")
    assert(metadata(artwork: " ", poster: nil).artworkURLs.first?.lastPathComponent == "backdrop.webp")
    assert(metadata(artwork: nil, poster: nil, backdrop: nil).artworkURLs.isEmpty)
    assert(metadata(artwork: "file:///art.jpg").artworkURLs.first?.lastPathComponent == "poster.png")
    assert(TvCapabilities.mediaKinds == ["video", "audio", "image"])
    print("PASS: music metadata/title, artwork precedence/fallback/placeholder and all three advertised media kinds")
}

private func runAppFocusTests() {
    assert(AppRemoteInputGate.allows(foreground: true, hasPlayer: false, pairingPending: false))
    for foreground in [false, true] {
        for player in [false, true] {
            assert(!AppRemoteInputGate.allows(foreground: foreground, hasPlayer: player, pairingPending: true), "Paired phones cannot act on pairing approval or denial")
        }
    }
    assert(!AppRemoteInputGate.allows(foreground: false, hasPlayer: false, pairingPending: false))
    assert(!AppRemoteInputGate.allows(foreground: true, hasPlayer: true, pairingPending: false))
    let source = CGRect(x: 100, y: 100, width: 50, height: 50)
    func target(_ id: Int, _ x: Double, _ y: Double, _ width: Double = 50, _ height: Double = 50) -> AppFocusTarget {
        AppFocusTarget(id: id, rect: CGRect(x: x, y: y, width: width, height: height))
    }
    let around = [target(1, 100, 0), target(2, 100, 200), target(3, 0, 100), target(4, 200, 100)]
    for (direction, expected): (AppFocusDirection, Int) in [(.up, 1), (.down, 2), (.left, 3), (.right, 4)] {
        assert(AppFocusGeometry.nearest(from: source, direction: direction, targets: around) == expected)
    }
    assert(AppFocusGeometry.nearest(from: source, direction: .right, targets: [target(1, 151, 151), target(2, 400, 100)]) == 2, "Beam wins over a closer diagonal")
    assert(AppFocusGeometry.nearest(from: source, direction: .right, targets: [target(1, 300, 100), target(2, 200, 100)]) == 2)
    assert(AppFocusGeometry.nearest(from: source, direction: .right, targets: [target(1, 200, 160), target(2, 200, 210)]) == 1)
    assert(AppFocusGeometry.nearest(from: source, direction: .right, targets: [target(9, 200, 100), target(2, 200, 100)]) == 2, "Ties have stable identity ordering")
    assert(AppFocusGeometry.nearest(from: source, direction: .right, targets: []) == nil)
    assert(AppFocusGeometry.nearest(from: source, direction: .right, targets: [target(1, 0, 100), target(2, 100, 100)]) == nil)
    assert(AppFocusGeometry.nearest(from: source, direction: .up, targets: [target(1, 100, 150)]) == nil)
    assert(AppFocusGeometry.nearest(from: .null, direction: .right, targets: around) == nil)
    assert(AppFocusGeometry.nearest(from: source, direction: .right, targets: [target(1, .nan, 100), target(2, 200, 100, 0)]) == nil)
    assert(AppFocusGeometry.nearest(from: source, direction: .right, targets: [target(1, 140, 110, 50, 50)]) == 1, "Partially overlapping forward targets remain eligible")
    let ids = (1...5).map { AppFocusID(UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))!) }
    let frames = Dictionary(uniqueKeysWithValues: ids.enumerated().map { index, id in
        (id, CGRect(x: index == 4 ? 550.0 : 120.0, y: CGFloat(index == 4 ? 243 : 243 + index * 100), width: 320.0, height: 71.5))
    })
    var root = AppFocusModel(focused: ids[0])
    assert(root.move(.down, frames: frames) == ids[1])
    assert(root.move(.down, frames: frames) == ids[2], "Consecutive commands advance the requested SwiftUI ID")
    assert(root.move(.up, frames: frames) == ids[1])
    root.focused = ids[0] // A physical focus change becomes the next command's source.
    assert(root.move(.right, frames: frames) == ids[4])
    assert(root.move(.left, frames: frames) == ids[0])
    assert(root.move(.up, frames: frames) == nil && root.focused == ids[0])
    assert(root.activation(registered: Set(ids)) == ids[0])
    assert(root.activation(registered: [ids[4]]) == nil, "OK never activates a different/removed control")
    var confirmation = AppFocusModel(focused: ids[3]) // Cancel's explicit initial FocusState ID.
    assert(confirmation.activation(registered: [ids[3], ids[4]]) == ids[3])
    assert(confirmation.move(.right, frames: [ids[3]: source, ids[4]: CGRect(x: 200, y: 100, width: 50, height: 50)]) == ids[4])
    assert(root.focused == ids[0], "A modal's independent FocusState never changes the root")
    var unfocused = AppFocusModel()
    assert(unfocused.activation(registered: Set(ids)) == nil)
    assert(unfocused.move(.down, frames: frames) == ids[0])
    assert(unfocused.move(.down, frames: [:]) == nil)
    var invalid = AppFocusModel()
    assert(invalid.move(.right, frames: [ids[0]: .null]) == nil)
    var stack = AppFocusScopeStack()
    let rootScope = UUID(), sheet = UUID(), textScope = UUID()
    stack.register(rootScope); stack.register(sheet); stack.register(textScope); stack.register(sheet)
    assert(stack.active(eligible: [rootScope, sheet, textScope]) == textScope)
    assert(stack.active(eligible: [sheet]) == sheet, "Full-screen cover uses its own owner when the root leaves its window")
    stack.remove(textScope)
    assert(stack.active(eligible: [rootScope, sheet]) == sheet)
    stack.remove(sheet)
    assert(stack.active(eligible: [rootScope]) == rootScope)
    assert(stack.active(eligible: []) == nil)
    print("PASS: app directional geometry, SwiftUI focus IDs, rapid moves, direct OK, Cancel-first modal isolation, scope restoration and input gates")
    pageMediaRoutingChecks()
    runPlayerKeyMapTests()
    runPhoneConfirmationTests()
    runBookmarkTests()
    runCarryOverPhase5Tests()
    runPhase5PureLogicTests()
    runPhase6PureLogicTests()
    runDevice1FocusAndHomeTests()
    runDevice4WatchTogetherReplacementTests()
    runDevice5WatchTogetherPolicyTests()
    runDevice5eWatchTogetherStaleStatusAndGoLiveTests()
    runDevice6FocusAndHomeTests()
    runDevice7SubtitleStyleAndFontTests()
    runDevice8MPVRecoveryAndFontValidationTests()
}

// MARK: - Page-controlled media routing

private final class FakeGrant: PageMediaGrant, @unchecked Sendable {
    let url: URL
    private let onRelease: () -> Void
    init(url: URL, onRelease: @escaping () -> Void) { self.url = url; self.onRelease = onRelease }
    deinit { onRelease() }
}

private final class FakeProxy: PageMediaProxying, @unchecked Sendable {
    struct Registration: Equatable {
        let url: String
        let headers: [String: String]
        let contentType: String?
        let origins: [String]
    }
    private let lock = NSLock()
    private var _registrations: [Registration] = []
    private var _revoked = 0
    private var _starts = 0
    var startError: PageMediaError?
    /// Registrations for these URLs are refused.
    var refused = Set<String>()
    var registrations: [Registration] { lock.withLock { _registrations } }
    var revoked: Int { lock.withLock { _revoked } }
    var starts: Int { lock.withLock { _starts } }

    func start() async throws {
        lock.withLock { _starts += 1 }
        if let startError { throw startError }
    }

    func register(url: String, headers: [String: String], contentType: String?,
                  allowedPrivateOrigins: [String]) async throws -> any PageMediaGrant {
        if let startError { throw startError }
        if refused.contains(url) { throw PageMediaError.refused }
        let index = lock.withLock { () -> Int in
            _registrations.append(Registration(url: url, headers: headers, contentType: contentType,
                                               origins: allowedPrivateOrigins))
            return _registrations.count
        }
        // A suspension point lets concurrent callers overlap.
        try await Task.sleep(nanoseconds: 1_000_000)
        return FakeGrant(url: URL(string: "http://127.0.0.1:41000/media/\(index)")!) { [self] in
            lock.withLock { _revoked += 1 }
        }
    }
}

private func blocking<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) -> Result<T, Error> {
    let done = DispatchSemaphore(value: 0)
    let box = ResultBox<T>()
    Task.detached {
        do { box.set(.success(try await body())) } catch { box.set(.failure(error)) }
        done.signal()
    }
    done.wait()
    return box.value!
}

private final class ResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<T, Error>?
    func set(_ value: Result<T, Error>) { lock.withLock { stored = value } }
    var value: Result<T, Error>? { lock.withLock { stored } }
}

private func pageMediaRoutingChecks() {
    func source(_ detectedBy: String, url: String = "https://example.com/video.m3u8",
                headers: [String: String] = [:], subtitles: [String] = [],
                origins: [String] = []) -> PageMediaSource {
        PageMediaSource(detectedBy: detectedBy, url: url, headers: headers, contentType: "application/vnd.apple.mpegurl",
                        subtitles: subtitles, allowedPrivateOrigins: origins)
    }
    let original = URL(string: "https://example.com/video.m3u8")!

    // Cast-sheet media keeps playing directly and never touches the proxy.
    for detected in ["", "cast_sheet", "dlna", "browser"] {
        let proxy = FakeProxy()
        let router = PageMediaRouter(proxy: proxy)
        let item = source(detected, headers: ["Authorization": "Bearer synthetic"], subtitles: ["https://example.com/en.vtt"])
        assert(!item.isPageControlled)
        guard case .direct = router.state(for: item) else { fatalError("cast-sheet state") }
        let media = try! blocking { try await router.route(item) }.get()
        assert(!media.isProxied && media.url == original && media.subtitles == [ItemSubtitle(url: "https://example.com/en.vtt")])
        let playable = router.state(for: item).playable(url: original, headers: ["Authorization": "Bearer synthetic"],
                                                        subtitles: [ItemSubtitle(url: "https://example.com/en.vtt")])
        assert(playable?.url == original && playable?.headers?["Authorization"] == "Bearer synthetic")
        assert((try? blocking { try await router.preflight(item) }.get()) != nil && proxy.starts == 0)
        let late = try! blocking { try await router.lateSubtitle(url: "http://192.0.2.9/en.vtt", headers: [:], for: item) }.get()
        assert(late.absoluteString == "http://192.0.2.9/en.vtt" && proxy.registrations.isEmpty, "cast-sheet subtitles stay direct")
        // Without a proxy library cast-sheet media still plays.
        assert(PageMediaRouter(proxy: nil).state(for: item).playable(url: original, headers: nil, subtitles: nil)?.url == original)
        assert((try? blocking { try await PageMediaRouter(proxy: nil).preflight(item) }.get()) != nil)
    }

    // Page items are registered with their origins and headers, and players get the proxy URL.
    for detected in ["page_cast", "linked_page"] {
        let proxy = FakeProxy()
        proxy.refused = ["https://example.com/bad.vtt"]
        let router = PageMediaRouter(proxy: proxy)
        let item = source(detected,
                          headers: ["Authorization": "Bearer synthetic", "Cookie": "a=b", "X-Custom": "dropped",
                                    "user-agent": "Synthetic/1.0", "Referer": "https://example.com/"],
                          subtitles: ["https://example.com/en.vtt", "file:///private/var/secret.vtt",
                                      "https://example.com/bad.vtt", "http://192.168.1.20:8080/fr.vtt"],
                          origins: ["http://192.168.1.20:8080"])
        assert(item.isPageControlled)
        guard case .pending = router.state(for: item) else { fatalError("unrouted page item must be pending") }
        assert(router.state(for: item).playable(url: original, headers: nil, subtitles: nil) == nil,
               "A page item is never handed its original URL before it is routed")
        let media = try! blocking { try await router.route(item) }.get()
        assert(media.isProxied && media.url.host == "127.0.0.1" && media.headers == nil)
        let first = proxy.registrations[0]
        assert(first.url == item.url && first.contentType == "application/vnd.apple.mpegurl")
        assert(first.origins == ["http://192.168.1.20:8080"])
        assert(first.headers["Authorization"] == "Bearer synthetic" && first.headers["Cookie"] == "a=b")
        assert(first.headers["X-Custom"] == nil && first.headers["user-agent"] == "Synthetic/1.0")
        // Subtitles: the refused one and the file URL are dropped; none carry credentials.
        assert(media.subtitles.count == 2 && media.subtitles.allSatisfy { $0.url.hasPrefix("http://127.0.0.1:") && $0.headers == nil })
        let subtitleRegistrations = proxy.registrations.dropFirst()
        assert(subtitleRegistrations.map(\.url) == ["https://example.com/en.vtt", "http://192.168.1.20:8080/fr.vtt"])
        assert(subtitleRegistrations.allSatisfy { $0.headers["Authorization"] == nil && $0.headers["Cookie"] == nil })
        assert(subtitleRegistrations.allSatisfy { $0.origins == ["http://192.168.1.20:8080"] })
        assert(subtitleRegistrations.contains { $0.headers["user-agent"] == "Synthetic/1.0" })
        let playable = router.state(for: item).playable(url: original, headers: item.headers, subtitles: item.allSubtitles)
        assert(playable?.url == media.url && playable?.headers == nil && playable?.subtitles?.count == 2)
        // The same item routes once, even for concurrent callers.
        let before = proxy.registrations.count
        _ = blocking { try await router.route(item) }
        assert(proxy.registrations.count == before)
    }
    // Subtitle resources: a page item registers each with its own (filtered) headers and keeps
    // its label; a URL sent both ways is registered once, with the resource's details.
    let resourceProxy = FakeProxy()
    resourceProxy.refused = ["https://example.com/refused.vtt"]
    let resourceRouter = PageMediaRouter(proxy: resourceProxy)
    var withResources = source("page_cast", headers: ["Cookie": "media=1"],
                               subtitles: ["https://example.com/en.vtt"])
    withResources.subtitleResources = [
        ItemSubtitle(url: "https://example.com/en.vtt", headers: ["Referer": "https://example.com/", "X-Custom": "dropped"],
                     label: "English"),
        ItemSubtitle(url: "https://subs.example.net/fr.vtt", headers: ["Cookie": "subs=1"], label: "Français"),
        ItemSubtitle(url: "https://example.com/refused.vtt", headers: [:], label: "Refused"),
    ]
    let routedResources = try! blocking { try await resourceRouter.route(withResources) }.get()
    let resourceRegistrations = Array(resourceProxy.registrations.dropFirst())
    assert(resourceRegistrations.map(\.url) == ["https://example.com/en.vtt", "https://subs.example.net/fr.vtt"])
    assert(resourceRegistrations[0].headers == ["Referer": "https://example.com/"])
    assert(resourceRegistrations[1].headers == ["Cookie": "subs=1"], "a resource sends its own headers, not the media's")
    assert(routedResources.subtitles.map(\.label) == ["English", "Français"])
    assert(routedResources.subtitles.allSatisfy { $0.url.hasPrefix("http://127.0.0.1:") && $0.headers == nil })
    // Cast-sheet items keep resources direct, with their headers and labels.
    var castSheetResources = withResources
    castSheetResources.detectedBy = "cast_sheet"
    let direct = try! blocking { try await PageMediaRouter(proxy: FakeProxy()).route(castSheetResources) }.get()
    assert(direct.subtitles.map(\.url) == ["https://example.com/en.vtt", "https://subs.example.net/fr.vtt",
                                           "https://example.com/refused.vtt"])
    assert(direct.subtitles[1].headers == ["Cookie": "subs=1"] && direct.subtitles[0].label == "English")
    let labelled = ExternalSubtitleCatalog(subtitles: direct.subtitles + [ItemSubtitle(url: "https://example.com/plain.vtt")])
    assert(labelled.options.map(\.name) == ["English", "Français", "Refused", "External subtitle 4"])
    assert(labelled.options[1].headers == ["Cookie": "subs=1"] && labelled.options[3].headers == nil)

    let concurrent = FakeProxy()
    let concurrentRouter = PageMediaRouter(proxy: concurrent)
    let racing = source("page_cast")
    _ = blocking {
        async let one = concurrentRouter.route(racing)
        async let two = concurrentRouter.route(racing)
        _ = try await (one, two)
        return true
    }
    assert(concurrent.registrations.count == 1, "Concurrent routes share one registration")

    // Refusal: no proxy, a proxy that cannot start, or a refused registration never plays directly.
    let page = source("page_cast")
    let missing = PageMediaRouter(proxy: nil)
    assert(blocking { try await missing.route(page) }.error as? PageMediaError == .unavailable)
    assert(blocking { try await missing.preflight(page) }.error as? PageMediaError == .unavailable)
    guard case .failed = missing.state(for: page) else { fatalError("failed route must stay failed") }
    assert(missing.state(for: page).playable(url: original, headers: nil, subtitles: nil) == nil)
    let broken = FakeProxy()
    broken.startError = .unavailable
    let brokenRouter = PageMediaRouter(proxy: broken)
    assert(blocking { try await brokenRouter.preflight(page) }.error as? PageMediaError == .unavailable)
    assert(blocking { try await brokenRouter.route(page) }.error as? PageMediaError == .unavailable)
    assert(brokenRouter.state(for: page).playable(url: original, headers: nil, subtitles: nil) == nil)
    let refusing = FakeProxy()
    refusing.refused = [page.url]
    let refusingRouter = PageMediaRouter(proxy: refusing)
    assert(blocking { try await refusingRouter.route(page) }.error as? PageMediaError == .refused)
    assert(refusingRouter.state(for: page).playable(url: original, headers: nil, subtitles: nil) == nil)
    for bad in ["file:///private/var/media.mp4", "ftp://example.com/a.mp4", "http://user:pass@example.com/a.mp4", "not a url"] {
        let item = source("linked_page", url: bad)
        assert(blocking { try await PageMediaRouter(proxy: FakeProxy()).route(item) }.error as? PageMediaError == .refused, bad)
        assert(blocking { try await PageMediaRouter(proxy: FakeProxy()).preflight(item) }.error as? PageMediaError == .refused, bad)
    }
    let tooMany = source("page_cast", origins: (0..<17).map { "http://192.168.1.\($0 + 1):8080" })
    assert(blocking { try await PageMediaRouter(proxy: FakeProxy()).preflight(tooMany) }.error as? PageMediaError == .refused)

    // queue_add: page items must be routable up front, then register when they come up.
    let queueProxy = FakeProxy()
    let queueRouter = PageMediaRouter(proxy: queueProxy)
    let queued = source("page_cast", url: "https://example.com/episode-2.m3u8")
    assert((try? blocking { try await queueRouter.preflight(queued) }.get()) != nil && queueProxy.starts == 1)
    assert(queueProxy.registrations.isEmpty, "queue_add preflight must not register")
    // playlist_jump and auto-advance reach the player only through state(for:).
    guard case .pending = queueRouter.state(for: queued) else { fatalError("queued page item must wait for registration") }
    assert(queueRouter.state(for: queued).playable(url: URL(string: queued.url)!, headers: nil, subtitles: nil) == nil)
    _ = blocking { try await queueRouter.route(queued) }
    guard case .ready = queueRouter.state(for: queued) else { fatalError("routed queue item") }

    // Late subtitles on page playback go through the proxy under the item's origins plus their own.
    let lateProxy = FakeProxy()
    let lateRouter = PageMediaRouter(proxy: lateProxy)
    let playing = source("page_cast", origins: ["http://10.0.0.5:8096"])
    let late = try! blocking {
        try await lateRouter.lateSubtitle(url: "http://10.0.0.5:8096/s.vtt",
                                          headers: ["Authorization": "Bearer synthetic", "X-Other": "dropped"], for: playing)
    }.get()
    assert(late.host == "127.0.0.1" && late.scheme == "http")
    assert(lateProxy.registrations == [FakeProxy.Registration(
        url: "http://10.0.0.5:8096/s.vtt", headers: ["Authorization": "Bearer synthetic"],
        contentType: nil, origins: ["http://10.0.0.5:8096"])])
    // A file the viewer picks on the phone is served from the phone's LAN origin: that origin is
    // approved for this subtitle only, still through the proxy.
    let phoneFile = try! blocking {
        try await lateRouter.lateSubtitle(url: "http://192.168.1.30:43210/subtitle/file.srt#file.srt",
                                          headers: [:], for: playing)
    }.get()
    assert(phoneFile.host == "127.0.0.1")
    assert(lateProxy.registrations.last?.origins == ["http://10.0.0.5:8096", "http://192.168.1.30:43210"])
    assert(PageMediaPolicy.withUserChosenOrigin([], subtitle: "https://example.com:443/s.vtt") == ["https://example.com"])
    assert(PageMediaPolicy.withUserChosenOrigin([], subtitle: "http://[fd00::1]:8080/s.vtt") == ["http://[fd00::1]:8080"])
    assert(blocking { try await lateRouter.lateSubtitle(url: "file:///private/var/s.vtt", headers: [:], for: playing) }.error as? PageMediaError == .refused)
    assert(blocking { try await missing.lateSubtitle(url: "https://example.com/s.vtt", headers: [:], for: page) }.error as? PageMediaError == .unavailable)
    assert(blocking { try await brokenRouter.lateSubtitle(url: "https://example.com/s.vtt", headers: [:], for: page) }.error as? PageMediaError == .unavailable)

    // Registrations follow the queue: pruned or released items are revoked and unplayable again.
    let lifetime = FakeProxy()
    let lifetimeRouter = PageMediaRouter(proxy: lifetime)
    let keep = source("page_cast", url: "https://example.com/keep.m3u8")
    let drop = source("page_cast", url: "https://example.com/drop.m3u8")
    _ = blocking { try await lifetimeRouter.route(keep) }
    _ = blocking { try await lifetimeRouter.route(drop) }
    assert(lifetimeRouter.hasRegistrations && lifetime.revoked == 0)
    lifetimeRouter.retain(only: [keep])
    assert(lifetime.revoked == 1)
    guard case .pending = lifetimeRouter.state(for: drop) else { fatalError("pruned item") }
    guard case .ready = lifetimeRouter.state(for: keep) else { fatalError("kept item") }
    lifetimeRouter.releaseAll()
    assert(lifetime.revoked == 2 && !lifetimeRouter.hasRegistrations)

    // Headers: only the proxy's page-header set, never credentials toward subtitle hosts.
    assert(PageMediaPolicy.proxyHeaders(["authorization": "a", "Authorization": "b"]).count == 1, "case-duplicates collapse")
    assert(PageMediaPolicy.proxyHeaders(["Cookie": "a\r\nX-Evil: 1"]).isEmpty)
    assert(PageMediaPolicy.subtitleContextHeaders(["Authorization": "a", "Cookie": "b", "Origin": "https://example.com", "Accept-Language": "en"]).keys.sorted() == ["Accept-Language", "Origin"])

    // Images: a page-controlled image loads only from the proxy's loopback listener.
    let proxied = URL(string: "http://127.0.0.1:41000/media/1")!
    let remote = URL(string: "https://example.com/poster.jpg")!
    for detected in ["page_cast", "linked_page"] {
        assert(MediaImageRequest.request(url: remote, headerOrigin: remote, headers: [:], detectedBy: detected, viaProxy: true) == nil)
        assert(MediaImageRequest.request(url: proxied, headerOrigin: proxied, headers: [:], detectedBy: detected) == nil)
        let request = MediaImageRequest.request(url: proxied, headerOrigin: proxied, headers: ["Authorization": "Bearer synthetic"],
                                                detectedBy: detected, viaProxy: true)
        assert(request?.url == proxied && request?.value(forHTTPHeaderField: "Authorization") == nil)
        assert(MediaImageRequest.request(url: URL(string: "http://localhost:41000/media/1")!, headerOrigin: proxied, headers: [:],
                                         detectedBy: detected, viaProxy: true) == nil)
    }
    print("PASS: page media routing, cast-sheet passthrough, fail-closed refusal, queue preflight, late subtitles, registration lifetime and proxied images")
}

private extension Result {
    var error: Error? { if case .failure(let error) = self { return error } else { return nil } }
}

private func runPlayerKeyMapTests() {
    // Timing constants
    assert(PlayerKeyMap.autoHideDelaySeconds(fullControls: false) == 3.0)
    assert(PlayerKeyMap.autoHideDelaySeconds(fullControls: true) == 8.0)
    assert(PlayerKeyMap.scrubCommitDelaySeconds == 0.4)
    assert(PlayerKeyMap.backConfirmWindowSeconds == 3.0)
    assert(PlayerKeyMap.seekStepSeconds(repeatCount: 0) == 10.0)
    assert(PlayerKeyMap.seekStepSeconds(repeatCount: 10) == 10.0)
    assert(PlayerKeyMap.seekStepSeconds(repeatCount: 11) == 50.0)

    // Nothing visible (bare video)
    assert(PlayerKeyMap.resolve(key: .ok, context: PlayerKeyContext(surface: .nothing)) == .pauseAndOpenControls)
    assert(PlayerKeyMap.resolve(key: .left, context: PlayerKeyContext(surface: .nothing)) == .seek(deltaSeconds: -10))
    assert(PlayerKeyMap.resolve(key: .right, context: PlayerKeyContext(surface: .nothing)) == .seek(deltaSeconds: 10))
    assert(PlayerKeyMap.resolve(key: .left, context: PlayerKeyContext(surface: .nothing, repeatCount: 11)) == .seek(deltaSeconds: -50))
    assert(PlayerKeyMap.resolve(key: .right, context: PlayerKeyContext(surface: .nothing, repeatCount: 11)) == .seek(deltaSeconds: 50))
    assert(PlayerKeyMap.resolve(key: .up, context: PlayerKeyContext(surface: .nothing)) == .openControls)
    assert(PlayerKeyMap.resolve(key: .down, context: PlayerKeyContext(surface: .nothing)) == .openControls)
    assert(PlayerKeyMap.resolve(key: .back, context: PlayerKeyContext(surface: .nothing, backArmed: false, confirmBack: true)) == .armBack)
    assert(PlayerKeyMap.resolve(key: .back, context: PlayerKeyContext(surface: .nothing, backArmed: true, confirmBack: true)) == .exitPlayer)
    assert(PlayerKeyMap.resolve(key: .back, context: PlayerKeyContext(surface: .nothing, backArmed: false, confirmBack: false)) == .exitPlayer)
    assert(PlayerKeyMap.resolve(key: .playPause, context: PlayerKeyContext(surface: .nothing)) == .transport(command: "toggle", quiet: true))
    assert(PlayerKeyMap.resolve(key: .play, context: PlayerKeyContext(surface: .nothing)) == .transport(command: "play", quiet: true))
    assert(PlayerKeyMap.resolve(key: .pause, context: PlayerKeyContext(surface: .nothing)) == .transport(command: "pause", quiet: true))

    // Image / Photo navigation on bare surface
    assert(PlayerKeyMap.resolve(key: .left, context: PlayerKeyContext(surface: .nothing, isImage: true)) == .stepItem(delta: -1))
    assert(PlayerKeyMap.resolve(key: .right, context: PlayerKeyContext(surface: .nothing, isImage: true)) == .stepItem(delta: 1))

    // Seek strip (Tier 1)
    assert(PlayerKeyMap.resolve(key: .ok, context: PlayerKeyContext(surface: .seekBar)) == .pauseAndOpenControls)
    assert(PlayerKeyMap.resolve(key: .left, context: PlayerKeyContext(surface: .seekBar)) == .seek(deltaSeconds: -10))
    assert(PlayerKeyMap.resolve(key: .right, context: PlayerKeyContext(surface: .seekBar)) == .seek(deltaSeconds: 10))
    assert(PlayerKeyMap.resolve(key: .up, context: PlayerKeyContext(surface: .seekBar)) == .openControls)
    assert(PlayerKeyMap.resolve(key: .down, context: PlayerKeyContext(surface: .seekBar)) == .openControls)
    assert(PlayerKeyMap.resolve(key: .back, context: PlayerKeyContext(surface: .seekBar)) == .hideSeekBar)
    assert(PlayerKeyMap.resolve(key: .playPause, context: PlayerKeyContext(surface: .seekBar)) == .transport(command: "toggle", quiet: true))

    // Full controls (Tier 2)
    assert(PlayerKeyMap.resolve(key: .ok, context: PlayerKeyContext(surface: .controls)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .left, context: PlayerKeyContext(surface: .controls)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .right, context: PlayerKeyContext(surface: .controls)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .up, context: PlayerKeyContext(surface: .controls)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .down, context: PlayerKeyContext(surface: .controls)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .back, context: PlayerKeyContext(surface: .controls)) == .hideControls)
    assert(PlayerKeyMap.resolve(key: .playPause, context: PlayerKeyContext(surface: .controls)) == .transport(command: "toggle", quiet: false))

    // Side panel
    assert(PlayerKeyMap.resolve(key: .ok, context: PlayerKeyContext(surface: .panel)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .left, context: PlayerKeyContext(surface: .panel, repeatCount: 0)) == .closePanel)
    assert(PlayerKeyMap.resolve(key: .left, context: PlayerKeyContext(surface: .panel, repeatCount: 1)) == .ignore)
    assert(PlayerKeyMap.resolve(key: .right, context: PlayerKeyContext(surface: .panel)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .up, context: PlayerKeyContext(surface: .panel)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .down, context: PlayerKeyContext(surface: .panel)) == .passThrough)
    assert(PlayerKeyMap.resolve(key: .back, context: PlayerKeyContext(surface: .panel)) == .closePanel)
    assert(PlayerKeyMap.resolve(key: .playPause, context: PlayerKeyContext(surface: .panel)) == .transport(command: "toggle", quiet: false))

    print("PASS: PlayerKeyMap remote table, auto-hide timings (3 s / 8 s), hold-seek speed-up and two-press Back")
}

private func runPhoneConfirmationTests() {
    assert(PhoneConfirmationTiming.durationSeconds == 3.0)
    assert(PhoneConfirmations.phoneLabel(nil) == "your phone")
    assert(PhoneConfirmations.phoneLabel("   ") == "your phone")
    assert(PhoneConfirmations.phoneLabel("Atul's iPhone") == "Atul's iPhone")

    assert(PhoneConfirmations.pausedFromText(nil) == "Paused from your phone")
    assert(PhoneConfirmations.pausedFromText("Atul's iPhone") == "Paused from Atul's iPhone")
    assert(PhoneConfirmations.seekingText(nil) == "Your phone is seeking")
    assert(PhoneConfirmations.seekingText("Atul's iPhone") == "Atul's iPhone is seeking")
    assert(PhoneConfirmations.changedFromText(nil) == "Changed from your phone")
    assert(PhoneConfirmations.changedFromText("Atul's iPhone") == "Changed from Atul's iPhone")
    assert(PhoneConfirmations.castOriginText(nil) == nil)
    assert(PhoneConfirmations.castOriginText("Atul's iPhone") == "From Atul's iPhone")

    assert(PhoneConfirmations.phoneSeekCaption(name: "Pixel 9", timelineCaption: nil) == "Pixel 9 is seeking")
    assert(PhoneConfirmations.phoneSeekCaption(name: "Pixel 9", timelineCaption: "Middle Act") == "Pixel 9 is seeking · Middle Act")
    assert(PhoneConfirmations.phoneSeekCaption(name: nil, timelineCaption: "Intro") == "Your phone is seeking · Intro")

    assert(PhoneConfirmations.subtitleChangeTitle(trackName: nil, off: true) == "Subtitles: Off")
    assert(PhoneConfirmations.subtitleChangeTitle(trackName: "English", off: false) == "Subtitles: English")
    assert(PhoneConfirmations.audioChangeTitle(trackName: "Japanese") == "Audio: Japanese")
    assert(PhoneConfirmations.speedChangeTitle(1.25) == "Speed: 1.25×")
    assert(PhoneConfirmations.speedChangeTitle(1.0) == "Speed: Normal")
    assert(PhoneConfirmations.subtitleOffsetTitle(offsetMs: 0) == "Subtitles in sync")
    assert(PhoneConfirmations.subtitleOffsetTitle(offsetMs: 250) == "Subtitles 0.25 s later")
    assert(PhoneConfirmations.subtitleOffsetTitle(offsetMs: -150) == "Subtitles 0.15 s earlier")
    assert(PhoneConfirmations.queueAddedTitle(itemTitle: "Episode 2") == "Added to queue: Episode 2")
    assert(PhoneConfirmations.queueNextTitle(itemTitle: "Episode 2") == "Playing next: Episode 2")
    assert(PhoneConfirmations.queuePositionTitle(itemTitle: "Episode 2", index: 1, count: 4) == "Now playing: Episode 2")
    assert(PhoneConfirmations.queuePositionTitle(itemTitle: nil, index: 1, count: 4) == "Now playing: item 2 of 4")

    let card = PhoneConfirmations.card(kind: .speed, title: "Speed: 1.25×", name: "Atul's iPhone")
    assert(card.kind == .speed)
    assert(card.title == "Speed: 1.25×")
    assert(card.detail == "Changed from Atul's iPhone")

    print("PASS: PhoneConfirmations labels, captions, change cards and 3 s auto-clear timing")
}

private func runBookmarkTests() {
    let suite = "ReceiverReviewTests.bookmarks"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pb-bookmark-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tempDir)
    }
    let keyProvider = TestHistoryKeyProvider(key: SymmetricKey(size: .bits256))

    // 1. Legacy history JSON without new bookmark fields decodes cleanly
    let legacyURL = URL(string: "https://example.com/legacy.mp4")!
    let legacyJSON = """
    [{"url":"\(legacyURL.absoluteString)","title":"Legacy Video","timestamp":0,"isFavorite":true,"headers":{"Authorization":"Bearer tok"}}]
    """.data(using: .utf8)!
    defaults.set(legacyJSON, forKey: "pb_playback_history")
    let store = HistoryStore(defaults: defaults, keyProvider: keyProvider, thumbnailDirectory: tempDir)
    assert(store.history.count == 1)
    assert(store.isBookmarked(url: legacyURL))
    assert(store.history[0].isFavorite && store.history[0].isBookmarked && !store.history[0].isPrivate)

    // 2. clearHistory keeps bookmarks while removing non-bookmarked watch history
    let watchURL = URL(string: "https://example.com/watch.mp4")!
    store.addToHistory(url: watchURL, title: "Watch Item", headers: nil)
    assert(store.history.count == 2)
    store.clearHistory()
    assert(store.history.count == 1 && store.history[0].url == legacyURL)

    // 3. Private / history-off cast: stored only while bookmarked, progress updates continue, unbookmark deletes item + thumbnail
    defaults.set(false, forKey: "enable_history")
    let privateURL = URL(string: "https://example.com/private.mp4")!
    store.addToHistory(url: privateURL, title: "Should Not Save", headers: nil)
    assert(!store.history.contains { $0.url == privateURL })

    let resume = BookmarkResumePayload(
        items: [
            BookmarkQueueItemPayload(
                url: privateURL.absoluteString,
                title: "Private Movie",
                headers: ["Cookie": "sid=abc"],
                subtitles: [BookmarkSubtitlePayload(url: "https://example.com/en.vtt", label: "English", language: "en", headers: nil)],
                artworkURL: nil,
                mediaKind: "video",
                startPositionMs: 0
            )
        ],
        startIndex: 0,
        startPositionMs: 120_000
    )
    let encodedResume = try! JSONEncoder().encode(resume)
    let added = store.toggleBookmark(
        url: privateURL,
        title: "Private Movie",
        headers: ["Cookie": "sid=abc"],
        payloadData: encodedResume,
        positionMs: 120_000,
        durationMs: 600_000
    )
    assert(added && store.isBookmarked(url: privateURL))
    assert(!store.visibleHistory.contains { $0.url == privateURL }, "Private bookmark stays out of visible history")

    // Progress keeps updating for bookmarked items even when enable_history == false
    store.updateProgress(url: privateURL, positionMs: 240_000, durationMs: 600_000)
    let bookmarkedItem = store.bookmarkedItems.first { $0.url == privateURL }!
    assert(bookmarkedItem.positionMs == 240_000)

    // Resume API returns saved queue/headers/subtitles/position, and startOver resets to 0
    let restoredResume = store.resumePayload(for: bookmarkedItem, startOver: false)!
    assert(restoredResume.items.count == 1)
    assert(restoredResume.items[0].headers?["Cookie"] == "sid=abc")
    assert(restoredResume.items[0].subtitles.first?.url == "https://example.com/en.vtt")
    assert(restoredResume.startPositionMs == 240_000)
    let startOverResume = store.resumePayload(for: bookmarkedItem, startOver: true)!
    assert(startOverResume.startPositionMs == 0)

    // A single bookmark is loaded into the queue like a cast, so the player treats it as the
    // current item (Back, engine switches and phone commands are ignored otherwise).
    let bookmarkQueue = PlaylistStore()
    assert(bookmarkQueue.setPlaylist(items: [Playbridge_PlayPayload()], startIndex: restoredResume.startIndex))
    assert(bookmarkQueue.currentItem != nil, "Single bookmark has a current queue item")
    let bookmarkIdentity = PlayerMediaIdentity(playbackID: bookmarkQueue.playbackID,
                                               itemID: bookmarkQueue.currentItemID)
    assert(bookmarkIdentity.matches(playbackID: bookmarkQueue.playbackID,
                                    itemID: bookmarkQueue.currentItemID, active: true),
           "Single bookmark matches the player's current-item check")

    // Thumbnail file creation + deletion on unbookmark
    let thumbDir = BookmarkThumbnailPolicy.thumbnailsDirectory(baseDirectory: tempDir)
    try! FileManager.default.createDirectory(at: thumbDir, withIntermediateDirectories: true)
    let thumbFileName = BookmarkThumbnailPolicy.fileName(for: privateURL)
    let thumbFileURL = BookmarkThumbnailPolicy.fileURL(for: thumbFileName, directory: tempDir)
    try! Data([0xFF, 0xD8, 0xFF]).write(to: thumbFileURL)
    store.setThumbnailFileName(thumbFileName, for: privateURL)
    assert(FileManager.default.fileExists(atPath: thumbFileURL.path))

    let removed = store.toggleBookmark(url: privateURL, title: "Private Movie", headers: nil)
    assert(!removed)
    assert(!store.history.contains { $0.url == privateURL }, "Private cast deleted when unbookmarked")
    assert(!FileManager.default.fileExists(atPath: thumbFileURL.path), "Thumbnail deleted on unbookmark")

    // 4. isBlankFrame threshold (< 5 per 1000 pixels with luma > 32)
    var samples = [UInt8](repeating: 10, count: 1000)
    samples[0] = 40; samples[1] = 40; samples[2] = 40; samples[3] = 40
    assert(BookmarkThumbnailPolicy.isBlankFrame(lumaSamples: samples), "4/1000 bright pixels is blank")
    samples[4] = 40
    assert(!BookmarkThumbnailPolicy.isBlankFrame(lumaSamples: samples), "5/1000 bright pixels is non-blank")

    let rgbaBlack = [UInt8](repeating: 0, count: 16 * 16 * 4)
    let blackResult = rgbaBlack.withUnsafeBufferPointer { ptr in
        BookmarkThumbnailPolicy.isBlankFrame(pixelBytes: ptr.baseAddress!, width: 16, height: 16, bytesPerRow: 16 * 4)
    }
    assert(blackResult, "All-black RGBA frame is blank")

    let rgbaBright = [UInt8](repeating: 200, count: 16 * 16 * 4)
    let brightResult = rgbaBright.withUnsafeBufferPointer { ptr in
        BookmarkThumbnailPolicy.isBlankFrame(pixelBytes: ptr.baseAddress!, width: 16, height: 16, bytesPerRow: 16 * 4)
    }
    assert(!brightResult, "Bright RGBA frame is non-blank")

    print("PASS: bookmarks migration, private lifecycle, clearHistory preservation, resume payload, and isBlankFrame")
}

private func runCarryOverPhase5Tests() {
    let suite = "ReceiverReviewTests.carryOverPhase5"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pb-carryover5-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tempDir)
    }

    let keyProvider = TestHistoryKeyProvider(key: SymmetricKey(size: .bits256))
    let store = HistoryStore(defaults: defaults, keyProvider: keyProvider, thumbnailDirectory: tempDir)

    // 1. Bookmark older than 100 plain entries is never trimmed (both in-memory and on reload)
    let oldBookmarkURL = URL(string: "https://example.com/old-bookmark.mp4")!
    store.addToHistory(url: oldBookmarkURL, title: "Old Bookmark", headers: nil)
    store.toggleBookmark(url: oldBookmarkURL, title: "Old Bookmark", headers: nil)
    for i in 0..<105 {
        store.addToHistory(url: URL(string: "https://example.com/plain-\(i).mp4")!, title: "Plain \(i)", headers: nil)
    }
    assert(store.isBookmarked(url: oldBookmarkURL), "Bookmark older than 100 plain entries must not be trimmed")
    assert(store.bookmarkedItems.count == 1)
    let plainCount = store.history.filter { !$0.isBookmarked }.count
    assert(plainCount == HistoryStore.maxPlainHistoryCount, "Plain history should be capped at 100, got \(plainCount)")
    let reloaded = HistoryStore(defaults: defaults, keyProvider: keyProvider, thumbnailDirectory: tempDir)
    assert(reloaded.isBookmarked(url: oldBookmarkURL), "Reloading must not trim bookmarks beyond index 100")

    // 2. Payload cap: slices queue to maxBookmarkQueueItems starting from startIndex
    let manyItems = (0..<25).map { idx in
        BookmarkQueueItemPayload(
            url: "https://example.com/ep-\(idx).mp4",
            title: "Episode \(idx)",
            headers: nil,
            subtitles: [],
            artworkURL: nil,
            mediaKind: nil,
            startPositionMs: nil
        )
    }
    let bigQueue = BookmarkResumePayload(items: manyItems, startIndex: 5, startPositionMs: 42_000)
    let bigData = try! JSONEncoder().encode(bigQueue)
    let boundedData = HistoryStore.boundedPayloadData(bigData)!
    let decodedBounded = try! JSONDecoder().decode(BookmarkResumePayload.self, from: boundedData)
    assert(decodedBounded.items.count == HistoryStore.maxBookmarkQueueItems)
    assert(decodedBounded.startIndex == 0)
    assert(decodedBounded.items.first?.url == "https://example.com/ep-5.mp4")

    // Graceful degradation when byte ceiling is exceeded: degrades to single item, then strips headers
    let hugeHeaders = ["X-Blob": String(repeating: "a", count: 20_000)]
    let oversizedItems = [
        BookmarkQueueItemPayload(url: "https://example.com/1.mp4", title: "One", headers: hugeHeaders, subtitles: [], artworkURL: nil, mediaKind: nil, startPositionMs: nil),
        BookmarkQueueItemPayload(url: "https://example.com/2.mp4", title: "Two", headers: nil, subtitles: [], artworkURL: nil, mediaKind: nil, startPositionMs: nil),
    ]
    let oversizedData = try! JSONEncoder().encode(BookmarkResumePayload(items: oversizedItems, startIndex: 0, startPositionMs: 1000))
    let degradedData = HistoryStore.boundedPayloadData(oversizedData)!
    let decodedDegraded = try! JSONDecoder().decode(BookmarkResumePayload.self, from: degradedData)
    assert(decodedDegraded.items.count == 1)
    assert(decodedDegraded.items[0].headers == nil, "Oversized headers stripped when single item exceeds byte ceiling")
    assert(degradedData.count <= HistoryStore.maxBookmarkPayloadBytes)

    // Failed save (oversized blob) never loses existing persisted history
    let beforeBlob = defaults.data(forKey: "pb_playback_history_encrypted_v1")!
    let saveResult = store.saveHistory(maxBlobBytes: 64)
    assert(!saveResult, "Save exceeding maxBlobBytes should fail safely")
    let afterBlob = defaults.data(forKey: "pb_playback_history_encrypted_v1")!
    assert(beforeBlob == afterBlob, "Existing persisted history must remain intact on failed save")

    // 3. Purged thumbnail in Caches: clears stale thumbnailFileName and flags needsBookmarkThumbnail
    let thumbDir = BookmarkThumbnailPolicy.thumbnailsDirectory(baseDirectory: tempDir)
    try! FileManager.default.createDirectory(at: thumbDir, withIntermediateDirectories: true)
    let thumbFileName = BookmarkThumbnailPolicy.fileName(for: oldBookmarkURL)
    let thumbURL = BookmarkThumbnailPolicy.fileURL(for: thumbFileName, directory: tempDir)
    try! Data([0xFF, 0xD8, 0xFF]).write(to: thumbURL)
    store.setThumbnailFileName(thumbFileName, for: oldBookmarkURL)
    assert(store.validThumbnailURL(for: store.bookmarkedItems[0]) == thumbURL)
    assert(!store.needsBookmarkThumbnail(for: oldBookmarkURL))

    // Simulate OS purging Caches
    try! FileManager.default.removeItem(at: thumbURL)
    assert(store.validThumbnailURL(for: store.bookmarkedItems[0]) == nil, "Missing thumbnail file must yield nil for placeholder")
    assert(store.bookmarkedItems[0].thumbnailFileName == nil, "Stale thumbnailFileName must be cleared")
    assert(store.needsBookmarkThumbnail(for: oldBookmarkURL), "Bookmark must request a new frame next time it plays")

    print("PASS: carry-over phase 5 (trimKeepingBookmarks, payload/blob bounds, purged thumbnail recovery)")
}

private func runPhase5PureLogicTests() {
    // 1. AppThemeMode
    assert(AppThemeMode.fromStorage(nil) == .dark)
    assert(AppThemeMode.fromStorage("unknown") == .dark)
    assert(AppThemeMode.fromStorage("amoled") == .amoled)
    assert(AppThemeMode.fromStorage("light") == .light)
    assert(AppThemeMode.amoled.title == "Black, for OLED")

    // 2. HomeFormatting bookmark subtitle, connection summary, pre-play, pairing
    assert(
        HomeFormatting.bookmarkSubtitle(positionMs: 402_000, durationMs: 882_000, resumePositionMs: 402_000)
            == "Resume at 6:42 · 8 min left"
    )
    assert(
        HomeFormatting.bookmarkSubtitle(positionMs: 0, durationMs: 600_000, resumePositionMs: nil)
            == "From the start · 10 min"
    )
    assert(HomeFormatting.connectionSummary(connectedCount: 0, connectedNames: []) == nil)
    assert(HomeFormatting.connectionSummary(connectedCount: 1, connectedNames: ["Pixel 9"]) == "Pixel 9 connected")
    assert(HomeFormatting.connectionSummary(connectedCount: 2, connectedNames: ["Pixel 9", "iPhone"]) == "2 phones connected")

    let resume = HomeFormatting.prePlayResumeInfo(positionMs: 70_000, durationMs: 146_000)!
    assert(resume.stoppedText == "You stopped at 1:10 of 2:26")
    assert(resume.buttonTitle == "Resume from 1:10")
    assert(abs(resume.fraction - (70.0 / 146.0)) < 0.001)
    assert(HomeFormatting.prePlayResumeInfo(positionMs: 10_000, durationMs: 146_000) == nil, "Under 30s does not prompt resume")

    assert(HomeFormatting.formattedSASCode("482915") == "482 915")
    assert(HomeFormatting.pairingExpiryText(secondsRemaining: 48) == "Expires in 48 seconds")
    assert(HomeFormatting.pairingExpiryText(secondsRemaining: 1) == "Expires in 1 second")

    // 3. SettingsCategory & SubtitleStyleSettings cycling
    assert(SettingsCategory.primaryCategories.count == 6)
    assert(!SettingsCategory.primaryCategories.contains(.advanced))
    assert(SubtitleSizeOption.medium.next() == .large)
    assert(SubtitleSizeOption.large.next() == .extraLarge)
    assert(SubtitleSizeOption.extraLarge.next() == .small)
    assert(SubtitleEdgeOption.outline.next() == .dropShadow)
    assert(SubtitleEdgeOption.dropShadow.next() == .none)
    assert(SubtitleEdgeOption.none.next() == .outline)

    // 4. AutoSkipPreferences decision & notices
    let introSeg = SkipSegment(type: "intro", startMs: 10_000, endMs: 40_000)
    let recapSeg = SkipSegment(type: "recap", startMs: 0, endMs: 20_000)
    let outroSeg = SkipSegment(type: "outro", startMs: 90_000, endMs: 120_000)
    let previewSeg = SkipSegment(type: "preview", startMs: 110_000, endMs: 120_000)
    let defaultAutoSkip = AutoSkipPreferences()
    assert(!defaultAutoSkip.shouldAutoSkip(segment: introSeg))
    assert(!defaultAutoSkip.shouldAutoSkip(segment: recapSeg))
    assert(!defaultAutoSkip.shouldAutoSkip(segment: outroSeg))
    assert(!defaultAutoSkip.shouldAutoSkip(segment: previewSeg))
    let customAutoSkip = AutoSkipPreferences(intro: true, recap: false, credits: true)
    assert(customAutoSkip.shouldAutoSkip(segment: introSeg))
    assert(!customAutoSkip.shouldAutoSkip(segment: recapSeg))
    assert(customAutoSkip.shouldAutoSkip(segment: outroSeg))
    assert(!customAutoSkip.shouldAutoSkip(segment: previewSeg))
    assert(customAutoSkip.noticeText(for: introSeg) == "Skipped intro")
    assert(customAutoSkip.noticeText(for: recapSeg) == "Skipped recap")
    assert(customAutoSkip.noticeText(for: outroSeg) == "Skipped credits")

    // 5. SubtitleStylePreferences mpv & preview mappings
    let subStyle = SubtitleStylePreferences(
        size: .large,
        font: .mono,
        background: .box,
        edge: .dropShadow,
        overrideStyled: true
    )
    let mpvProps = Dictionary(uniqueKeysWithValues: subStyle.mpvProperties())
    assert(mpvProps["sub-scale"] == "1.25")
    assert(mpvProps["sub-font"] == "Menlo")
    assert(mpvProps["sub-border-style"] == "opaque-box")
    assert(mpvProps["sub-outline-color"] == "#FF000000")
    assert(mpvProps["sub-back-color"] == "#00000000")
    assert(mpvProps["sub-outline-size"] == "3")
    assert(mpvProps["sub-shadow-offset"] == "0")
    assert(mpvProps["sub-ass-override"] == "force")
    assert(subStyle.previewFontSizePoints == 30)
    assert(subStyle.previewBackgroundOpacity == 1.0)

    print("PASS: phase 5 pure logic (theme modes, Home/PrePlay/Pairing formatting, Settings categories, subtitle options, auto-skip, subtitle style)")
}

private func runPhase6PureLogicTests() {
    // 1. TogetherJson command encoding
    let joinCmd = TogetherJson.command("pair_accept", fields: TogetherJson.deviceFields(
        TogetherDevice(name: "Living Room", kind: .tv, screen: true)
    ))
    assert(joinCmd != nil && joinCmd!.contains("\"command\":\"pair_accept\"") && joinCmd!.contains("\"kind\":\"tv\""))

    let loadedCmd = TogetherJson.command("loaded", fields: ["item": "abc", "duration_ms": 120_000])
    assert(loadedCmd != nil && loadedCmd!.contains("\"duration_ms\":120000"))

    // 2. TogetherJson event parsing
    let codeJson = #"{"event":"pairing_code","code":"418207","qr":"https://pair.playbridge.app/p/418207","qr_size":2,"qr_modules":"1001","expires_at":1700000000000}"#
    assert(TogetherJson.event(from: codeJson) == .pairingCode(
        code: "418207",
        qr: "https://pair.playbridge.app/p/418207",
        qrSize: 2,
        qrModules: "1001",
        expiresAtMs: 1_700_000_000_000
    ))

    let inviteJson = #"{"event":"pairing_invite","from":"Alex","relay":"https://party.playbridge.app"}"#
    assert(TogetherJson.event(from: inviteJson) == .pairingInvite(from: "Alex", relay: "https://party.playbridge.app"))

    let roomJson = #"{"event":"room","room":"r1","invite":"https://party.playbridge.app/j/r1#k=sec","relay":"https://party.playbridge.app","member":"m1","box_pk":"box1","sign_pk":"sign1","host":false}"#
    assert(TogetherJson.event(from: roomJson) == .room(
        roomId: "r1",
        invite: "https://party.playbridge.app/j/r1#k=sec",
        relay: "https://party.playbridge.app",
        member: "m1",
        boxKey: "box1",
        signKey: "sign1",
        host: false
    ))

    let playerLoadJson = #"{"event":"player","command":{"action":"load","item":{"id":"it1","title":"Movie","source":{"type":"url","url":"https://example.com/v.mp4"},"headers":{},"subtitles":["https://example.com/s.vtt"],"start_ms":5000,"shared_by":"m0"},"headers":{"Cookie":"a=b"},"start_ms":5000}}"#
    if case .player(.load(let item, let headers, let startMs)) = TogetherJson.event(from: playerLoadJson) {
        assert(item.id == "it1" && item.title == "Movie" && headers["Cookie"] == "a=b" && startMs == 5000)
    } else {
        fatalError("Expected player load event")
    }
    assert(TogetherJson.event(from: #"{"event":"player","command":{"action":"seek","position_ms":42000}}"#) == .player(.seek(positionMs: 42_000)))
    assert(TogetherJson.event(from: #"{"event":"player","command":{"action":"rate","rate":1.05}}"#) == .player(.rate(1.05)))
    assert(TogetherJson.event(from: #"{"event":"player","command":{"action":"go_live"}}"#) == .player(.goLive))
    assert(TogetherJson.event(from: #"{"event":"player","command":{"action":"clear"}}"#) == .player(.clear))
    assert(TogetherJson.event(from: #"{"event":"video_cleared"}"#) == .videoCleared)
    assert(TogetherJson.event(from: #"{"event":"ended","item":"it1"}"#) == .ended(item: "it1"))
    assert(TogetherJson.event(from: #"{"event":"duration","duration_ms":95000}"#) == .duration(95_000))
    assert(TogetherJson.event(from: #"{"event":"duration","duration_ms":null}"#) == .duration(nil))
    assert(TogetherJson.event(from: #"{"event":"stopped","room":"r1","reason":"room_full"}"#) == .stopped(roomId: "r1", reason: .roomFull, retryAfterSecs: 0))
    let clearCmd = TogetherJson.command("clear") ?? ""
    assert(clearCmd.contains("\"command\":\"clear\""))

    // 3. TogetherFormatting
    assert(TogetherFormatting.groupPartyCode("418207593") == "418-207-593")
    assert(TogetherFormatting.waitingLabel(["Sam's TV"]) == "Waiting for Sam's TV…")
    assert(TogetherFormatting.waitingLabel(["Sam", "Alex"]) == "Waiting for Sam and Alex…")
    assert(TogetherFormatting.waitingLabel(["A", "B", "C"]) == "Waiting for 3 devices…")
    assert(TogetherFormatting.expiryLabel(remainingMs: 65_000) == "2 minutes")
    assert(TogetherFormatting.expiryLabel(remainingMs: 0) == nil)

    // 4. TogetherLoadedPlanner (ready gating, wait for duration, fallback after 2s, late correction)
    assert(!TogetherLoadedPlanner.isMediaReady(state: "buffering", durationMs: 0))
    assert(!TogetherLoadedPlanner.isMediaReady(state: "paused", durationMs: 0))
    assert(TogetherLoadedPlanner.isMediaReady(state: "paused", durationMs: 60_000))
    assert(TogetherLoadedPlanner.isMediaReady(state: "buffering", durationMs: 60_000))
    assert(TogetherLoadedPlanner.isMediaReady(state: "playing", durationMs: 0))
    // Slow on-demand stream stays not-ready while loading/buffering (>2s), so never reported live.
    let slowVodReady = TogetherLoadedPlanner.isMediaReady(state: "buffering", durationMs: 0)
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: slowVodReady, liveKnown: nil, durationMs: 0, force: true) == .wait)
    // Real live stream enters "playing" at 0ms -> ready becomes true -> forced fallback reports live (nil).
    let liveReady = TogetherLoadedPlanner.isMediaReady(state: "playing", durationMs: 0)
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: liveReady, liveKnown: nil, durationMs: 0, force: false) == .wait)
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: liveReady, liveKnown: nil, durationMs: 0, force: true) == .report(durationMs: nil, reportedEarly: true))
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: false, liveKnown: false, durationMs: 60_000, force: false) == .wait)
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: true, liveKnown: nil, durationMs: 0, force: false) == .wait)
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: true, liveKnown: false, durationMs: 0, force: false) == .wait)
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: true, liveKnown: false, durationMs: 120_000, force: false) == .report(durationMs: 120_000, reportedEarly: false))
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: true, liveKnown: true, durationMs: 120_000, force: false) == .report(durationMs: nil, reportedEarly: false))
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: true, liveKnown: nil, durationMs: 0, force: true) == .report(durationMs: nil, reportedEarly: true))
    assert(TogetherLoadedPlanner.lateDurationCorrection(alreadyReported: true, reportedEarly: true, liveKnown: nil, durationMs: 95_000) == 95_000)
    assert(TogetherLoadedPlanner.lateDurationCorrection(alreadyReported: true, reportedEarly: false, liveKnown: false, durationMs: 95_000) == nil)
    assert(TogetherLoadedPlanner.lateDurationCorrection(alreadyReported: true, reportedEarly: true, liveKnown: true, durationMs: 95_000) == nil)

    // 5. TogetherClient integer-on-the-wire & concurrent submit/close/deinit safety
    final class FakeTogetherBoundary: TogetherNativeBoundary, @unchecked Sendable {
        var isAvailable: Bool { true }
        private let lock = NSLock()
        private var nextRaw = 1
        private var freed = Set<OpaquePointer>()
        private var cancelled = Set<OpaquePointer>()
        private(set) var startCount = 0
        private(set) var freeCount = 0
        private(set) var doubleFrees = 0
        private(set) var callsAfterFree = 0
        private(set) var submittedCommands: [String] = []

        func abiVersion() -> UInt32 { TogetherClient.expectedAbiVersion }

        func start() -> OpaquePointer? {
            lock.lock()
            defer { lock.unlock() }
            nextRaw += 1
            startCount += 1
            return OpaquePointer(bitPattern: nextRaw * 8)
        }

        func submitJson(handle: OpaquePointer, commandJson: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if freed.contains(handle) {
                callsAfterFree += 1
                return false
            }
            submittedCommands.append(commandJson)
            return true
        }

        func nextEvent(handle: OpaquePointer, waitMs: UInt64) -> String? {
            lock.lock()
            if freed.contains(handle) {
                callsAfterFree += 1
                lock.unlock()
                return nil
            }
            let isCancelled = cancelled.contains(handle)
            lock.unlock()
            if !isCancelled {
                usleep(100)
            }
            return nil
        }

        func cancel(handle: OpaquePointer) {
            lock.lock()
            defer { lock.unlock() }
            if freed.contains(handle) {
                callsAfterFree += 1
                return
            }
            cancelled.insert(handle)
        }

        func free(handle: OpaquePointer) {
            lock.lock()
            defer { lock.unlock() }
            if !freed.insert(handle).inserted {
                doubleFrees += 1
                return
            }
            freeCount += 1
        }

        func waitUntilAllFreed(timeoutSeconds: TimeInterval = 5.0) -> Bool {
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while Date() < deadline {
                lock.lock()
                let done = (freeCount == startCount)
                lock.unlock()
                if done { return true }
                usleep(1000)
            }
            return false
        }
    }

    // 5a. Integer-on-the-wire check
    let wireFake = FakeTogetherBoundary()
    let wireClient = try! TogetherClient(native: wireFake) { _ in }
    assert(wireClient.snapshot(positionMs: 123_456_789, playing: true, buffering: false))
    assert(wireClient.seek(positionMs: 98_765_432))
    assert(wireClient.loaded(item: "it1", durationMs: 5_400_000))
    assert(wireClient.load(item: TogetherItem(
        id: "it1",
        title: "Movie",
        site: nil,
        source: .url("https://example.com/v.mp4"),
        headers: [:],
        subtitles: [],
        startMs: 15_000
    )))
    wireClient.close()
    assert(wireFake.waitUntilAllFreed())
    assert(wireFake.submittedCommands.contains { $0.contains("\"position_ms\":123456789") && !$0.contains("123456789.") && !$0.contains("e+") })
    assert(wireFake.submittedCommands.contains { $0.contains("\"position_ms\":98765432") && !$0.contains("98765432.") && !$0.contains("e+") })
    assert(wireFake.submittedCommands.contains { $0.contains("\"duration_ms\":5400000") && !$0.contains("5400000.") && !$0.contains("e+") })
    assert(wireFake.submittedCommands.contains { $0.contains("\"start_ms\":15000") && !$0.contains("15000.") && !$0.contains("e+") })
    assert(wireFake.callsAfterFree == 0 && wireFake.doubleFrees == 0 && wireFake.freeCount == 1)

    // 5b. Concurrent submit/close race (200 iterations)
    let raceFake = FakeTogetherBoundary()
    let queue = DispatchQueue(label: "test.together.race", attributes: .concurrent)
    for _ in 0..<200 {
        let client = try! TogetherClient(native: raceFake) { _ in }
        let group = DispatchGroup()
        for j in 0..<4 {
            group.enter()
            queue.async {
                if j == 0 {
                    client.close()
                } else {
                    client.snapshot(positionMs: Int64(j * 1000), playing: true, buffering: false)
                    client.seek(positionMs: Int64(j * 500))
                }
                group.leave()
            }
        }
        group.wait()
        client.close()
    }
    assert(raceFake.waitUntilAllFreed())
    assert(raceFake.callsAfterFree == 0)
    assert(raceFake.doubleFrees == 0)
    assert(raceFake.freeCount == 200)

    // 5c. Immediate dealloc before/during pump start (50 iterations)
    let deallocFake = FakeTogetherBoundary()
    for _ in 0..<50 {
        _ = try! TogetherClient(native: deallocFake) { _ in }
    }
    assert(deallocFake.waitUntilAllFreed())
    assert(deallocFake.callsAfterFree == 0)
    assert(deallocFake.doubleFrees == 0)
    assert(deallocFake.freeCount == 50)

    // 6. TogetherTvPartyState excludes self from members/waitingFor & tracks acting host (including self & none)
    var tvParty = TogetherTvPartyState(relay: "relay.example", connected: true)
    tvParty.applyMember(member: "me-tv", name: "Living Room TV", host: false, selfMemberID: "me-tv")
    tvParty.applyMember(member: "host-1", name: "Alex", host: true, selfMemberID: "me-tv")
    tvParty.applyMember(member: "guest-2", name: "Sam", host: false, selfMemberID: "me-tv")
    tvParty.applyWaiting(memberIDs: ["me-tv", "host-1"], selfMemberID: "me-tv")
    assert(tvParty.members == ["host-1": "Alex", "guest-2": "Sam"])
    assert(tvParty.memberOrder == ["host-1", "guest-2"])
    assert(tvParty.waitingFor == ["Alex"])
    var tvUi = tvParty.toPartyUi()
    assert(tvUi.partyName == "Alex’s watch party")
    assert(tvUi.members.count == 2)
    assert(tvUi.members[0].isHost && !tvUi.members[1].isHost)

    // Real host leaves; this TV becomes acting host.
    tvParty.applyMember(member: "me-tv", name: "Living Room TV", host: true, selfMemberID: "me-tv")
    _ = tvParty.applyMemberLeft(member: "host-1")
    tvUi = tvParty.toPartyUi()
    assert(tvParty.members == ["guest-2": "Sam"])
    assert(tvUi.partyName == "Living Room TV’s watch party")
    assert(tvUi.members.count == 1 && !tvUi.members[0].isHost)

    // Real host returns; badge moves back from TV to real host.
    tvParty.applyMember(member: "me-tv", name: "Living Room TV", host: false, selfMemberID: "me-tv")
    tvParty.applyMember(member: "host-1", name: "Alex", host: true, selfMemberID: "me-tv")
    tvUi = tvParty.toPartyUi()
    assert(tvUi.partyName == "Alex’s watch party")
    assert(tvUi.members.first { $0.id == "host-1" }?.isHost == true)

    // Last host leaves with no delegate: falls back to "Watch party" and no Host badge.
    _ = tvParty.applyMemberLeft(member: "host-1")
    tvUi = tvParty.toPartyUi()
    assert(tvParty.hostName == nil)
    assert(tvUi.partyName == "Watch party")
    assert(!tvUi.members.contains { $0.isHost })

    // Duplicate display names only badge the matching host member ID.
    var dupParty = TogetherTvPartyState(relay: "relay.example", connected: true)
    dupParty.applyMember(member: "m1", name: "Pixel", host: true, selfMemberID: "me-tv")
    dupParty.applyMember(member: "m2", name: "Pixel", host: false, selfMemberID: "me-tv")
    let dupUi = dupParty.toPartyUi()
    assert(dupUi.members.count == 2 && dupUi.members[0].isHost && !dupUi.members[1].isHost)

    print("PASS: phase 6 Watch Together pure logic (JSON protocol, formatting, loaded duration planner, FFI concurrency & integers)")
}

private func runDevice1FocusAndHomeTests() {
    // 1. Home first-run vs connected-empty-bookmarks state
    assert(HomeFormatting.isFirstRun(pairedCount: 0, bookmarkCount: 0))
    assert(!HomeFormatting.isFirstRun(pairedCount: 1, bookmarkCount: 0), "Connected/paired phone with no bookmarks must NOT show first-run QR")
    assert(!HomeFormatting.isFirstRun(pairedCount: 0, bookmarkCount: 1))
    assert(!HomeFormatting.isFirstRun(pairedCount: 2, bookmarkCount: 3))

    func makeID(_ n: Int) -> AppFocusID {
        AppFocusID(UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", n))!)
    }

    // 2. Settings layout focus graph: sidebar column (x=80) <-> detail pane rows (x=440)
    let cat0 = makeID(1), cat1 = makeID(2), cat2 = makeID(3)
    let row0 = makeID(10), row1 = makeID(11), row2 = makeID(12)
    let settingsFrames: [AppFocusID: CGRect] = [
        cat0: CGRect(x: 80, y: 180, width: 320, height: 64),
        cat1: CGRect(x: 80, y: 252, width: 320, height: 64),
        cat2: CGRect(x: 80, y: 324, width: 320, height: 64),
        row0: CGRect(x: 440, y: 180, width: 1200, height: 84),
        row1: CGRect(x: 440, y: 274, width: 1200, height: 84),
        row2: CGRect(x: 440, y: 368, width: 1200, height: 84),
    ]
    var settingsFocus = AppFocusModel(focused: cat0)
    assert(settingsFocus.move(.down, frames: settingsFrames) == cat1)
    assert(settingsFocus.move(.down, frames: settingsFrames) == cat2)
    assert(settingsFocus.move(.up, frames: settingsFrames) == cat1)
    assert(settingsFocus.move(.right, frames: settingsFrames) == row1)
    assert(settingsFocus.move(.down, frames: settingsFrames) == row2)
    assert(settingsFocus.move(.up, frames: settingsFrames) == row1)
    assert(settingsFocus.move(.left, frames: settingsFrames) == cat1)

    // 3. Home layout focus graph: top bar (Watch Together, Settings) <-> horizontal bookmark tiles
    let wtBtn = makeID(20), gearBtn = makeID(21)
    let tile0 = makeID(30), tile1 = makeID(31), tile2 = makeID(32), tile3 = makeID(33)
    let homeFrames: [AppFocusID: CGRect] = [
        wtBtn: CGRect(x: 1420, y: 60, width: 220, height: 52),
        gearBtn: CGRect(x: 1660, y: 60, width: 52, height: 52),
        tile0: CGRect(x: 80, y: 360, width: 280, height: 158),
        tile1: CGRect(x: 382, y: 360, width: 280, height: 158),
        tile2: CGRect(x: 684, y: 360, width: 280, height: 158),
        tile3: CGRect(x: 986, y: 360, width: 280, height: 158),
    ]
    var homeFocus = AppFocusModel(focused: wtBtn)
    assert(homeFocus.move(.right, frames: homeFrames) == gearBtn)
    assert(homeFocus.move(.left, frames: homeFrames) == wtBtn)
    assert(homeFocus.move(.down, frames: homeFrames) != nil)
    homeFocus.focused = tile0
    assert(homeFocus.move(.right, frames: homeFrames) == tile1)
    assert(homeFocus.move(.right, frames: homeFrames) == tile2)
    assert(homeFocus.move(.right, frames: homeFrames) == tile3)
    assert(homeFocus.move(.left, frames: homeFrames) == tile2)
    assert(homeFocus.move(.up, frames: homeFrames) == wtBtn)

    // 4. Overlay scope isolation (BookmarkActionsOverlay / ConnectAnotherPhoneModal)
    var scopeStack = AppFocusScopeStack()
    let homeScope = UUID(), overlayScope = UUID()
    scopeStack.register(homeScope)
    assert(scopeStack.active(eligible: [homeScope]) == homeScope)
    scopeStack.register(overlayScope)
    assert(scopeStack.active(eligible: [homeScope, overlayScope]) == overlayScope)
    let ovResume = makeID(40), ovStartOver = makeID(41), ovRemove = makeID(42)
    let overlayFrames: [AppFocusID: CGRect] = [
        ovResume: CGRect(x: 1500, y: 260, width: 320, height: 64),
        ovStartOver: CGRect(x: 1500, y: 334, width: 320, height: 64),
        ovRemove: CGRect(x: 1500, y: 408, width: 320, height: 64),
    ]
    var overlayFocus = AppFocusModel(focused: ovResume)
    assert(overlayFocus.move(.down, frames: overlayFrames) == ovStartOver)
    assert(overlayFocus.move(.down, frames: overlayFrames) == ovRemove)
    assert(overlayFocus.move(.left, frames: overlayFrames) == nil, "Overlay scope must not escape to Home")
    scopeStack.remove(overlayScope)
    assert(scopeStack.active(eligible: [homeScope, overlayScope]) == homeScope)

    // Round 2: down from right-aligned top bar buttons to ONE left-aligned bookmark tile, and back up.
    let topWT = makeID(50), topGear = makeID(51), singleTile = makeID(52)
    let singleBookmarkFrames: [AppFocusID: CGRect] = [
        topWT: CGRect(x: 1380, y: 60, width: 280, height: 64),
        topGear: CGRect(x: 1680, y: 60, width: 64, height: 64),
        singleTile: CGRect(x: 80, y: 360, width: 420, height: 236),
    ]
    var singleFocus = AppFocusModel(focused: topWT)
    assert(singleFocus.move(.down, frames: singleBookmarkFrames) == singleTile)
    assert(singleFocus.move(.up, frames: singleBookmarkFrames) == topWT)
    singleFocus = AppFocusModel(focused: topGear)
    assert(singleFocus.move(.down, frames: singleBookmarkFrames) == singleTile)
    assert(singleFocus.move(.up, frames: singleBookmarkFrames) == topWT)

    // Round 2: Settings About (bottom of sidebar) -> Right into higher detail pane rows.
    let sAbout = makeID(60), sAdv = makeID(61), dLicences = makeID(62), dPrivacy = makeID(63)
    let aboutFrames: [AppFocusID: CGRect] = [
        sAbout: CGRect(x: 80, y: 620, width: 320, height: 64),
        sAdv: CGRect(x: 80, y: 740, width: 320, height: 64),
        dLicences: CGRect(x: 480, y: 360, width: 1200, height: 68),
        dPrivacy: CGRect(x: 480, y: 440, width: 1200, height: 68),
    ]
    var aboutFocus = AppFocusModel(focused: sAbout)
    assert(aboutFocus.move(.right, frames: aboutFrames) == dPrivacy)
    assert(aboutFocus.move(.up, frames: aboutFrames) == dLicences)
    assert(aboutFocus.move(.left, frames: aboutFrames) == sAbout)

    print("PASS: device-round1 Home first-run state, Settings/Home focus graphs, and overlay scope isolation")
}

private func runDevice4WatchTogetherReplacementTests() {
    let tokenA = UUID()
    let tokenB = UUID()
    let tokenA2 = UUID()

    // Lifecycle order 1: old onDisappear runs BEFORE new onAppear when replacing itemA -> itemB.
    var attachment = TogetherPlayerAttachment()
    attachment.attach(item: "item-a", token: tokenA)
    assert(TogetherSessionMatcher.isPartyItem("item-a", loadingItem: "item-a", playerItem: attachment.item))
    // Host loads item-b while item-a is attached: loadingItem becomes "item-b".
    assert(attachment.detach(token: tokenA))
    assert(attachment.item == nil)
    assert(TogetherSessionMatcher.isPartyItem("item-b", loadingItem: "item-b", playerItem: attachment.item))
    attachment.attach(item: "item-b", token: tokenB)
    assert(attachment.item == "item-b")
    assert(attachment.token == tokenB)

    // Lifecycle order 2: new onAppear runs BEFORE old onDisappear (SwiftUI fullScreenCover/player replace race).
    var raced = TogetherPlayerAttachment()
    raced.attach(item: "item-a", token: tokenA)
    // Host loads item-b while item-a is still attached: loadingItem == "item-b", playerItem == "item-a".
    // New PlayerView(item-b).onAppear fires BEFORE old PlayerView(item-a).onDisappear!
    assert(TogetherSessionMatcher.isPartyItem("item-b", loadingItem: "item-b", playerItem: raced.item))
    raced.attach(item: "item-b", token: tokenB)
    // Late onDisappear from retiring item-a must NOT detach item-b or clear party attachment.
    assert(!raced.detach(token: tokenA))
    assert(raced.item == "item-b")
    assert(raced.token == tokenB)

    // Even when reloading the same item ID (item-a -> item-a), retiring tokenA cannot detach new tokenA2.
    var sameID = TogetherPlayerAttachment()
    sameID.attach(item: "item-a", token: tokenA)
    assert(TogetherSessionMatcher.isPartyItem("item-a", loadingItem: "item-a", playerItem: sameID.item))
    sameID.attach(item: "item-a", token: tokenA2)
    assert(!sameID.detach(token: tokenA))
    assert(sameID.item == "item-a")
    assert(sameID.token == tokenA2)

    // Non-party cast during a party must NOT match and must trigger leave.
    assert(!TogetherSessionMatcher.isPartyItem(nil, loadingItem: "item-b", playerItem: raced.item))
    assert(!TogetherSessionMatcher.isPartyItem("", loadingItem: "item-b", playerItem: raced.item))
    assert(!TogetherSessionMatcher.isPartyItem("non-party-cast", loadingItem: "item-b", playerItem: raced.item))

    // Party load during a normal (non-party) cast: playerItem is nil, loadingItem is set -> matches & joins.
    assert(TogetherSessionMatcher.isPartyItem("item-party", loadingItem: "item-party", playerItem: nil))

    // Second-item loaded reporting starts fresh (alreadyReported == false, liveKnown == nil): waits for duration.
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: true, liveKnown: nil, durationMs: 0, force: false) == .wait)
    assert(TogetherLoadedPlanner.decideLoaded(alreadyReported: false, ready: true, liveKnown: false, durationMs: 35_000, force: false) == .report(durationMs: 35_000, reportedEarly: false))

    print("PASS: device-round4 Watch Together replacement matcher, token-fenced attachment, and second-item loaded checks")
}

private func runDevice5WatchTogetherPolicyTests() {
    // Session reuse during Watch Together: reuse player across video/audio loads, recreate only for images.
    assert(TogetherPlaybackPolicy.shouldReusePlaybackSession(activeIsImage: false, incomingIsImage: false))
    assert(!TogetherPlaybackPolicy.shouldReusePlaybackSession(activeIsImage: true, incomingIsImage: false))
    assert(!TogetherPlaybackPolicy.shouldReusePlaybackSession(activeIsImage: false, incomingIsImage: true))
    assert(!TogetherPlaybackPolicy.shouldReusePlaybackSession(activeIsImage: true, incomingIsImage: true))

    // Leaving party on dismiss: only when user explicitly exits while in a party and not suppressed by EOF.
    assert(TogetherPlaybackPolicy.shouldLeavePartyOnDismiss(partySessionActive: true, suppressLeave: false, currentPlayRequestIsNil: true))
    assert(!TogetherPlaybackPolicy.shouldLeavePartyOnDismiss(partySessionActive: true, suppressLeave: true, currentPlayRequestIsNil: true))
    assert(!TogetherPlaybackPolicy.shouldLeavePartyOnDismiss(partySessionActive: false, suppressLeave: false, currentPlayRequestIsNil: true))
    assert(!TogetherPlaybackPolicy.shouldLeavePartyOnDismiss(partySessionActive: true, suppressLeave: false, currentPlayRequestIsNil: false))

    // Failure auto-close & dismiss events during Watch Together: never auto-close or dismiss on phoneStop; only explicit TV close exits.
    assert(!TogetherPlaybackPolicy.shouldAutoCloseFailure(isWatchTogetherParty: true))
    assert(TogetherPlaybackPolicy.shouldAutoCloseFailure(isWatchTogetherParty: false))

    assert(!PlaybackFailureModel.shouldDismissFailure(event: .autoClose, isWatchTogetherParty: true))
    assert(!PlaybackFailureModel.shouldDismissFailure(event: .phoneStop, isWatchTogetherParty: true))
    assert(PlaybackFailureModel.shouldDismissFailure(event: .close, isWatchTogetherParty: true))
    assert(!PlaybackFailureModel.shouldDismissFailure(event: .tryAgain, isWatchTogetherParty: true))
    assert(!PlaybackFailureModel.shouldDismissFailure(event: .next, isWatchTogetherParty: true))

    assert(PlaybackFailureModel.shouldDismissFailure(event: .autoClose, isWatchTogetherParty: false))
    assert(PlaybackFailureModel.shouldDismissFailure(event: .phoneStop, isWatchTogetherParty: false))
    assert(PlaybackFailureModel.shouldDismissFailure(event: .close, isWatchTogetherParty: false))
    assert(!PlaybackFailureModel.shouldDismissFailure(event: .tryAgain, isWatchTogetherParty: false))
    assert(!PlaybackFailureModel.shouldDismissFailure(event: .next, isWatchTogetherParty: false))

    // Normal cast-over-cast reuse & monotonic nonce advancement (including repeated same-item party loads).
    let firstCast = TogetherPlaybackPolicy.transition(
        hasActiveRequest: false, activeIsImage: false, incomingIsImage: false, currentNonce: 0)
    assert(firstCast == .init(reuseSession: false, nextNonce: 1))
    let castOverCast = TogetherPlaybackPolicy.transition(
        hasActiveRequest: true, activeIsImage: false, incomingIsImage: false, currentNonce: firstCast.nextNonce)
    assert(castOverCast == .init(reuseSession: true, nextNonce: 2))
    let repeatedPartyLoad = TogetherPlaybackPolicy.transition(
        hasActiveRequest: true, activeIsImage: false, incomingIsImage: false, currentNonce: castOverCast.nextNonce)
    assert(repeatedPartyLoad.reuseSession && repeatedPartyLoad.nextNonce == 3)
    assert(repeatedPartyLoad.nextNonce != castOverCast.nextNonce)
    let imageOverVideo = TogetherPlaybackPolicy.transition(
        hasActiveRequest: true, activeIsImage: false, incomingIsImage: true, currentNonce: repeatedPartyLoad.nextNonce)
    assert(!imageOverVideo.reuseSession && imageOverVideo.nextNonce == 4)
    let videoOverImage = TogetherPlaybackPolicy.transition(
        hasActiveRequest: true, activeIsImage: true, incomingIsImage: false, currentNonce: imageOverVideo.nextNonce)
    assert(!videoOverImage.reuseSession && videoOverImage.nextNonce == 5)

    print("PASS: device-round5 Watch Together session reuse, EOF preservation, and failure dismiss policy checks")
}

private func runDevice5eWatchTogetherStaleStatusAndGoLiveTests() {
    // 1. Stale status across reused player session (`playing` with duration 0 before new item loads)
    // must NOT count as ready or arm the live timer.
    assert(!TogetherLoadedPlanner.isMediaReady(
        state: "playing", durationMs: 0, itemLoaded: false, generationMatches: true))
    assert(!TogetherLoadedPlanner.isMediaReady(
        state: "playing", durationMs: 6_838_867, itemLoaded: true, generationMatches: false))
    assert(!TogetherLoadedPlanner.isMediaReady(
        state: "playing", durationMs: 0, itemLoaded: true, generationMatches: false))

    // Force-timer cannot emit live (`durationMs: nil`) when item never actually loaded.
    let staleReady = TogetherLoadedPlanner.isMediaReady(
        state: "playing", durationMs: 0, itemLoaded: false, generationMatches: true)
    assert(TogetherLoadedPlanner.decideLoaded(
        alreadyReported: false, ready: staleReady, liveKnown: nil, durationMs: 0, force: true) == .wait)

    // 2. Once slow VOD finishes loading for the new generation (`itemLoaded == true`, paused at duration > 0),
    // it reports finite duration immediately and never live.
    let vodReady = TogetherLoadedPlanner.isMediaReady(
        state: "paused", durationMs: 6_838_867, itemLoaded: true, generationMatches: true)
    assert(vodReady)
    assert(TogetherLoadedPlanner.decideLoaded(
        alreadyReported: false, ready: vodReady, liveKnown: false, durationMs: 6_838_867, force: false)
        == .report(durationMs: 6_838_867, reportedEarly: false))

    // 3. Real live stream (`itemLoaded == true`, playing OR party-paused awaiting Play, duration == 0)
    // still arms & reports live.
    let realLiveReady = TogetherLoadedPlanner.isMediaReady(
        state: "playing", durationMs: 0, itemLoaded: true, generationMatches: true)
    assert(realLiveReady)
    assert(TogetherLoadedPlanner.isMediaReady(
        state: "paused", durationMs: 0, itemLoaded: true, generationMatches: true))
    assert(!TogetherLoadedPlanner.isMediaReady(
        state: "paused", durationMs: 0, itemLoaded: false, generationMatches: true))
    assert(TogetherLoadedPlanner.decideLoaded(
        alreadyReported: false, ready: realLiveReady, liveKnown: nil, durationMs: 0, force: false) == .wait)
    assert(TogetherLoadedPlanner.decideLoaded(
        alreadyReported: false, ready: realLiveReady, liveKnown: nil, durationMs: 0, force: true)
        == .report(durationMs: nil, reportedEarly: true))

    // 4. `goLive` must NEVER seek to end of a finite-duration file (even if loaded), nor seek before load.
    assert(!TogetherPlaybackPolicy.shouldSeekToLiveEdge(itemLoaded: true, durationSeconds: 6838.867))
    assert(!TogetherPlaybackPolicy.shouldSeekToLiveEdge(itemLoaded: true, durationSeconds: 45.0))
    assert(!TogetherPlaybackPolicy.shouldSeekToLiveEdge(itemLoaded: true, durationSeconds: 0.1))
    assert(!TogetherPlaybackPolicy.shouldSeekToLiveEdge(itemLoaded: false, durationSeconds: 0))
    assert(!TogetherPlaybackPolicy.shouldSeekToLiveEdge(itemLoaded: false, durationSeconds: .infinity))
    assert(TogetherPlaybackPolicy.shouldSeekToLiveEdge(itemLoaded: true, durationSeconds: 0))
    assert(TogetherPlaybackPolicy.shouldSeekToLiveEdge(itemLoaded: true, durationSeconds: .nan))
    assert(TogetherPlaybackPolicy.shouldSeekToLiveEdge(itemLoaded: true, durationSeconds: .infinity))

    print("PASS: device-round5e stale-status fence and goLive finite-duration guard checks")
}

private func runDevice6FocusAndHomeTests() {
    // Items 1 & 2: Watch Together maps every state + unavailable view to its primary action target,
    // and triggers refocus on every step transition while open.
    assert(TogetherStepFocusTarget.target(isAvailable: true, stepKey: "idle") == .joinParty)
    assert(TogetherStepFocusTarget.target(isAvailable: true, stepKey: "registering") == .cancelRegistering)
    assert(TogetherStepFocusTarget.target(isAvailable: true, stepKey: "code") == .cancelCode)
    assert(TogetherStepFocusTarget.target(isAvailable: true, stepKey: "invited") == .joinInvite)
    assert(TogetherStepFocusTarget.target(isAvailable: true, stepKey: "inParty") == .leaveParty)
    assert(TogetherStepFocusTarget.allCases.contains(.rejoinVideo))
    // Rejoin: a playing party carries on from the last timeline plus the time since.
    assert(TogetherRejoin.startPositionMs(timelinePositionMs: 60_000, playing: true, elapsedMs: 5_000) == 65_000)
    assert(TogetherRejoin.startPositionMs(timelinePositionMs: 60_000, playing: false, elapsedMs: 5_000) == 60_000)
    assert(TogetherRejoin.startPositionMs(timelinePositionMs: -5, playing: true, elapsedMs: -9) == 0)
    // Seek bar: stays on the seek target while the player reports the old and the landed position.
    var hold = SeekBarHold()
    let t0 = Date(timeIntervalSince1970: 1_000)
    assert(hold.displayedPosition(actual: 10, paused: false, now: t0) == 10)
    hold.begin(target: 120, now: t0)
    assert(hold.displayedPosition(actual: 10, paused: false, now: t0 + 1) == 120)
    hold.finishSeek()
    assert(hold.displayedPosition(actual: 117, paused: false, now: t0 + 2) == 120)
    assert(hold.displayedPosition(actual: 119.5, paused: false, now: t0 + 3) == 119.5)
    assert(hold.displayedPosition(actual: 119.6, paused: false, now: t0 + 4) == 119.6)
    hold.begin(target: 50, now: t0)
    assert(hold.displayedPosition(actual: 30, paused: false, now: t0 + 7) == 30)
    hold.begin(target: 50, now: t0)
    hold.finishSeek()
    assert(hold.displayedPosition(actual: 47, paused: true, now: t0 + 1) == 47)
    hold.begin(target: 50, now: t0)
    assert(hold.displayedPosition(actual: 47, paused: true, now: t0 + 1) == 50)
    assert(TogetherStepFocusTarget.target(isAvailable: true, stepKey: "ended") == .endedOk)
    assert(TogetherStepFocusTarget.target(isAvailable: false, stepKey: "idle") == .unavailableBack)
    assert(TogetherStepFocusTarget.target(isAvailable: false, stepKey: "invited") == .unavailableBack)

    assert(TogetherStepFocusTarget.shouldRefocus(previousStepKey: nil, currentStepKey: "idle"))
    assert(TogetherStepFocusTarget.shouldRefocus(previousStepKey: "idle", currentStepKey: "invited"))
    assert(TogetherStepFocusTarget.shouldRefocus(previousStepKey: "code", currentStepKey: "invited"))
    assert(TogetherStepFocusTarget.shouldRefocus(previousStepKey: "invited", currentStepKey: "inParty"))
    assert(!TogetherStepFocusTarget.shouldRefocus(previousStepKey: "invited", currentStepKey: "invited"))

    // Item 4: Settings focus zone detection, immediate category selection, and Back navigation rules.
    assert(SettingsFocusNavigation.zone(isCategoryID: true, hasFocus: true) == .sidebar)
    assert(SettingsFocusNavigation.zone(isCategoryID: true, hasFocus: false) == .sidebar)
    assert(SettingsFocusNavigation.zone(isCategoryID: false, hasFocus: false) == .sidebar)
    assert(SettingsFocusNavigation.zone(isCategoryID: false, hasFocus: true) == .detail)

    assert(SettingsFocusNavigation.backOutcome(
        showingConnectPhone: true, zone: .detail, selectedCategory: .phones
    ) == .closeOverlay)
    assert(SettingsFocusNavigation.backOutcome(
        showingConnectPhone: false, zone: .detail, selectedCategory: .phones
    ) == .returnToSidebar(.phones))
    assert(SettingsFocusNavigation.backOutcome(
        showingConnectPhone: false, zone: .detail, selectedCategory: .subtitles
    ) == .returnToSidebar(.subtitles))
    assert(SettingsFocusNavigation.backOutcome(
        showingConnectPhone: false, zone: .sidebar, selectedCategory: .phones
    ) == .leaveSettings)

    assert(SettingsFocusNavigation.categorySelectionOnSidebarFocus(focusedCategory: .skip) == .skip)
    assert(SettingsFocusNavigation.categorySelectionOnSidebarFocus(focusedCategory: .advanced) == .advanced)

    print("PASS: device-round6 Watch Together focus and Settings navigation checks")
}

private func buildNameTableData(family: String) -> Data {
    func u16(_ v: UInt16) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    let utf16 = Array(family.data(using: .utf16BigEndian)!)
    var nameTable = Data()
    nameTable.append(contentsOf: u16(0)) // format
    nameTable.append(contentsOf: u16(1)) // count
    nameTable.append(contentsOf: u16(6 + 12)) // stringOffset
    nameTable.append(contentsOf: u16(3)) // Windows
    nameTable.append(contentsOf: u16(1)) // Unicode BMP
    nameTable.append(contentsOf: u16(0x409)) // English US
    nameTable.append(contentsOf: u16(1)) // Font Family name
    nameTable.append(contentsOf: u16(UInt16(utf16.count)))
    nameTable.append(contentsOf: u16(0))
    nameTable.append(contentsOf: utf16)
    return nameTable
}

private func makeMinimalTestSfnt(family: String, version: UInt32 = 0x00010000) -> Data {
    func u16(_ v: UInt16) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    func u32(_ v: UInt32) -> [UInt8] {
        [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }
    let nameTable = buildNameTableData(family: family)
    var sfnt = Data()
    sfnt.append(contentsOf: u32(version))
    sfnt.append(contentsOf: u16(1)) // numTables
    sfnt.append(contentsOf: u16(16))
    sfnt.append(contentsOf: u16(0))
    sfnt.append(contentsOf: u16(0))
    sfnt.append(contentsOf: Array("name".utf8))
    sfnt.append(contentsOf: u32(0)) // checkSum
    sfnt.append(contentsOf: u32(12 + 16)) // offset
    sfnt.append(contentsOf: u32(UInt32(nameTable.count)))
    sfnt.append(nameTable)
    return sfnt
}

/// Returns a real system TrueType/OpenType font with its `name` table replaced so CoreText
/// parses real glyph tables while SubtitleFontParser extracts `family`. Optionally corrupts
/// glyph/metric tables to simulate a font with a valid header + `name` table and broken glyphs.
private func makeTestSfnt(family: String, otf: Bool = false, corruptGlyphTables: Bool = false) -> Data {
    let candidates = otf
        ? ["/System/Library/Fonts/Supplemental/NotoSansJavanese-Regular.otf", "/System/Library/Fonts/LastResort.otf"]
        : ["/System/Library/Fonts/Keyboard.ttf", "/System/Library/Fonts/Monaco.ttf", "/System/Library/Fonts/Geneva.ttf"]
    guard let basePath = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }),
          var fontData = try? Data(contentsOf: URL(fileURLWithPath: basePath)),
          fontData.count >= 12 else {
        return makeMinimalTestSfnt(family: family, version: otf ? 0x4F54544F : 0x00010000)
    }
    func readU16(_ d: Data, _ o: Int) -> UInt16 { (UInt16(d[o]) << 8) | UInt16(d[o + 1]) }
    func readU32(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }
    func writeU32(_ d: inout Data, _ o: Int, _ v: UInt32) {
        d[o] = UInt8((v >> 24) & 0xFF)
        d[o + 1] = UInt8((v >> 16) & 0xFF)
        d[o + 2] = UInt8((v >> 8) & 0xFF)
        d[o + 3] = UInt8(v & 0xFF)
    }

    let numTables = Int(readU16(fontData, 4))
    let pad = (4 - (fontData.count % 4)) % 4
    if pad > 0 { fontData.append(Data(repeating: 0, count: pad)) }
    let newNameOffset = UInt32(fontData.count)
    let nameTable = buildNameTableData(family: family)
    fontData.append(nameTable)

    for i in 0..<numTables {
        let rec = 12 + i * 16
        guard rec + 16 <= fontData.count else { break }
        let tag = String(bytes: fontData[rec..<(rec + 4)], encoding: .ascii)
        if tag == "name" {
            writeU32(&fontData, rec + 8, newNameOffset)
            writeU32(&fontData, rec + 12, UInt32(nameTable.count))
        } else if corruptGlyphTables, let tag, ["head", "glyf", "loca", "maxp", "CFF ", "hmtx", "cmap"].contains(tag) {
            let off = Int(readU32(fontData, rec + 8))
            let len = Int(readU32(fontData, rec + 12))
            if off >= 0 && off + len <= fontData.count && len > 0 {
                fontData.replaceSubrange(off..<(off + len), with: Data(repeating: 0xAB, count: len))
            }
        }
    }
    return fontData
}

private func runDevice7SubtitleStyleAndFontTests() {
    // 1. Style normalization, wire round-trip, and mpv mapping parity
    let defaultProps = Dictionary(uniqueKeysWithValues: SubtitleStylePreferences().mpvProperties())
    assert(defaultProps["sub-scale"] == "1.0")
    assert(defaultProps["sub-border-style"] == "outline-and-shadow")
    assert(defaultProps["sub-outline-size"] == "2")
    assert(defaultProps["sub-shadow-offset"] == "1")
    assert(defaultProps["sub-ass-override"] == "scale")

    let translucentProps = Dictionary(uniqueKeysWithValues: SubtitleStylePreferences(background: .dim).mpvProperties())
    assert(translucentProps["sub-border-style"] == "opaque-box")
    assert(translucentProps["sub-outline-color"] == "#80000000")
    assert(translucentProps["sub-outline-size"] == "3")
    assert(translucentProps["sub-shadow-offset"] == "0")

    let wireUnknown = SubtitleStylePreferences.fromWire(
        size: "huge",
        background: "solid",
        edge: "unknown",
        font: "custom",
        overrideStyled: nil,
        customFont: nil,
        installedFonts: ["Cairo"]
    )
    assert(wireUnknown.size == .medium)
    assert(wireUnknown.background == .box)
    assert(wireUnknown.edge == .outline)
    assert(wireUnknown.font == .default)
    assert(wireUnknown.customFont == nil)

    let wireCustom = SubtitleStylePreferences.fromWire(
        size: "extra_large",
        background: "translucent",
        edge: "shadow",
        font: "custom",
        overrideStyled: true,
        customFont: "Cairo",
        installedFonts: ["Cairo"]
    )
    let wireDict = wireCustom.wireDictionary(installedFonts: ["Cairo"])
    assert(wireDict["type"] as? String == "subtitle_style")
    assert(wireDict["size"] as? String == "extra_large")
    assert(wireDict["background"] as? String == "translucent")
    assert(wireDict["edge"] as? String == "shadow")
    assert(wireDict["font"] as? String == "custom")
    assert(wireDict["customFont"] as? String == "Cairo")
    assert(wireDict["installedFonts"] as? [String] == ["Cairo"])
    assert(wireDict["overrideStyled"] as? Bool == true)
    let customMpv = Dictionary(uniqueKeysWithValues: wireCustom.mpvProperties())
    assert(customMpv["sub-font"] == "Cairo")
    assert(customMpv["sub-scale"] == "1.5")
    assert(customMpv["sub-ass-override"] == "force")

    // Legacy storage values ("dim", "box", "dropShadow") still deserialize cleanly
    assert(SubtitleBackgroundOption(storageValue: "dim") == .dim)
    assert(SubtitleBackgroundOption(storageValue: "translucent") == .dim)
    assert(SubtitleBackgroundOption(storageValue: "box") == .box)
    assert(SubtitleBackgroundOption(storageValue: "solid") == .box)
    assert(SubtitleEdgeOption(storageValue: "dropShadow") == .dropShadow)
    assert(SubtitleEdgeOption(storageValue: "shadow") == .dropShadow)

    // 2. sfnt font family parsing (TTF + OTF + malformed rejection)
    assert(SubtitleFontParser.readFontFamily(makeMinimalTestSfnt(family: "Noto Naskh Arabic")) == "Noto Naskh Arabic")
    assert(SubtitleFontParser.readFontFamily(makeMinimalTestSfnt(family: "Cairo", version: 0x4F54544F)) == "Cairo")
    assert(SubtitleFontParser.readFontFamily(Data("not a font".utf8)) == nil)
    assert(SubtitleFontParser.readFontFamily(Data([0x00, 0x01, 0x00])) == nil)

    // 3. Container library limits (max 5 fonts, 10 MiB/font, 30 MiB total), chunk transfer & path safety
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("playbridge-font-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let library = SubtitleFontLibrary(baseDirectory: tempBase, registerWithCoreText: false)
    let families = ["Amiri", "Cairo", "Lato", "Noto Sans", "Tajawal"]
    for name in families {
        assert(library.add(makeTestSfnt(family: name)) == .added(name))
    }
    assert(library.add(makeTestSfnt(family: "Ubuntu")) == .failed("font_limit"))
    assert(library.add(makeTestSfnt(family: "Cairo", otf: true)) == .added("Cairo"))
    assert(library.add(Data("not a font".utf8)) == .failed("invalid_font"))
    assert(library.families() == families)

    assert(library.select(family: "Cairo"))
    let active1 = library.activeFontURL()
    assert(active1?.lastPathComponent == "custom-subtitle.otf")
    assert(library.select(family: "Lato"))
    let active2 = library.activeFontURL()
    assert(active2?.lastPathComponent == "custom-subtitle.ttf")
    assert(!library.select(family: "Ubuntu"))

    // Unsafe family names never turn into directory-traversal paths on disk
    assert(library.remove(family: "Lato"))
    let unsafeFont = makeTestSfnt(family: "../../etc/passwd")
    assert(library.add(unsafeFont) == .added("../../etc/passwd"))
    let storedURL = library.file(family: "../../etc/passwd")
    assert(storedURL != nil && storedURL!.deletingLastPathComponent().lastPathComponent == "subtitle-fonts")
    assert(library.remove(family: "../../etc/passwd"))

    // 10 MiB limit checked before buffering and on add
    let receiver = SubtitleFontReceiver(install: library.add)
    assert(receiver.begin(transferId: "oversize", size: Int64(SubtitleFontLimits.maxFontBytes + 1), sha256: "00") == .failed("too_large"))
    assert(receiver.begin(transferId: "zero", size: 0, sha256: "00") == .failed("too_large"))

    var chunkedFont = makeTestSfnt(family: "Lato")
    chunkedFont.append(Data(repeating: 0, count: SubtitleFontLimits.chunkBytes))
    let expectedSha = SubtitleFontLibrary.sha256Hex(chunkedFont)
    assert(receiver.begin(transferId: "t1", size: Int64(chunkedFont.count), sha256: expectedSha) == .ack(0))
    // Out-of-order offset aborts transfer
    assert(receiver.chunk(transferId: "t1", offset: 12, base64: Data([1, 2, 3]).base64EncodedString()) == .failed("invalid_chunk"))
    assert(receiver.end(transferId: "t1") == .failed("unknown_transfer"))

    // Proper chunked transfer
    assert(receiver.begin(transferId: "t2", size: Int64(chunkedFont.count), sha256: expectedSha) == .ack(0))
    var off = 0
    while off < chunkedFont.count {
        let end = min(off + SubtitleFontLimits.chunkBytes, chunkedFont.count)
        let b64 = chunkedFont[off..<end].base64EncodedString()
        assert(receiver.chunk(transferId: "t2", offset: off, base64: b64) == .ack(end))
        off = end
    }
    assert(receiver.end(transferId: "t2") == .installed("Lato"))
    assert(library.families().contains("Lato"))

    // 30 MiB library cap
    let capTemp = FileManager.default.temporaryDirectory
        .appendingPathComponent("playbridge-font-cap-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: capTemp) }
    let capLibrary = SubtitleFontLibrary(baseDirectory: capTemp, registerWithCoreText: false)
    let nineMb = Data(repeating: 0, count: 9 * 1024 * 1024)
    for fam in ["A", "B", "C"] {
        assert(capLibrary.add(makeTestSfnt(family: fam) + nineMb) == .added(fam))
    }
    assert(capLibrary.add(makeTestSfnt(family: "D") + nineMb) == .failed("font_limit"))
    assert(capLibrary.add(makeTestSfnt(family: "D")) == .added("D"))

    // 4. SubtitleStyleStore single source of truth + removeFont reverts style
    let suiteName = "playbridge-style-test-\(UUID().uuidString)"
    let isolatedDefaults = UserDefaults(suiteName: suiteName)!
    defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
    MainActor.assumeIsolated {
        let store = SubtitleStyleStore(
            defaults: isolatedDefaults,
            fontLibrary: library,
            observeUserDefaults: false
        )
        let applied = store.applyFromPhoneJSON([
            "type": "subtitle_style",
            "size": "extra_large",
            "background": "translucent",
            "edge": "shadow",
            "font": "custom",
            "customFont": "Lato",
            "overrideStyled": true,
        ])
        assert(applied.changed)
        assert(store.style.size == .extraLarge)
        assert(store.style.background == .dim)
        assert(store.style.edge == .dropShadow)
        assert(store.style.font == .custom)
        assert(store.style.customFont == "Lato")
        assert(store.style.overrideStyled)
        assert(isolatedDefaults.string(forKey: "subtitle_size") == "extra_large")
        assert(isolatedDefaults.string(forKey: "subtitle_bg") == "translucent")

        assert(store.removeFont("Lato"))
        assert(store.style.font == .default)
        assert(store.style.customFont == nil)
        assert(isolatedDefaults.string(forKey: "subtitle_font") == "default")
    }

    print("PASS: device-round7 subtitle style parity, sfnt validation, chunk transfer and font library")
}

private func runDevice8MPVRecoveryAndFontValidationTests() {
    // 1. Lavf reconnect options cover stream + demuxer and exclude reconnect_at_eof
    let opts = MPVLavfReconnectOptions.value
    assert(opts.contains("reconnect=1"))
    assert(!opts.contains("reconnect_streamed"), "gzip playlists of unknown length must end normally")
    assert(opts.contains("reconnect_on_network_error=1"))
    assert(opts.contains("reconnect_on_http_error"))
    assert(opts.contains("reconnect_max_retries=3"))
    assert(!opts.contains("reconnect_at_eof"))

    // 2. Silent freeze (paused-for-cache=false, core-idle=false) still reloads and escalates within budget
    var r = PlaybackFreezeRecovery()
    r.resetForNewItem(initialPosition: 0)
    assert(r.sample(now: 1, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 6.0, bufferedAhead: 10) == .none)
    assert(r.sample(now: 2, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 6.3, bufferedAhead: 10) == .none)
    // Position stops at 6.3 even though buffering == false
    assert(r.sample(now: 3, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 6.3, bufferedAhead: 10) == .none)
    assert(r.sample(now: 4, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 6.3, bufferedAhead: 10) == .none)
    // At freezeSince + 15s -> triggers auto-reload at lastGoodPosition (6.3)
    assert(r.sample(now: 18, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 6.3, bufferedAhead: 10) == .none)
    let reloadAction = r.sample(now: 19, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 6.3, bufferedAhead: 10)
    assert(reloadAction == .reloadAt(6.3))
    // Reloading causes position to drop transiently to 0 -> must NOT clear the stall deadline
    assert(r.sample(now: 20, buffering: true, playbackRequested: true, hasFirstFrame: false, eofReached: false, position: 0.0, bufferedAhead: 0) == .none)
    // Even if it stalls past the 2nd reload delay, cumulative stall budget (45s from t=4) fires presentStall
    _ = r.sample(now: 35, buffering: true, playbackRequested: true, hasFirstFrame: false, eofReached: false, position: 6.3, bufferedAhead: 0)
    assert(r.sample(now: 49, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 6.3, bufferedAhead: 0) == .presentStall)

    // 3. Forward progress after recovery clears the stall/recovery episode cleanly
    var r2 = PlaybackFreezeRecovery()
    r2.resetForNewItem(initialPosition: 0)
    _ = r2.sample(now: 1, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: 10)
    _ = r2.sample(now: 2, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: 10)
    _ = r2.sample(now: 3, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: 10)
    assert(r2.sample(now: 18, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: 10) == .reloadAt(10.0))
    _ = r2.sample(now: 20, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 11.5, bufferedAhead: 10)
    _ = r2.sample(now: 21, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 12.5, bufferedAhead: 10)
    // Later in the stream at t=100 -> 130, should NOT prematurely stall from the earlier cleared episode
    _ = r2.sample(now: 100, buffering: true, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 80.0, bufferedAhead: 0)
    assert(r2.sample(now: 115, buffering: true, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 80.0, bufferedAhead: 0) == .reloadAt(80.0))

    // 4. Silent eofReached mid-stream triggers quick recovery
    var r3 = PlaybackFreezeRecovery()
    r3.resetForNewItem(initialPosition: 0)
    _ = r3.sample(now: 1, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 12.0, bufferedAhead: 0)
    _ = r3.sample(now: 2, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: true, position: 12.0, bufferedAhead: 0)
    assert(r3.sample(now: 5, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: true, position: 12.0, bufferedAhead: 0) == .reloadAt(12.0))

    // 5. Premature VOD EOF vs natural VOD end vs live stream vs short-file declared-duration mismatch
    var r4 = PlaybackFreezeRecovery()
    r4.resetForNewItem(initialPosition: 0)
    assert(r4.evaluateEndOfFile(reasonIsEOF: true, duration: 3620, position: 1376, hadTruncationOrNetworkError: true) == .reloadAt(1376))
    assert(r4.evaluateEndOfFile(reasonIsEOF: true, duration: 3620, position: 1376, hadTruncationOrNetworkError: true) == .reloadAt(1376))
    assert(r4.evaluateEndOfFile(reasonIsEOF: true, duration: 3620, position: 1376, hadTruncationOrNetworkError: true) == .presentFailure)
    // Complete file whose actual content ends early with no truncation/network error simply ends cleanly
    var rNoTrunc = PlaybackFreezeRecovery()
    rNoTrunc.resetForNewItem(initialPosition: 0)
    assert(rNoTrunc.evaluateEndOfFile(reasonIsEOF: true, duration: 40, position: 6.0, hadTruncationOrNetworkError: false) == .naturalEOF)
    var r5 = PlaybackFreezeRecovery()
    assert(r5.evaluateEndOfFile(reasonIsEOF: true, duration: 40, position: 39.2) == .naturalEOF)
    assert(r5.evaluateEndOfFile(reasonIsEOF: true, duration: 10, position: 2.0) == .naturalEOF)
    assert(r5.evaluateEndOfFile(reasonIsEOF: true, duration: 0, position: 120) == .naturalEOF)

    // 5b. Slow buffering with growing cache for 40 s causes NO reload; flat cache reloads at 15 s
    var rSlow = PlaybackFreezeRecovery()
    rSlow.resetForNewItem(initialPosition: 0)
    assert(rSlow.sample(now: 0, buffering: false, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: 0.0) == .none)
    for t in 1...40 {
        assert(rSlow.sample(now: Double(t), buffering: true, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: Double(t) * 0.2) == .none)
    }
    var rFlat = PlaybackFreezeRecovery()
    rFlat.resetForNewItem(initialPosition: 0)
    assert(rFlat.sample(now: 0, buffering: true, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: 1.0) == .none)
    assert(rFlat.sample(now: 14, buffering: true, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: 1.0) == .none)
    assert(rFlat.sample(now: 15, buffering: true, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 10.0, bufferedAhead: 1.0) == .reloadAt(10.0))

    // 5b2. Per-item hard cap of 6 reloads even when playback makes 2+ seconds progress between cuts
    var rCap = PlaybackFreezeRecovery()
    rCap.resetForNewItem(initialPosition: 0)
    for i in 0..<PlaybackFreezeRecovery.maxTotalRecoveries {
        let pos = Double(10 + i * 5)
        assert(rCap.evaluateEndOfFile(reasonIsEOF: true, duration: 1000, position: pos, hadTruncationOrNetworkError: true) == .reloadAt(pos))
    }
    assert(rCap.totalRecoveries == PlaybackFreezeRecovery.maxTotalRecoveries)
    // Seek or pause/unpause must preserve totalRecoveries
    rCap.resetForPositionChange(initialPosition: 80)
    assert(rCap.totalRecoveries == PlaybackFreezeRecovery.maxTotalRecoveries)
    assert(rCap.evaluateEndOfFile(reasonIsEOF: true, duration: 1000, position: 80, hadTruncationOrNetworkError: true) == .presentFailure)
    // A 7th stall via sample() after progress also surfaces failure immediately at reload delay
    assert(rCap.sample(now: 1, buffering: true, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 85.0, bufferedAhead: 0) == .none)
    assert(rCap.sample(now: 16, buffering: true, playbackRequested: true, hasFirstFrame: true, eofReached: false, position: 85.0, bufferedAhead: 0) == .presentStall)
    // New item / Try again clears the cap
    rCap.resetForNewItem(initialPosition: 85.0)
    assert(rCap.totalRecoveries == 0)
    assert(rCap.evaluateEndOfFile(reasonIsEOF: true, duration: 1000, position: 85, hadTruncationOrNetworkError: true) == .reloadAt(85))

    // 5c. PlaybackFailureLogState keeps truncation signal sticky across trailing buffered playback
    var logs = PlaybackFailureLogState()
    logs.beginFile()
    assert(!logs.sawTruncationOrNetworkError)
    logs.record(prefix: "ffmpeg", level: 20, text: "mov,mp4,m4a,3gp,3g2,mj2: stream 0, offset 0x156c7c0e: partial file")
    logs.positionChanged(6.3)
    assert(logs.sawTruncationOrNetworkError)
    logs.beginFile()
    assert(!logs.sawTruncationOrNetworkError)

    // 6. CoreText pre-write font validation rejects header+name with corrupt glyph tables
    #if canImport(CoreText)
    let corruptTemp = FileManager.default.temporaryDirectory
        .appendingPathComponent("playbridge-corrupt-font-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: corruptTemp) }
    let strictLib = SubtitleFontLibrary(baseDirectory: corruptTemp)
    let minimalNameOnly = makeMinimalTestSfnt(family: "MinimalNameOnly")
    assert(SubtitleFontParser.readFontFamily(minimalNameOnly) == "MinimalNameOnly")
    assert(strictLib.add(minimalNameOnly) == .failed("invalid_font"))

    let corruptGlyphFont = makeTestSfnt(family: "FakeCorruptGlyphs", corruptGlyphTables: true)
    assert(SubtitleFontParser.readFontFamily(corruptGlyphFont) == "FakeCorruptGlyphs")
    assert(strictLib.add(corruptGlyphFont) == .failed("invalid_font"))
    assert(strictLib.families().isEmpty)
    let fontDir = corruptTemp.appendingPathComponent("subtitle-fonts", isDirectory: true)
    let stored = (try? FileManager.default.contentsOfDirectory(atPath: fontDir.path)) ?? []
    assert(stored.filter { $0.hasSuffix(".ttf") || $0.hasSuffix(".otf") }.isEmpty)

    let validFont = makeTestSfnt(family: "ValidRound8Font")
    assert(strictLib.add(validFont) == .added("ValidRound8Font"))
    assert(strictLib.families() == ["ValidRound8Font"])
    #endif

    print("PASS: device-round8 mpv lavf/freeze recovery and CoreText invalid font rejection")
}

private func runPreferredLanguageTests() {
    // 1. Parsing and validation: 2-3 letters, optional script/region, rejecting invalid values
    assert(TrackLanguagePolicy.normalizedCode("en") == "en")
    assert(TrackLanguagePolicy.normalizedCode(" EN ") == "en")
    assert(TrackLanguagePolicy.normalizedCode("eng") == "en")
    assert(TrackLanguagePolicy.normalizedCode("fre") == "fr")
    assert(TrackLanguagePolicy.normalizedCode("fra") == "fr")
    assert(TrackLanguagePolicy.normalizedCode("por") == "pt")
    assert(TrackLanguagePolicy.normalizedCode("pt-BR") == "pt-BR")
    assert(TrackLanguagePolicy.normalizedCode("pt_br") == "pt-BR")
    assert(TrackLanguagePolicy.normalizedCode("zh-Hans") == "zh-Hans")
    assert(TrackLanguagePolicy.normalizedCode("es-419") == "es-419")

    for invalid in [
        nil, "", "   ", "a", "abcd", "english", "french", "12", "123",
        "und", "mul", "zxx", "mis", "off", "xyz",
        "en-", "-en", "en--US", "en-1", "en-USA", "en-US-GB",
        "https://example.com/en"
    ] {
        assert(TrackLanguagePolicy.normalizedCode(invalid) == nil, "Expected nil for invalid code: \(String(describing: invalid))")
    }

    // 2. Priority: saved choice > cast language > device locale (audio)
    let audioCandidates: [TrackLanguagePolicy.TrackCandidate] = [
        .init(id: 1, name: "Japanese", language: "jpn"),
        .init(id: 2, name: "English 5.1", language: "en-US"),
        .init(id: 3, name: "French", language: "fra"),
        .init(id: 4, name: "Portuguese (Brazil)", language: "pt-BR"),
        .init(id: 5, name: "Portuguese (Portugal)", language: "pt-PT"),
        .init(id: 6, name: "Director Commentary", language: "en"),
    ]
    // Saved choice wins over cast and device locale
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates,
        saved: .init(language: "en", name: "Director Commentary"),
        castLanguage: "fr",
        deviceLanguages: ["ja"]
    )?.id == 6)
    // Saved language wins even if track display name changed between episodes/engines
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates,
        saved: .init(language: "pt-BR", name: "Old Release Name"),
        castLanguage: "fr",
        deviceLanguages: ["en"]
    )?.id == 4)
    // Cast language wins over device locale when no saved choice exists
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates,
        saved: .init(),
        castLanguage: "fr",
        deviceLanguages: ["en-US", "ja"]
    )?.id == 3)
    // Cast regional code prefers exact region first, falls back to base language
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates,
        saved: .init(),
        castLanguage: "pt-BR",
        deviceLanguages: ["en"]
    )?.id == 4)
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: [
            .init(id: 10, name: "English", language: "en"),
            .init(id: 11, name: "Portuguese", language: "por"),
        ],
        saved: .init(),
        castLanguage: "pt-BR",
        deviceLanguages: ["en"]
    )?.id == 11)
    // Missing/invalid cast language falls back to device locale
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates,
        saved: .init(),
        castLanguage: "invalid-lang",
        deviceLanguages: ["fr-CA", "en"]
    )?.id == 3)
    // Missing cast language & non-matching device locale returns nil (retains default)
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates,
        saved: .init(),
        castLanguage: nil,
        deviceLanguages: ["ko"]
    ) == nil)

    // 3. Priority: saved Off > saved choice > cast language > keepDefault (subtitles)
    let subtitleCandidates: [TrackLanguagePolicy.TrackCandidate] = [
        .init(id: 1, name: "English (Forced)", language: "en", isForced: true),
        .init(id: 2, name: "English (SDH)", language: "en", isAccessibility: true),
        .init(id: 3, name: "English", language: "eng"),
        .init(id: 4, name: "French (Forced)", language: "fr", isForced: true),
        .init(id: 5, name: "French", language: "fra"),
    ]
    // Saved Off overrides cast preferredSubtitleLanguage
    assert(TrackLanguagePolicy.resolveSubtitleTrack(
        candidates: subtitleCandidates,
        saved: .init(isOff: true),
        castLanguage: "fr"
    ) == .off)
    // Saved subtitle choice overrides cast preferredSubtitleLanguage
    assert(TrackLanguagePolicy.resolveSubtitleTrack(
        candidates: subtitleCandidates,
        saved: .init(language: "en", name: "English (SDH)"),
        castLanguage: "fr"
    ) == .track(subtitleCandidates[1]))
    // Cast language turns on matching non-forced subtitle over forced track
    assert(TrackLanguagePolicy.resolveSubtitleTrack(
        candidates: subtitleCandidates,
        saved: .init(),
        castLanguage: "fr"
    ) == .track(subtitleCandidates[4]))
    assert(TrackLanguagePolicy.resolveSubtitleTrack(
        candidates: subtitleCandidates,
        saved: .init(),
        castLanguage: "en"
    ) == .track(subtitleCandidates[2]))
    // Without cast subtitle language (or invalid value), keeps default behavior
    assert(TrackLanguagePolicy.resolveSubtitleTrack(
        candidates: subtitleCandidates,
        saved: .init(),
        castLanguage: nil
    ) == .keepDefault)
    assert(TrackLanguagePolicy.resolveSubtitleTrack(
        candidates: subtitleCandidates,
        saved: .init(),
        castLanguage: "not-valid"
    ) == .keepDefault)

    // 4. Per-item languages in a playlist: items do not inherit previous item's cast languages
    let playlistStore = PlaylistStore()
    var ep1 = Playbridge_PlayPayload()
    ep1.preferredAudioLanguage = TrackLanguagePolicy.normalizedCode("fr")
    ep1.preferredSubtitleLanguage = TrackLanguagePolicy.normalizedCode("fr")
    var ep2 = Playbridge_PlayPayload()
    ep2.preferredAudioLanguage = TrackLanguagePolicy.normalizedCode("ja")
    ep2.preferredSubtitleLanguage = TrackLanguagePolicy.normalizedCode("invalid")
    let ep3 = Playbridge_PlayPayload()
    assert(playlistStore.setPlaylist(items: [ep1, ep2, ep3], startIndex: 0))
    let item1 = playlistStore.currentItem!
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates, saved: .init(),
        castLanguage: item1.preferredAudioLanguage, deviceLanguages: ["en"]
    )?.id == 3)
    assert(TrackLanguagePolicy.resolveSubtitleTrack(
        candidates: subtitleCandidates, saved: .init(),
        castLanguage: item1.preferredSubtitleLanguage
    ) == .track(subtitleCandidates[4]))
    let item2 = playlistStore.next()!
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates, saved: .init(),
        castLanguage: item2.preferredAudioLanguage, deviceLanguages: ["en"]
    )?.id == 1)
    assert(TrackLanguagePolicy.resolveSubtitleTrack(
        candidates: subtitleCandidates, saved: .init(),
        castLanguage: item2.preferredSubtitleLanguage
    ) == .keepDefault)
    let item3 = playlistStore.next()!
    assert(item3.preferredAudioLanguage == nil && item3.preferredSubtitleLanguage == nil)
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: audioCandidates, saved: .init(),
        castLanguage: item3.preferredAudioLanguage, deviceLanguages: ["en-US"]
    )?.id == 2)

    // 5. mpv option and pending external subtitle mapping
    let mpvLangs1 = MPVAudioPolicy.languageOptions(
        savedAudioLanguage: nil,
        castAudioLanguage: "pt-BR",
        savedSubtitleLanguage: nil,
        castSubtitleLanguage: "fr",
        subtitlesOff: false,
        deviceLanguages: ["en-US"]
    )
    assert(mpvLangs1.alang == "pt-BR,pt,en-US,en")
    assert(mpvLangs1.slang == "fr")
    assert(mpvLangs1.sid == "auto")
    assert(MPVAudioPolicy.loadArguments(
        path: "https://example.test/ep1.mkv",
        isPreBuffering: false,
        sid: mpvLangs1.sid
    ) == ["loadfile", "https://example.test/ep1.mkv", "replace", "-1", "aid=auto,mute=no,sid=auto"])

    // Next item with no cast languages clears alang/slang
    let mpvLangs2 = MPVAudioPolicy.languageOptions(
        savedAudioLanguage: nil,
        castAudioLanguage: nil,
        savedSubtitleLanguage: nil,
        castSubtitleLanguage: nil,
        subtitlesOff: false,
        deviceLanguages: ["en-US"]
    )
    assert(mpvLangs2.alang == "" && mpvLangs2.slang == "" && mpvLangs2.sid == "auto")

    // Saved choice wins in mpv options, and subtitlesOff forces sid=no & empty slang
    let mpvLangs3 = MPVAudioPolicy.languageOptions(
        savedAudioLanguage: "es",
        castAudioLanguage: "fr",
        savedSubtitleLanguage: nil,
        castSubtitleLanguage: "fr",
        subtitlesOff: true,
        deviceLanguages: ["en"]
    )
    assert(mpvLangs3.alang == "es,fr,en" && mpvLangs3.slang == "" && mpvLangs3.sid == "no")

    // Pending sender external subtitle selection:
    // - Preferred subtitle language wins over "first subtitle" when matching external exists and no embedded matches
    let extSubs = [
        ItemSubtitle(url: "https://subs.test/en.vtt", label: "English", language: "en"),
        ItemSubtitle(url: "https://subs.test/fr.vtt", label: "French", language: "fr"),
    ]
    let pickedPreferredExt = TrackLanguagePolicy.pickPendingExternalSubtitle(
        subtitles: extSubs,
        hasMatchingEmbeddedTrack: false,
        saved: .init(),
        castSubtitleLanguage: "fr"
    )
    assert(pickedPreferredExt?.subtitle.url == "https://subs.test/fr.vtt" && pickedPreferredExt?.flag == "select")

    // - When embedded track already matches preferred language, first sender subtitle keeps auto-attach
    let keptFirstAuto = TrackLanguagePolicy.pickPendingExternalSubtitle(
        subtitles: extSubs,
        hasMatchingEmbeddedTrack: true,
        saved: .init(),
        castSubtitleLanguage: "fr"
    )
    assert(keptFirstAuto?.subtitle.url == "https://subs.test/en.vtt" && keptFirstAuto?.flag == "auto")

    // - Without preferred language, first sender subtitle keeps auto-attach
    let defaultFirstAuto = TrackLanguagePolicy.pickPendingExternalSubtitle(
        subtitles: extSubs,
        hasMatchingEmbeddedTrack: false,
        saved: .init(),
        castSubtitleLanguage: nil
    )
    assert(defaultFirstAuto?.subtitle.url == "https://subs.test/en.vtt" && defaultFirstAuto?.flag == "auto")

    // 6. AVPlayer option matching (extendedLanguageTag + locale + chapters + external catalog fallback)
    let avAudioCandidates: [TrackLanguagePolicy.TrackCandidate] = [
        .init(id: 0, name: "Japanese", language: "jpn", secondaryLanguage: "ja_JP"),
        .init(id: 1, name: "Portuguese", language: nil, secondaryLanguage: "pt_BR"),
    ]
    assert(TrackLanguagePolicy.resolveAudioTrack(
        candidates: avAudioCandidates,
        saved: .init(),
        castLanguage: "pt-BR",
        deviceLanguages: ["en-US"]
    )?.id == 1)
    assert(TrackLanguagePolicy.preferredChapterLanguages(
        savedAudioLanguage: "es",
        castAudioLanguage: "fr",
        deviceLanguages: ["en-US", "ja"]
    ) == ["es", "fr", "en-US", "ja"])
    let extCatalog = ExternalSubtitleCatalog(subtitles: extSubs)
    assert(TrackLanguagePolicy.pickExternalSubtitle(options: extCatalog.options, castSubtitleLanguage: "fr")?.url == "https://subs.test/fr.vtt")
    assert(TrackLanguagePolicy.pickExternalSubtitle(options: extCatalog.options, castSubtitleLanguage: "de") == nil)

    // 7. BookmarkQueueItemPayload backward compatibility and preservation
    let legacyBookmarkJSON = """
    {"url":"https://cdn.test/v.mp4","title":"Old","headers":null,"subtitles":[],"artworkURL":null,"mediaKind":null,"startPositionMs":null}
    """.data(using: .utf8)!
    let decodedLegacyBookmark = try! JSONDecoder().decode(BookmarkQueueItemPayload.self, from: legacyBookmarkJSON)
    assert(decodedLegacyBookmark.preferredAudioLanguage == nil && decodedLegacyBookmark.preferredSubtitleLanguage == nil)

    print("PASS: preferred audio/subtitle parsing, priority, per-item isolation, mpv/AVPlayer matching and bookmarks")
}
