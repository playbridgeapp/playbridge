import AVFoundation
import Foundation

/// The native player keeps playing when the website unlinks. Only the website's
/// authority and callbacks are detached; closing the player saves its final state.
@MainActor final class WebsitePhonePlayback {
    let session: PlaybackSession
    private(set) var items: [[String: Any]]
    private(set) var index: Int
    private var event: ((String, [String: Any]) -> Void)?
    private var tickTimer: Timer?
    private var advanceTask: Task<Void, Never>?
    private var subtitleTask: Task<Void, Never>?
    private var closed = false
    private var ended = false
    private var endOfList = false
    private var changingItem = false
    private var finalState: [String: Any]?
    private var cues: [(start: Double, end: Double, text: String)] = []

    private init(request: PageCastRequest, media: RoutedStream, alternativeFactory: (() -> PhoneAlternativePlaybackEngine?)?,
                 event: @escaping (String, [String: Any]) -> Void) {
        items = request.items; index = request.startIndex; self.event = event
        let item = request.items[request.startIndex]
        session = PlaybackSession(media: media, route: .phone, contentType: item["contentType"] as? String, initialOrientation: request.initialOrientation, alternativeFactory: alternativeFactory, prepare: {
            try await Self.prepare(item)
        })
        session.onWebsiteClose = { [weak self] in self?.close() }
        session.onWebsiteSubtitleSelection = { [weak self] in self?.selectSubtitle($0) }
        session.onSubtitleTimingChange = { [weak self] in self?.tick() }
        session.onWebsiteJump = { [weak self] in self?.navigate(to: $0) }
        updateTracks()
        updateQueue()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        session.onPlaybackEnd = { [weak self] in
            guard let self, !self.closed else { return }
            self.ended = true
            self.updateQueue()
            self.event?("statechange", self.snapshot())
            self.advanceIfAvailable()
        }
    }

    static func start(_ request: PageCastRequest, alternativeFactory: (() -> PhoneAlternativePlaybackEngine?)? = nil,
                      event: @escaping (String, [String: Any]) -> Void) async throws -> WebsitePhonePlayback {
        let item = request.items[request.startIndex]
        let media = try await prepare(item)
        try Task.checkCancellation()
        let playback = WebsitePhonePlayback(request: request, media: media, alternativeFactory: alternativeFactory, event: event)
        await playback.session.replaceWebsiteMedia(media, title: item["title"] as? String ?? "", resumeMs: item["start_position_ms"] as? Int ?? 0, contentType: item["contentType"] as? String, posterURL: posterURL(item), autoplay: false)
        do { try Task.checkCancellation() }
        catch { playback.session.close(); throw error }
        return playback
    }

    /// The item's landscape backdrop, else its poster or artwork. These URLs were checked with the
    /// request (private addresses need the user's grant), so the player may load them.
    static func posterURL(_ item: [String: Any]) -> URL? {
        guard let metadata = item["visualMetadata"] as? [String: Any] else { return nil }
        for key in ["backdropUrl", "posterUrl", "artworkUrl"] {
            if let text = metadata[key] as? String, let url = URL(string: text),
               let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" { return url }
        }
        return nil
    }

    /// The coordinator tags each item with the origins approved for it; untagged items get public addresses only.
    static func allowedPrivateOrigins(_ item: [String: Any]) -> [String] { item["allowedPrivateOrigins"] as? [String] ?? [] }

    private static func prepare(_ item: [String: Any]) async throws -> RoutedStream {
        guard (item["mediaKind"] as? String ?? "video") != "image" else { throw PageCastError(code: "unsupported_target") }
        PhonePlaybackLog.log("website item: \(PhonePlaybackLog.describe(item["url"] as? String ?? "")) "
            + "type=\(item["contentType"] as? String ?? "none") kind=\(item["mediaKind"] as? String ?? "video") "
            + "headers=\(PhonePlaybackLog.headerNames(item["headers"] as? [String: String] ?? [:])) "
            + "subtitles=\((item["subtitles"] as? [String] ?? []).count)+\((item["subtitleResources"] as? [[String: Any]] ?? []).count)")
        return try await StreamRouteService.website(allowedPrivateOrigins: allowedPrivateOrigins(item), local: true)
            .prepareWebsite(url: item["url"] as! String, headers: item["headers"] as? [String: String] ?? [:],
                            contentType: item["contentType"] as? String)
    }

    func snapshot() -> [String: Any] {
        if let finalState { return finalState }
        let position = session.positionSeconds
        let duration = session.durationSeconds
        return ["currentIndex": index, "totalCount": items.count, "closed": closed, "finished": ended && endOfList && index == items.count - 1,
                "title": items[index]["title"] as? String ?? "",
                "state": ended ? "ended" : (session.isPlaying ? "playing" : "paused"),
                "positionMs": position.isFinite ? Int64(max(0, min(position, Double(Int64.max / 2000))) * 1000) : 0,
                "durationMs": duration.isFinite ? Int64(max(0, min(duration, Double(Int64.max / 2000))) * 1000) : 0]
    }
    private func tick() {
        guard !closed, !changingItem else { return }
        let caption = WebsiteCaptionParser.caption(cues, position: session.positionSeconds, delay: session.subtitleDelay)
        if caption != session.websiteCaption { session.websiteCaption = caption }
    }
    func append(_ supplied: [[String: Any]], endOfList: Bool) {
        guard !closed else { return }
        items += supplied; self.endOfList = endOfList
        updateQueue(); advanceIfAvailable()
    }
    private func updateQueue() {
        session.websiteQueueTitles = items.enumerated().map { $0.element["title"] as? String ?? "Episode \($0.offset + 1)" }
        session.websiteQueueIndex = index
        session.websiteQueueChangingItem = changingItem
        session.websiteWaitingForNext = !closed && ended && !endOfList && index + 1 >= items.count
    }
    func jump(_ selected: Int) async throws {
        guard !closed, items.indices.contains(selected), !changingItem else { throw PageCastError(code: "stale_request") }
        changingItem = true; session.websiteQueueError = nil; updateQueue()
        defer { changingItem = false; updateQueue() }
        let item = items[selected]
        let media = try await Self.prepare(item)
        try Task.checkCancellation()
        guard !closed else { throw PageCastError(code: "session_ended") }
        // Native next/previous bypass the page jump operation. Flush the old
        // identity and position before switching, just as EOF does.
        if !ended { event?("statechange", snapshot()) }
        guard !closed else { throw PageCastError(code: "session_ended") }
        index = selected; ended = false; updateTracks(); updateQueue()
        await session.replaceWebsiteMedia(media, title: item["title"] as? String ?? "", resumeMs: item["start_position_ms"] as? Int ?? 0,
            contentType: item["contentType"] as? String, posterURL: Self.posterURL(item),
            prepare: { try await Self.prepare(item) })
    }
    /// Swaps the whole queue and starts at the new request's start item, keeping this player on screen.
    func replace(_ request: PageCastRequest) async throws {
        guard !closed, !changingItem, request.items.indices.contains(request.startIndex) else { throw PageCastError(code: "stale_request") }
        changingItem = true; session.websiteQueueError = nil; updateQueue()
        defer { changingItem = false; updateQueue() }
        let item = request.items[request.startIndex]
        let media = try await Self.prepare(item)
        try Task.checkCancellation()
        guard !closed else { throw PageCastError(code: "session_ended") }
        // Flush the old identity and position before switching, just as a jump does.
        if !ended { event?("statechange", snapshot()) }
        guard !closed else { throw PageCastError(code: "session_ended") }
        items = request.items; index = request.startIndex; ended = false; endOfList = false
        updateTracks(); updateQueue()
        await session.replaceWebsiteMedia(media, title: item["title"] as? String ?? "", resumeMs: item["start_position_ms"] as? Int ?? 0,
            contentType: item["contentType"] as? String, posterURL: Self.posterURL(item),
            prepare: { try await Self.prepare(item) })
    }
    private func advanceIfAvailable() {
        guard ended, index + 1 < items.count else { return }
        navigate(to: index + 1)
    }
    private func navigate(to selected: Int) {
        guard !closed, !changingItem, advanceTask == nil, items.indices.contains(selected), selected != index else { return }
        advanceTask = Task { [weak self] in
            guard let self else { return }
            defer { advanceTask = nil }
            do { try await jump(selected) }
            catch {
                if !Task.isCancelled && !closed {
                    session.websiteQueueError = "Couldn’t load this episode. Choose it again in the queue to retry."
                }
            }
        }
    }
    func detach() {
        event = nil
        // Delivered items remain navigable, but there is no page authority to resolve more.
        endOfList = true; updateQueue()
    }
    private func close() {
        guard !closed else { return }
        var state = snapshot(); state["closed"] = true
        if !ended { state["state"] = "stopped" }
        finalState = state; closed = true
        updateQueue(); session.onWebsiteJump = nil
        event?("statechange", state)
        advanceTask?.cancel(); subtitleTask?.cancel()
        tickTimer?.invalidate(); tickTimer = nil
    }
    private func updateTracks() {
        subtitleTask?.cancel(); cues = []; session.websiteCaption = ""; session.websiteSubtitleIndex = nil
        let item = items[index]
        let resources = item["subtitleResources"] as? [[String: Any]] ?? []
        var urls = item["subtitles"] as? [String] ?? []
        for resource in resources { if let url = resource["url"] as? String, !urls.contains(url) { urls.append(url) } }
        session.websiteSubtitleLanguages = urls.map { url in resources.first { $0["url"] as? String == url }?["language"] as? String }
        session.websiteSubtitleTracks = urls.enumerated().map { offset, url in
            let resource = resources.first { $0["url"] as? String == url }
            return (url, resource?["label"] as? String ?? resource?["language"] as? String ?? "Subtitle \(offset + 1)")
        }
        PhonePlaybackLog.log("website subtitles: \(session.websiteSubtitleTracks.count) track(s) languages=\(session.websiteSubtitleLanguages.map { $0 ?? "?" })")
        session.applyPreferredTracks()
    }
    private func selectSubtitle(_ selected: Int?) {
        if selected != nil { session.alternativeEngine?.selectSubtitle(nil) }
        subtitleTask?.cancel(); cues = []; session.websiteCaption = ""; session.websiteSubtitleError = nil
        session.websiteSubtitleIndex = selected
        PhonePlaybackLog.log("website subtitle selected: \(selected.map(String.init) ?? "off")")
        guard let selected, session.websiteSubtitleTracks.indices.contains(selected) else { return }
        let raw = session.websiteSubtitleTracks[selected].url
        let resource = (items[index]["subtitleResources"] as? [[String: Any]] ?? []).first { $0["url"] as? String == raw }
        let headers = resource?["headers"] as? [String: String] ?? [:]
        let origins = Self.allowedPrivateOrigins(items[index])
        subtitleTask = Task { [weak self] in
            guard let self else { return }
            let client = URLSession(configuration: .ephemeral, delegate: WebsiteCaptionRedirectPolicy(), delegateQueue: nil)
            defer { client.invalidateAndCancel() }
            do {
                // Fetch through the checked proxy; it carries the subtitle's headers and validates redirects.
                let routed = try await StreamRouteService.website(allowedPrivateOrigins: origins, local: true)
                    .prepareWebsite(url: raw, headers: headers, contentType: nil)
                var request = URLRequest(url: routed.url); request.timeoutInterval = 30
                defer { withExtendedLifetime(routed.registration) {} }
                let (bytes, response) = try await client.bytes(for: request)
                guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode) else { throw PageCastError(code: "network_unavailable") }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < 8 * 1024 * 1024 else { throw PageCastError(code: "resource_limit") }
                    data.append(byte)
                }
                try Task.checkCancellation()
                let parsed = WebsiteCaptionParser.parse(String(data: data, encoding: .utf8) ?? "")
                PhonePlaybackLog.log("website subtitle fetched: \(PhonePlaybackLog.describe(raw)) HTTP \(response.statusCode) "
                    + "bytes=\(data.count) cues=\(parsed.count) starts=\(String(data: data.prefix(12), encoding: .utf8).map { PhonePlaybackLog.redact($0) ?? "?" } ?? "binary")")
                guard !parsed.isEmpty else { throw PageCastError(code: "invalid_request") }
                guard !closed else { return }
                cues = parsed; tick()
            } catch {
                PhonePlaybackLog.log("website subtitle failed: \(PhonePlaybackLog.describe(raw)) \(type(of: error))")
                if !Task.isCancelled { session.websiteSubtitleError = "Couldn’t load this subtitle. Choose another track." }
            }
        }
    }
    deinit {
        advanceTask?.cancel(); subtitleTask?.cancel()
        tickTimer?.invalidate()
    }
}

/// Credentialed caption requests never follow an unvalidated redirect.
private final class WebsiteCaptionRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
