import Foundation
import Combine
import CoreFoundation

private final class FakePage: PageCastSource {
    var pageCastDocumentID = UUID()
    var pageCastOrigin: String? = "https://site.example"
    var pageCastTitle = "Website title"
    var pageCastCanRequest = true
    var pageCastPageURL: String? = "https://site.example/watch/7"
    var pageCastIsBridgedApp = true
    var messages: [[String: Any]] = []
    func deliverPageCast(_ message: [String: Any], documentID: UUID) {
        precondition(documentID == pageCastDocumentID, "Must never deliver into another document")
        messages.append(message)
    }
    func reply(_ id: String) -> [String: Any]? { messages.last { $0["requestId"] as? String == id } }
    func events(_ name: String) -> [[String: Any]] { messages.filter { $0["event"] as? String == name } }
}

private final class FakeTransport: PageCastTransport {
    var localState: [String: Any]?
    var localOpens = 0
    var localPreparation: (() async -> Void)?
    var localAppends = 0
    var localReplaces: [PageCastRequest] = []
    var localDetached = 0
    var localCommits = 0
    var localCancellation = 0
    var localFinishedSupply = false
    var externalOpens = 0
    var phoneFetchedItems: [[String: Any]] = []
    var playbackKind = "native"
    var playbackDestination: [String: Any] {
        if partySelected { return ["id": "watch_party:room-1", "name": "Watch party", "kind": "external", "connected": true] }
        return ["id": destinationID ?? "this-device", "name": destinationID ?? "This device", "kind": playbackKind,
         "connected": playbackKind == "local" || isConnected]
    }
    @MainActor var websiteLocalState: [String: Any]? { localState }
    @MainActor func selectWebsiteLocalDestination() { destinationID = nil; isConnected = false; playbackKind = "local" }
    @MainActor func startWebsiteLocalPlayback(_ request: PageCastRequest, event: @escaping (String, [String: Any]) -> Void) async throws {
        localOpens += 1
        phoneFetchedItems += request.items
        await localPreparation?()
        localState = ["currentIndex": request.startIndex, "positionMs": 40_000, "durationMs": 60_000, "state": "playing", "closed": false]
    }
    @MainActor func commitWebsiteLocalPlayback() { localCommits += 1 }
    @MainActor func cancelWebsiteLocalPreparation() { localCancellation += 1 }
    @MainActor func appendWebsiteLocalItems(_ items: [[String: Any]], endOfList: Bool) {
        localAppends += items.count; localFinishedSupply = endOfList; phoneFetchedItems += items
    }
    @MainActor func jumpWebsiteLocalItem(_ index: Int) async throws { localState?["currentIndex"] = index }
    @MainActor func replaceWebsiteLocalPlayback(_ request: PageCastRequest) async throws {
        localReplaces.append(request)
        phoneFetchedItems += request.items
        localState?["currentIndex"] = request.startIndex
    }
    @MainActor func detachWebsiteLocalPlayback() { localDetached += 1 }
    @MainActor func startWebsiteExternalPlayback(_ request: PageCastRequest) async throws {
        externalOpens += 1
        phoneFetchedItems += request.items
        websitePlayback = TvPlaybackStatus(state: "playing", positionMs: 10_000, durationMs: 60_000, playbackId: "external-load")
    }
    var destinationID: String? = "receiver-one"
    var isConnected = true
    var isAirPlay = false
    var isExternalReceiver = false
    var canReconnectWebsiteReceiver = false
    var websitePlayback: TvPlaybackStatus? = TvPlaybackStatus(state: "playing", positionMs: 1000, durationMs: 60000, title: "Video")
    var websitePlaylist: PlaylistUiState?
    var websiteContext = "player"
    var sends: [(request: PageCastRequest, grants: Set<String>)] = []
    var commands: [(action: String, payload: [String: Any])] = []
    var queryCount = 0
    var reconnectCount = 0
    var acceptCommands = true
    func reconnectWebsiteReceiver() { reconnectCount += 1; isConnected = true }
    var castOrigins: [CastOrigin] = []
    func noteCastOrigin(_ origin: CastOrigin) { castOrigins.append(origin) }
    func sendWebsitePlaylist(_ request: PageCastRequest, allowedPrivateOrigins: Set<String>) async throws {
        sends.append((request, allowedPrivateOrigins))
        websitePlaylist = PlaylistUiState(currentIndex: request.startIndex, totalCount: request.items.count,
            items: request.items.enumerated().map { PlaylistEpisode(index: $0.offset, title: $0.element["title"] as? String ?? "Item") })
    }
    func sendWebsiteCommand(action: String, payload: [String: Any]) -> Bool {
        guard acceptCommands else { return false }
        commands.append((action, payload))
        if action == "queue_add", let count = websitePlaylist?.totalCount {
            websitePlaylist?.totalCount += 1
            websitePlaylist?.items.append(PlaylistEpisode(index: count, title: "Added item"))
        }
        if action == "playlist_jump", let index = payload["index"] as? Int { websitePlaylist?.currentIndex = index }
        return true
    }
    func queryContext() { queryCount += 1 }
    var partySelected = false
    var partyAccepts = true
    var partySends: [PageCastRequest] = []
    @MainActor var websitePartySelected: Bool { partySelected }
    @MainActor func sendWebsiteToParty(_ request: PageCastRequest) -> Bool {
        partySends.append(request)
        return partyAccepts
    }
    var partyLinks: [FakePartyLink] = []
    var partyStartFailure: String?
    @MainActor func startWebsitePartyLink(_ request: PageCastRequest) throws -> PageCastPartyLink {
        if let partyStartFailure { throw PageCastError(code: partyStartFailure) }
        let link = FakePartyLink(request)
        partyLinks.append(link)
        return link
    }
}

@MainActor private final class FakePartyLink: PageCastPartyLink {
    var ids: [String]
    var current: Int
    var state = "connecting"
    var closed = false
    var suppressed = false
    var failure: PageCastPartyFailure?
    var availability: PageCastPartyFailure?
    var jumps: [Int] = []
    var supplied = 0
    var onChange: ((Bool) -> Void)?
    var onFinish: ((String) -> Void)?
    init(_ request: PageCastRequest) {
        ids = request.items.compactMap { $0["id"] as? String }
        current = request.startIndex
    }
    var knownIds: Set<String> { Set(ids) }
    var isDemandSuppressed: Bool { suppressed }
    func snapshot() -> PageCastPartySnapshot {
        PageCastPartySnapshot(state: state, positionMs: 5_000, durationMs: 60_000, title: "Party video",
                              currentIndex: current, items: ids.map { .init(id: $0, title: nil) })
    }
    func validateAvailable() -> PageCastPartyFailure? { availability }
    func append(_ items: [[String: Any]]) -> PageCastPartyFailure? { add(items) }
    func supply(_ items: [[String: Any]]) -> PageCastPartyFailure? {
        if failure == nil { supplied += items.count }
        return add(items)
    }
    private func add(_ items: [[String: Any]]) -> PageCastPartyFailure? {
        if let failure { return failure }
        ids += items.compactMap { $0["id"] as? String }
        return nil
    }
    func replace(_ items: [[String: Any]], startIndex: Int) -> PageCastPartyFailure? {
        if let failure { return failure }
        ids = items.compactMap { $0["id"] as? String }; current = startIndex
        return nil
    }
    func jump(_ index: Int) -> PageCastPartyFailure? {
        if let failure { return failure }
        jumps.append(index); current = index
        return nil
    }
    func close() { closed = true }
}

@MainActor private final class ResolveGate {
    private var waiter: CheckedContinuation<Set<String>, Never>?
    var entered: Bool { waiter != nil }
    func wait() async -> Set<String> { await withCheckedContinuation { waiter = $0 } }
    func release(_ origins: Set<String> = []) { let current = waiter; waiter = nil; current?.resume(returning: origins) }
}

@MainActor private final class Fixture {
    let page = FakePage()
    let transport = FakeTransport()
    let suite = "PageCastCoordinatorTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let permissions: PageCastPermissions
    let coordinator: PageCastCoordinator
    var sequence = 0

    init(approved: Bool = false,
         resolve: @escaping ([[String: Any]], Set<String>, [String: Any]?) async throws -> Set<String> = { _, _, _ in [] }) {
        defaults = UserDefaults(suiteName: suite)!
        permissions = PageCastPermissions(defaults: defaults)
        if approved { permissions.approve("https://site.example") }
        coordinator = PageCastCoordinator(permissions: permissions, useTimer: false, resolveOrigins: resolve)
        coordinator.attach(transport)
    }
    deinit { defaults.removePersistentDomain(forName: suite) }

    nonisolated static func item(_ id: String = "one") -> [String: Any] {
        ["id": id, "url": "https://media.example/\(id).m3u8"]
    }
    @discardableResult
    func send(_ operation: String, session: String? = nil, payload: [String: Any] = [:],
              source: FakePage? = nil, token: String = "document-token", requestID: String? = nil,
              userActivation: Bool? = nil) -> String {
        sequence += 1
        let id = requestID ?? "request-\(sequence)"
        var message: [String: Any] = ["type": "pageCastRequest", "operation": operation,
            "requestId": id, "documentToken": token, "payload": payload]
        if let session { message["sessionId"] = session }
        if let userActivation { message["userActivation"] = userActivation }
        coordinator.receive(message, from: source ?? page)
        return id
    }
    func wait(_ condition: () -> Bool, _ description: String) async {
        for _ in 0..<2000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        preconditionFailure("Timed out waiting for \(description)")
    }
    func response(_ id: String, error: String? = nil, source: FakePage? = nil) async -> [String: Any] {
        let source = source ?? page
        await wait({ source.reply(id) != nil }, "response to \(id)")
        let reply = source.reply(id)!
        if let error { precondition(reply["error"] as? String == error, "Expected \(error), got \(reply)") }
        else { precondition(reply["ok"] as? Bool == true, "Unexpected failure: \(reply)") }
        return reply
    }
    func pageDestinationId() -> String {
        coordinator.websiteDestination(for: page.pageCastOrigin!)["id"] as! String
    }
    func open(items: [[String: Any]] = [Fixture.item()], ready: Bool = true) async -> String {
        permissions.approve(page.pageCastOrigin!)
        let id = send("open", payload: ["items": items])
        let reply = await response(id)
        let session = reply["sessionId"] as! String
        if ready { _ = await response(send("ping", session: session, payload: ["ready": true])) }
        return session
    }
}

@main struct PageCastCoordinatorChecks {
    @MainActor static func rejectsWebsiteWebhooks() async {
        let f = Fixture(approved: true)
        let session = await f.open()
        let sentCount = f.transport.sends.count
        for operation in ["cast", "open", "play", "replace", "append", "supply", "choose_destination"] {
            for payload: [String: Any] in [
                ["items": [Fixture.item()], "progressWebhook": NSNull()],
                ["items": [["id": "episode", "url": "https://media.example/video.mp4", "progressWebhook": NSNull()]]],
            ] {
                _ = await f.response(f.send(operation, session: session, payload: payload), error: "invalid_request")
            }
        }
        f.coordinator.receive(["type": "pageCastRequest", "operation": "open", "requestId": "reserved-envelope",
            "documentToken": "document-token", "progressWebhook": NSNull(), "payload": ["items": [Fixture.item()]]], from: f.page)
        _ = await f.response("reserved-envelope", error: "invalid_request")
        precondition(f.transport.sends.count == sentCount && f.transport.commands.isEmpty)
        precondition(f.coordinator.isLinked, "Invalid payload must not supersede the existing session")
        let wire = f.transport.sends[0].request.playlistCommand(allowedPrivateOrigins: [])
        let envelope = try! JSONSerialization.jsonObject(with: Data(wire.utf8)) as! [String: Any]
        let payload = envelope["payload"] as! [String: Any]
        precondition(!payload.keys.contains("progressWebhook"))
        precondition((payload["items"] as! [[String: Any]]).allSatisfy { !$0.keys.contains("progressWebhook") })
        print("PASS website webhooks rejected before effects and excluded from outgoing playlists")
    }

    @MainActor static func permissionFlow() async {
        var resolutions = 0
        let f = Fixture { _, _, _ in resolutions += 1; return [] }
        let first = f.send("cast", payload: ["url": "https://media.example/video.mp4"])
        await f.wait({ f.coordinator.presentation != nil }, "website consent")
        guard case .website = f.coordinator.presentation?.stage else { preconditionFailure("Expected website permission") }
        precondition(f.transport.sends.isEmpty && resolutions == 0, "Consent must precede DNS and sending")
        f.coordinator.resolvePrompt(true)
        let reply = await f.response(first)
        precondition(reply["documentToken"] as? String == "document-token")
        precondition(f.permissions.isApproved("https://site.example"))
        precondition(f.transport.sends.count == 1)
        precondition(f.transport.sends[0].request.items[0]["title"] as? String == "Website title")
        precondition(f.transport.castOrigins.count == 1 && f.transport.castOrigins[0].pageInitiated
                     && f.transport.castOrigins[0].pageURL == "https://site.example/watch/7" && f.transport.castOrigins[0].bridgedApp,
                     "History learns the tab's own page and that it's a bridged app before the cast is sent")
        let second = f.send("cast", payload: ["url": "https://media.example/next.mp4"])
        _ = await f.response(second)
        precondition(f.coordinator.presentation == nil && f.transport.sends.count == 2, "Remembered approval should not prompt again")

        let denied = Fixture()
        let attempt = denied.send("cast", payload: ["url": "https://media.example/video.mp4"])
        await denied.wait({ denied.coordinator.presentation != nil }, "denial prompt")
        denied.coordinator.resolvePrompt(false)
        _ = await denied.response(attempt, error: "not_allowed")
        precondition(denied.transport.sends.isEmpty && !denied.permissions.isApproved("https://site.example"))
        print("PASS website consent, remembered permissions and denial")
    }

    @MainActor static func privatePermissionsAndPayloads() async {
        let privateOrigin = "http://192.168.1.25:80"
        let f = Fixture(approved: true) { _, _, _ in [privateOrigin] }
        let item: [String: Any] = ["id": "movie", "url": "https://media.example/movie.m3u8", "title": "Movie", "contentType": "application/x-mpegURL",
            "headers": ["Origin": "https://site.example", "Authorization": "fixture-only"],
            "subtitles": ["https://media.example/legacy.vtt"],
            "subtitleResources": [["url": "http://192.168.1.25/sub.vtt", "headers": ["Accept": "text/vtt"], "language": "en", "label": "English"]],
            "metadata": ["title": "Movie", "posterUrl": "https://media.example/poster.jpg"]]
        let request = f.send("open", payload: ["items": [item], "metadata": ["title": "Collection"], "skipPreplay": true])
        await f.wait({ f.coordinator.presentation != nil }, "private server approval")
        guard case .privateServers(let origins) = f.coordinator.presentation?.stage else { preconditionFailure("Expected separate private origin approval") }
        precondition(origins == [privateOrigin] && f.transport.sends.isEmpty)
        f.coordinator.resolvePrompt(true)
        _ = await f.response(request)
        let sent = f.transport.sends[0]
        precondition(sent.grants == [privateOrigin] && sent.request.skipPreplay)
        precondition(sent.request.metadata?["title"] as? String == "Collection")
        let sentItem = sent.request.items[0]
        precondition(sentItem["headers"] as? [String: String] == item["headers"] as? [String: String])
        precondition(sentItem["subtitles"] as? [String] == ["https://media.example/legacy.vtt"])
        let resource = (sentItem["subtitleResources"] as! [[String: Any]])[0]
        precondition(resource["language"] as? String == "en" && resource["headers"] as? [String: String] == ["Accept": "text/vtt"])
        precondition((sentItem["visualMetadata"] as? [String: Any])?["posterUrl"] as? String == "https://media.example/poster.jpg")
        let oneOff = f.send("cast", payload: ["items": [item], "metadata": ["title": "Collection"]])
        _ = await f.response(oneOff)
        precondition(f.coordinator.presentation == nil && f.transport.sends.count == 2)
        precondition((f.transport.sends[1].request.items[0]["subtitleResources"] as? [[String: Any]])?.count == 1)
        print("PASS private grants and complete basic/linked payload forwarding")
    }

    /// This phone and non-PlayBridge devices fetch through the phone's proxy, which needs each item's grants.
    /// A play() without a destination id means the destination selected now, with the same checks as an explicit id.
    @MainActor static func playWithoutDestinationUsesTheCurrentOne() async {
        do {
            let f = Fixture(approved: true)
            let play = f.send("play", payload: ["items": [Fixture.item()]])
            _ = await f.response(play)
            precondition(f.transport.sends.count == 1, "A selected, connected receiver must receive the playlist")
        }
        do {
            let f = Fixture(approved: true)
            f.transport.isConnected = false
            _ = await f.response(f.send("play", payload: ["items": [Fixture.item()]]), error: "connect_failed")
            precondition(f.transport.sends.isEmpty && f.transport.localOpens == 0)
        }
        do {
            let f = Fixture(approved: true)
            f.transport.destinationID = nil; f.transport.isConnected = false; f.transport.playbackKind = "native"
            // Nothing selected: the page learns the receiver is not there, and nothing is sent.
            let play = f.send("play", payload: ["destinationId": NSNull(), "items": [Fixture.item()]])
            _ = await f.response(play, error: "connect_failed")
            precondition(f.transport.sends.isEmpty && f.transport.localOpens == 0)
        }
        do {
            let f = Fixture(approved: true)
            f.transport.selectWebsiteLocalDestination()
            let session = await f.response(f.send("play", payload: ["items": [Fixture.item()]]))["sessionId"] as? String
            precondition(session != nil && f.transport.localOpens == 1 && f.transport.localCommits == 1)
        }
        print("PASS play without destinationId uses the current destination")
    }

    /// A This device session can swap its whole queue; an external receiver still cannot.
    @MainActor static func localSessionReplacesItsQueue() async {
        let f = Fixture(approved: true)
        f.transport.selectWebsiteLocalDestination()
        let session = await f.response(f.send("play", payload: ["destinationId": "this-device", "items": [Fixture.item("one")]]))["sessionId"] as! String
        _ = await f.response(f.send("ping", session: session, payload: ["ready": true]))
        _ = await f.response(f.send("replace", session: session, payload: ["items": [Fixture.item("r1"), Fixture.item("r2")], "startIndex": 1]))
        precondition(f.transport.localReplaces.count == 1)
        precondition(f.transport.localReplaces[0].startIndex == 1 && f.transport.localReplaces[0].items.count == 2)
        precondition(f.transport.sends.isEmpty, "A local replace must not go to a receiver")
        _ = await f.response(f.send("replace", session: session, payload: ["items": [Fixture.item("r3")], "startIndex": 4]), error: "invalid_request")
        precondition(f.transport.localReplaces.count == 1)
        print("PASS This device replace")
    }

    @MainActor static func phoneFetchedPlaybackCarriesGrants() async {
        let privateOrigin = "http://192.168.1.25:80"
        let lanItem: (String) -> [String: Any] = { ["id": $0, "url": "http://192.168.1.25/\($0).m3u8"] }
        do {
            let f = Fixture(approved: true) { _, _, _ in [privateOrigin] }
            f.transport.selectWebsiteLocalDestination()
            let play = f.send("play", payload: ["destinationId": "this-device", "items": [lanItem("one")]])
            await f.wait({ f.coordinator.presentation != nil }, "private server approval")
            f.coordinator.resolvePrompt(true)
            let session = await f.response(play)["sessionId"] as! String
            _ = await f.response(f.send("ping", session: session, payload: ["ready": true]))
            let demand = f.page.events("needitems").last?["detail"] as! [String: Any]
            _ = await f.response(f.send("supply", session: session, payload: ["requestId": demand["requestId"]!, "items": [lanItem("two")]]))
            precondition(f.transport.phoneFetchedItems.count == 2)
            precondition(f.transport.phoneFetchedItems.allSatisfy { $0["allowedPrivateOrigins"] as? [String] == [privateOrigin] },
                         "Local items, including supplied ones, must carry the approved origins to the phone's proxy")
        }
        do {
            let f = Fixture(approved: true)
            f.transport.playbackKind = "external"; f.transport.isAirPlay = true
            _ = await f.response(f.send("play", payload: ["destinationId": f.pageDestinationId(), "items": [Fixture.item()]]))
            precondition(f.transport.phoneFetchedItems.count == 1)
            precondition(f.transport.phoneFetchedItems[0]["allowedPrivateOrigins"] as? [String] == [],
                         "Public-only external playback must still be tagged so the proxy allows no private origins")
        }
        do {
            let f = Fixture(approved: true) { _, _, _ in [privateOrigin] }
            let open = f.send("open", payload: ["items": [lanItem("tv")]])
            await f.wait({ f.coordinator.presentation != nil }, "private server approval")
            f.coordinator.resolvePrompt(true)
            _ = await f.response(open)
            let command = f.transport.sends[0].request.playlistCommand(allowedPrivateOrigins: [])
            precondition(!command.contains("allowedPrivateOrigins"), "Receiver commands carry only explicit grants")
        }
        print("PASS phone-fetched website playback carries its approved origins")
    }

    @MainActor static func demandAndSupply() async {
        let f = Fixture(approved: true)
        let session = await f.open(ready: false)
        f.coordinator.refresh()
        precondition(f.page.events("needitems").isEmpty && f.page.events("statechange").isEmpty, "Native must wait for listener-ready ping")
        _ = await f.response(f.send("ping", session: session, payload: ["ready": true]))
        let demand = f.page.events("needitems").last!["detail"] as! [String: Any]
        let demandID = demand["requestId"] as! String
        precondition(demand["afterItemId"] as? String == "one")
        precondition(demand["count"] as? Int == 3)
        let supplied: [String: Any] = ["requestId": demandID, "items": [Fixture.item("two"), Fixture.item("three")], "endOfList": false]
        _ = await f.response(f.send("supply", session: session, payload: supplied))
        precondition(f.transport.commands.count == 2)
        precondition(f.transport.commands.allSatisfy { $0.action == "queue_add" })
        precondition((f.transport.commands[0].payload["item"] as? [String: Any])?["id"] == nil, "Page IDs must not leak into receiver item schema")
        _ = await f.response(f.send("supply", session: session, payload: supplied))
        precondition(f.transport.commands.count == 2, "Repeating accepted demand must be idempotent")
        _ = await f.response(f.send("supply", session: session, payload: ["requestId": "stale", "items": [Fixture.item("four")]]), error: "stale_request")
        f.coordinator.refresh(now: Date().addingTimeInterval(2))
        let next = f.page.events("needitems").last!["detail"] as! [String: Any]
        precondition(next["requestId"] as? String != demandID)
        _ = await f.response(f.send("supply", session: session, payload: ["requestId": next["requestId"]!, "items": [], "endOfList": true]))
        let count = f.page.events("needitems").count
        f.coordinator.refresh(now: Date().addingTimeInterval(8))
        precondition(f.page.events("needitems").count == count, "End of list must stop further demand")
        print("PASS readiness, demand, idempotent supply, stale demand and end of list")
    }

    @MainActor static func ownership() async {
        let f = Fixture(approved: true)
        let session = await f.open()
        let attacker = FakePage()
        attacker.pageCastDocumentID = f.page.pageCastDocumentID
        let forged = f.send("jump", session: session, payload: ["index": 0], source: attacker)
        _ = await f.response(forged, error: "session_ended", source: attacker)
        _ = await f.response(f.send("jump", session: session, payload: ["index": 0], token: "other-token"), error: "session_ended")
        let document = f.page.pageCastDocumentID
        f.page.pageCastDocumentID = UUID()
        _ = await f.response(f.send("jump", session: session, payload: ["index": 0]), error: "session_ended")
        f.page.pageCastDocumentID = document
        f.page.pageCastOrigin = "https://other.example"
        _ = await f.response(f.send("jump", session: session, payload: ["index": 0]), error: "session_ended")
        precondition(f.transport.commands.isEmpty)
        f.page.pageCastOrigin = "https://site.example"
        _ = await f.response(f.send("jump", session: session, payload: ["index": 0]))
        precondition(f.transport.commands.count == 1)
        f.page.pageCastCanRequest = false
        _ = await f.response(f.send("open", payload: ["items": [Fixture.item()]]), error: "not_allowed")
        print("PASS source, document, origin and token ownership")
    }

    @MainActor static func cancellationDuringDNS() async {
        let gate = ResolveGate()
        let f = Fixture(approved: true) { _, _, _ in await gate.wait() }
        let request = f.send("open", payload: ["items": [Fixture.item()]])
        await f.wait({ gate.entered }, "resolver suspension")
        f.send("cancel", payload: ["requestId": request], token: "wrong-document")
        precondition(f.page.reply(request) == nil, "Another document must not cancel this request")
        f.send("cancel", payload: ["requestId": request])
        _ = await f.response(request, error: "user_cancelled")
        gate.release()
        try? await Task.sleep(nanoseconds: 5_000_000)
        precondition(f.transport.sends.isEmpty && !f.coordinator.isLinked, "Cancelled DNS must not continue to casting")
        print("PASS cancellation while asynchronous resolution is in flight")
    }

    @MainActor static func navigationAndSupersession() async {
        let gate = ResolveGate()
        var calls = 0
        let f = Fixture(approved: true) { _, _, _ in
            calls += 1
            return calls == 1 ? await gate.wait() : []
        }
        let obsolete = f.send("open", payload: ["items": [Fixture.item("obsolete")]])
        await f.wait({ gate.entered }, "old request resolution")
        let current = f.send("open", payload: ["items": [Fixture.item("current")]])
        _ = await f.response(obsolete, error: "superseded")
        _ = await f.response(current)
        gate.release()
        try? await Task.sleep(nanoseconds: 5_000_000)
        precondition(f.transport.sends.count == 1)
        precondition(f.transport.sends[0].request.items[0]["id"] as? String == "current")
        f.coordinator.sourceInvalidated(f.page)
        precondition(!f.coordinator.isLinked)

        let navigating = Fixture()
        let pending = navigating.send("open", payload: ["items": [Fixture.item()]])
        await navigating.wait({ navigating.coordinator.presentation != nil }, "permission awaiting navigation")
        navigating.page.pageCastDocumentID = UUID()
        navigating.coordinator.sourceInvalidated(navigating.page)
        try? await Task.sleep(nanoseconds: 5_000_000)
        precondition(navigating.coordinator.presentation == nil && navigating.transport.sends.isEmpty)
        precondition(navigating.page.reply(pending) == nil, "A previous document's response must never reach the new page")
        print("PASS supersession and document invalidation during permission/DNS")
    }

    @MainActor static func concurrentAndDuplicateAppend() async {
        let gate = ResolveGate()
        var calls = 0
        let f = Fixture(approved: true) { _, _, _ in
            calls += 1
            return calls == 2 ? await gate.wait() : []
        }
        let session = await f.open()
        let append = f.send("append", session: session, payload: ["items": [Fixture.item("two")]])
        await f.wait({ gate.entered }, "append validation")
        _ = await f.response(f.send("append", session: session, payload: ["items": [Fixture.item("three")]]), error: "resource_limit")
        gate.release()
        _ = await f.response(append)
        _ = await f.response(f.send("append", session: session, payload: ["items": [Fixture.item("two")]]), error: "invalid_request")
        _ = await f.response(f.send("append", session: session, payload: ["items": [Fixture.item("four")]], requestID: append), error: "stale_request")
        precondition(f.transport.commands.count == 1, "Concurrent/replayed/duplicate append must never duplicate queue entries")
        print("PASS concurrent append exclusion, request replay and duplicate item rejection")
    }

    @MainActor static func revocationAndReceiverSwitch() async {
        let f = Fixture(approved: true)
        _ = await f.open()
        f.permissions.revoke("https://site.example")
        await f.wait({ !f.coordinator.isLinked }, "revocation invalidation")
        let reason = f.page.events("ended").last?["detail"] as? [String: Any]
        precondition(reason?["reason"] as? String == "permission_reset")
        _ = await f.open()
        f.transport.destinationID = "receiver-two"
        f.coordinator.refresh()
        precondition(!f.coordinator.isLinked)
        precondition((f.page.events("ended").last?["detail"] as? [String: Any])?["reason"] as? String == "receiver_changed")
        print("PASS revocation and changing receiver end linked control")
    }

    @MainActor static func stoppedAndUnlinked() async {
        let f = Fixture(approved: true)
        let session = await f.open()
        f.transport.websiteContext = "idle"
        f.coordinator.refresh()
        precondition(!f.coordinator.isLinked)
        precondition((f.page.events("ended").last?["detail"] as? [String: Any])?["reason"] as? String == "receiver_stopped")
        _ = await f.response(f.send("jump", session: session, payload: ["index": 0]), error: "session_ended")
        f.transport.websiteContext = "player"
        let second = await f.open()
        _ = await f.response(f.send("unlink", session: second))
        precondition(!f.coordinator.isLinked && f.transport.commands.isEmpty, "Unlink removes authority without stopping receiver playback")
        _ = await f.open()
        f.coordinator.userStartedCast()
        precondition(!f.coordinator.isLinked)
        let appending = Fixture(approved: true)
        let appendSession = await appending.open()
        _ = await appending.response(appending.send("append", session: appendSession, payload: ["items": [Fixture.item("next")]]))
        appending.transport.websitePlaylist = nil
        appending.transport.websiteContext = "idle"
        appending.coordinator.refresh()
        precondition(!appending.coordinator.isLinked, "A missing append echo must not mask a receiver Stop")

        let timedOut = Fixture(approved: true)
        let pendingOpen = timedOut.send("open", payload: ["items": [Fixture.item()]])
        _ = await timedOut.response(pendingOpen)
        timedOut.send("cancel", payload: ["requestId": pendingOpen])
        precondition(!timedOut.coordinator.isLinked, "Open timeout must unlink even if native already sent its reply")
        print("PASS receiver stop, explicit unlink and manual cast replacement")
    }

    @MainActor static func replacementAndTransportFailure() async {
        let f = Fixture(approved: true)
        let session = await f.open()
        let oldNeed = (f.page.events("needitems").last!["detail"] as! [String: Any])["requestId"] as! String
        _ = await f.response(f.send("replace", session: session, payload: [
            "items": [Fixture.item("new-one"), Fixture.item("new-two")], "startIndex": 1,
            "metadata": ["title": "New season"]
        ]))
        precondition(f.transport.sends.count == 2)
        precondition(f.transport.sends.last!.request.startIndex == 1)
        precondition(f.transport.sends.last!.request.metadata?["title"] as? String == "New season")
        _ = await f.response(f.send("supply", session: session, payload: ["requestId": oldNeed, "items": [Fixture.item("stale")]]), error: "stale_request")
        _ = await f.response(f.send("jump", session: session, payload: ["index": 2]), error: "invalid_request")
        f.transport.acceptCommands = false
        _ = await f.response(f.send("append", session: session, payload: ["items": [Fixture.item("failed")]]), error: "connect_failed")
        precondition(!f.coordinator.isLinked)
        precondition((f.page.events("ended").last?["detail"] as? [String: Any])?["reason"] as? String == "queue_update_failed")
        print("PASS replace invalidates old demand and failed queue update ends authority")
    }

    @MainActor static func receiverSelection() async {
        let f = Fixture(approved: true)
        f.transport.isAirPlay = true
        let basic = f.send("cast", payload: ["url": "https://media.example/movie.mp4"])
        await f.wait({ f.coordinator.presentation != nil }, "basic cast receiver picker")
        guard case .device = f.coordinator.presentation?.stage else { preconditionFailure("Website requests need a PlayBridge receiver") }
        f.coordinator.dismissPresentation()
        _ = await f.response(basic, error: "user_cancelled")
        let linked = f.send("open", payload: ["items": [Fixture.item()]])
        await f.wait({ f.coordinator.presentation != nil }, "compatible receiver picker")
        guard case .device = f.coordinator.presentation?.stage else { preconditionFailure("Linked API must choose a PlayBridge receiver") }
        f.coordinator.chooseReceiver(id: "receiver-two") {
            f.transport.destinationID = "receiver-two"
            f.transport.isAirPlay = false
            f.transport.isConnected = true
        }
        _ = await f.response(linked)
        precondition(f.coordinator.isLinked)
        f.coordinator.unlink()
        f.transport.isConnected = false
        f.transport.canReconnectWebsiteReceiver = true
        _ = await f.open()
        precondition(f.transport.reconnectCount == 1)
        print("PASS compatible receiver selection, cancellation and reconnect")
    }

    @MainActor static func destinationConsent() async {
        do {
            var resolutions = 0
            let f = Fixture { _, _, _ in resolutions += 1; return [] }
            var pickerOpens = 0
            f.coordinator.onChooseDestination = { pickerOpens += 1 }
            _ = await f.response(f.send("choose_destination", userActivation: false), error: "user_gesture_required")
            _ = await f.response(f.send("choose_destination", payload: ["destinationId": "this-device"]), error: "user_gesture_required")
            precondition(f.coordinator.presentation == nil && pickerOpens == 0)
            let choice = f.send("choose_destination", userActivation: true)
            await f.wait({ f.coordinator.presentation != nil }, "destination website consent")
            guard case .website = f.coordinator.presentation?.stage else { preconditionFailure("Expected website stage") }
            precondition(pickerOpens == 0 && f.coordinator.websiteDestination(for: "https://site.example")["id"] is NSNull)
            f.coordinator.resolvePrompt(true)
            let destination = await f.response(choice)["destination"] as! [String: Any]
            precondition(destination["id"] as? String == f.pageDestinationId() && destination["id"] as? String != "receiver-one")
            precondition(pickerOpens == 1 && f.permissions.isApproved("https://site.example"))
            _ = await f.response(f.send("choose_destination", userActivation: true))
            precondition(pickerOpens == 2 && f.coordinator.presentation == nil && resolutions == 0)
            precondition(f.permissions.privateOrigins(for: "https://site.example").isEmpty && f.transport.sends.isEmpty)
        }
        for dismissed in [false, true] {
            let f = Fixture()
            var pickerOpens = 0
            f.coordinator.onChooseDestination = { pickerOpens += 1 }
            let choice = f.send("choose_destination", userActivation: true)
            await f.wait({ f.coordinator.presentation != nil }, "destination denial")
            if dismissed { f.coordinator.dismissPresentation() } else { f.coordinator.resolvePrompt(false) }
            _ = await f.response(choice, error: "not_allowed")
            precondition(pickerOpens == 0 && !f.permissions.isApproved("https://site.example"))
        }
        do {
            let f = Fixture()
            f.transport.isConnected = false
            let choice = f.send("choose_destination", payload: ["destinationId": "this-device"], userActivation: true)
            await f.wait({ f.coordinator.presentation != nil }, "local destination consent")
            precondition(f.transport.destinationID == "receiver-one")
            f.coordinator.resolvePrompt(true)
            let destination = await f.response(choice)["destination"] as! [String: Any]
            precondition(destination["id"] as? String == "this-device" && f.transport.destinationID == nil)
        }
        for cancel in [false, true] {
            let f = Fixture()
            var pickerOpens = 0
            f.coordinator.onChooseDestination = { pickerOpens += 1 }
            let choice = f.send("choose_destination", userActivation: true)
            await f.wait({ f.coordinator.presentation != nil }, "destination awaiting cancellation")
            if cancel { f.send("cancel", payload: ["requestId": choice]) }
            else { f.page.pageCastCanRequest = false; f.coordinator.resolvePrompt(true) }
            _ = await f.response(choice, error: "session_ended")
            f.coordinator.resolvePrompt(true)
            precondition(pickerOpens == 0 && !f.permissions.isApproved("https://site.example"))
        }
        do {
            let f = Fixture()
            var pickerOpens = 0
            f.coordinator.onChooseDestination = { pickerOpens += 1 }
            let choice = f.send("choose_destination", userActivation: true)
            await f.wait({ f.coordinator.presentation != nil }, "destination awaiting navigation")
            f.page.pageCastDocumentID = UUID()
            f.coordinator.sourceInvalidated(f.page)
            f.coordinator.resolvePrompt(true)
            await Task.yield()
            precondition(f.page.reply(choice) == nil && f.coordinator.presentation == nil)
            precondition(pickerOpens == 0 && !f.permissions.isApproved("https://site.example"))
        }
        print("PASS destination consent, gesture gate, denial/dismissal, remembered approval, local selection, cancellation and navigation")
    }

    @MainActor static func unifiedPlayback() async {
        do {
            let f = Fixture()
            let status = f.send("destination")
            let destination = await f.response(status)["destination"] as! [String: Any]
            precondition(destination["id"] is NSNull && destination["name"] is NSNull,
                         "An unconsented destination must not disclose a device id or name")
            precondition(destination["kind"] as? String == "native" && destination["connected"] as? Bool == true)
            precondition(f.transport.sends.isEmpty && f.coordinator.presentation == nil)
            // A raw endpoint key must not confirm the receiver or open a consent prompt.
            _ = await f.response(f.send("play", payload: ["destinationId": "receiver-one", "items": [Fixture.item()]]),
                                 error: "receiver_changed")
            precondition(f.coordinator.presentation == nil)
            var pickerOpens = 0
            f.coordinator.onChooseDestination = { pickerOpens += 1 }
            // The picker is user-mediated; WebKit without navigator.userActivation reports nil.
            let choice = f.send("choose_destination")
            await f.wait({ f.coordinator.presentation != nil }, "destination consent without WebKit activation support")
            precondition(pickerOpens == 0)
            f.coordinator.resolvePrompt(true)
            _ = await f.response(choice)
            _ = await f.response(f.send("choose_destination", userActivation: true))
            precondition(pickerOpens == 2)
            _ = await f.response(f.send("choose_destination", userActivation: false), error: "user_gesture_required")
            precondition(pickerOpens == 2)
            _ = await f.response(f.send("choose_destination", payload: ["destinationId": "arbitrary-device"], userActivation: true), error: "invalid_request")
            // A direct post without an attested gesture cannot switch away from the receiver.
            for activation in [nil, false] as [Bool?] {
                _ = await f.response(f.send("choose_destination", payload: ["destinationId": "this-device"], userActivation: activation),
                                     error: "user_gesture_required")
            }
            precondition(f.transport.isConnected && f.transport.destinationID == "receiver-one" && pickerOpens == 2)
            // Even with a gesture, a website never tears down a live receiver: the native picker opens instead.
            _ = await f.response(f.send("choose_destination", payload: ["destinationId": "this-device"], userActivation: true))
            precondition(f.transport.isConnected && f.transport.destinationID == "receiver-one" && pickerOpens == 3)
            // Without a live receiver, choosing this device is applied directly.
            f.transport.isConnected = false
            _ = await f.response(f.send("choose_destination", payload: ["destinationId": "this-device"], userActivation: true))
            precondition(f.transport.playbackDestination["id"] as? String == "this-device" && pickerOpens == 3)
        }
        do {
            let f = Fixture(approved: true)
            let disclosed = await f.response(f.send("destination"))["destination"] as! [String: Any]
            let disclosedId = disclosed["id"] as? String
            precondition(disclosedId != nil && disclosedId != "receiver-one" && disclosedId != f.transport.destinationID)
            precondition(disclosed["name"] as? String == "receiver-one")
            precondition(disclosedId == f.pageDestinationId())
            precondition(f.coordinator.websiteDestination(for: "https://other.example")["id"] as? String != disclosedId)
            _ = await f.response(f.send("play", payload: ["destinationId": 5, "items": [Fixture.item()]]), error: "invalid_request")
            _ = await f.response(f.send("play", payload: ["destinationId": "", "items": [Fixture.item()]]), error: "invalid_request")
            _ = await f.response(f.send("play", payload: ["destinationId": "wrong", "items": [Fixture.item()]]), error: "receiver_changed")
            _ = await f.response(f.send("play", payload: ["destinationId": "receiver-one", "items": [Fixture.item()]]), error: "receiver_changed")
            f.transport.isConnected = false
            _ = await f.response(f.send("play", payload: ["destinationId": f.pageDestinationId(), "items": [Fixture.item()]]), error: "connect_failed")
            precondition(f.transport.sends.isEmpty && f.transport.localOpens == 0)
        }
        do {
            let gate = ResolveGate()
            let f = Fixture(approved: true, resolve: { _, _, _ in await gate.wait() })
            let play = f.send("play", payload: ["destinationId": f.pageDestinationId(), "items": [Fixture.item()]])
            await f.wait({ gate.entered }, "play DNS resolution")
            f.transport.selectWebsiteLocalDestination()
            gate.release()
            _ = await f.response(play, error: "receiver_changed")
            precondition(f.transport.localOpens == 0 && f.transport.sends.isEmpty)
        }
        do {
            let gate = ResolveGate()
            let f = Fixture(approved: true)
            f.transport.selectWebsiteLocalDestination()
            f.transport.localPreparation = { _ = await gate.wait() }
            let play = f.send("play", payload: ["destinationId": "this-device", "items": [Fixture.item()]])
            await f.wait({ gate.entered }, "local media preparation")
            f.transport.destinationID = "receiver-one"; f.transport.playbackKind = "native"; f.transport.isConnected = true
            gate.release()
            _ = await f.response(play, error: "receiver_changed")
            precondition(f.transport.localCommits == 0 && f.transport.localCancellation == 1)
        }
        do {
            let f = Fixture(approved: true)
            f.transport.selectWebsiteLocalDestination()
            let play = f.send("play", payload: ["destinationId": "this-device", "items": [Fixture.item()]])
            let session = await f.response(play)["sessionId"] as! String
            precondition(f.transport.localOpens == 1 && f.transport.localCommits == 1 && f.transport.sends.isEmpty)
            _ = await f.response(f.send("ping", session: session, payload: ["ready": true]))
            let state = f.page.events("statechange").last?["detail"] as! [String: Any]
            precondition(state["positionMs"] as? Int == 40_000)
            let demand = f.page.events("needitems").last?["detail"] as! [String: Any]
            f.coordinator.refresh(now: Date().addingTimeInterval(6))
            precondition(f.page.events("needitems").count == 2)
            precondition((f.page.events("needitems").last?["detail"] as? [String: Any])?["requestId"] as? String == demand["requestId"] as? String)
            _ = await f.response(f.send("supply", session: session, payload: ["requestId": demand["requestId"]!, "items": [Fixture.item("two")]]))
            precondition(f.transport.localAppends == 1)
            _ = await f.response(f.send("jump", session: session, payload: ["index": 1]))
            precondition(f.transport.localState?["currentIndex"] as? Int == 1)
            f.coordinator.refresh()
            let tailDemand = f.page.events("needitems").last?["detail"] as! [String: Any]
            _ = await f.response(f.send("supply", session: session, payload: ["requestId": tailDemand["requestId"]!, "items": [], "endOfList": true]))
            precondition(f.transport.localFinishedSupply)
            f.transport.localState?["closed"] = true
            f.transport.localState?["state"] = "stopped"
            f.coordinator.refresh()
            precondition(!f.coordinator.isLinked && f.transport.localDetached == 1)
            let finalState = f.page.events("statechange").last?["detail"] as! [String: Any]
            precondition(finalState["closed"] as? Bool == true)
        }
        do {
            let f = Fixture(approved: true)
            f.transport.playbackKind = "external"; f.transport.isAirPlay = true
            let play = f.send("play", payload: ["destinationId": f.pageDestinationId(), "items": [Fixture.item()]])
            let session = await f.response(play)["sessionId"] as! String
            precondition(f.transport.externalOpens == 1 && f.transport.sends.isEmpty)
            _ = await f.response(f.send("ping", session: session, payload: ["ready": true]))
            precondition(f.page.events("needitems").isEmpty)
            f.transport.websitePlayback?.playbackId = "other-media"
            f.coordinator.refresh()
            precondition(!f.coordinator.isLinked)
            precondition(f.page.events("ended").last?["detail"].map { ($0 as? [String: Any])?["reason"] as? String } == "receiver_media_changed")
        }
        print("PASS unified destination picker, explicit local selection, launch locking, local progress/queue and external media ownership")
    }

    static func destinationIdsArePerOrigin() {
        let secret = Data(repeating: 0x11, count: 32)
        let id = PageDestinationPrivacy.id(secret: secret, origin: "https://site.example", endpointKey: "playbridge:living-room")
        precondition(id == "37d57a2370dbcf92f916f78ccbbc329e462c706f7fe15bafe2e5f6f2ca775411")
        precondition(id != PageDestinationPrivacy.id(secret: secret, origin: "https://other.example", endpointKey: "playbridge:living-room"))
        let hidden = PageDestinationPrivacy.project(
            ["id": "playbridge:living-room", "name": "Living Room", "kind": "native", "connected": true],
            origin: "https://site.example", approved: false, secret: secret)
        precondition(hidden["id"] is NSNull && hidden["name"] is NSNull && hidden["kind"] as? String == "native")
        print("PASS per-origin destination ids")
    }

    @MainActor static func watchPartyTarget() async {
        let f = Fixture(approved: true)
        f.transport.partySelected = true
        // A one-off cast goes to the party, never to the TV.
        _ = await f.response(f.send("cast", payload: ["items": [Fixture.item("one"), Fixture.item("two")], "startIndex": 1]))
        precondition(f.transport.partySends.count == 1 && f.transport.sends.isEmpty && f.transport.externalOpens == 0)
        precondition(f.transport.partySends[0].startIndex == 1 && f.transport.partySends[0].items.count == 2)
        // A cast the party refuses fails without reaching the TV.
        f.transport.partyAccepts = false
        _ = await f.response(f.send("cast", payload: ["url": "https://media.example/local.mp4"]), error: "party_refused")
        precondition(f.transport.sends.isEmpty)

        // A linked session runs in the party: play() names the party's per-site id.
        _ = await f.response(f.send("play", payload: ["items": [Fixture.item()], "destinationId": "watch_party:room-1"]),
                             error: "receiver_changed")
        precondition(f.transport.partyLinks.isEmpty)
        let opened = await f.response(f.send("open", payload: ["items": [Fixture.item("one")]]))
        let first = f.transport.partyLinks[0]
        precondition(f.coordinator.isLinked && !f.coordinator.isLinkedToReceiver && opened["sessionId"] != nil)
        let play = await f.response(f.send("play", payload: ["destinationId": f.pageDestinationId(),
            "items": [Fixture.item("a"), Fixture.item("b")], "startIndex": 0]))
        let session = play["sessionId"] as! String
        precondition(first.closed && f.page.events("ended").last.map { ($0["detail"] as? [String: Any])?["reason"] as? String } == "superseded")
        let link = f.transport.partyLinks[1]
        precondition(f.transport.sends.isEmpty && f.transport.externalOpens == 0 && f.transport.commands.isEmpty)

        // Nothing reaches the page until it's ready; then it hears the state and gets asked for more.
        precondition(f.page.events("statechange").isEmpty && f.page.events("needitems").isEmpty)
        _ = await f.response(f.send("ping", session: session, payload: ["ready": true]))
        let state = f.page.events("statechange").last?["detail"] as! [String: Any]
        precondition(state["state"] as? String == "connecting" && state["totalCount"] as? Int == 2 && state["positionMs"] as? Int64 == 5_000)
        let need = f.page.events("needitems").last?["detail"] as! [String: Any]
        precondition(need["count"] as? Int == 2 && need["afterIndex"] as? Int == 1 && need["afterItemId"] as? String == "b")
        // A paused party isn't re-sent every second; a playing one is.
        let sent = f.page.events("statechange").count
        f.coordinator.refresh(now: Date().addingTimeInterval(2))
        precondition(f.page.events("statechange").count == sent)
        link.state = "playing"
        link.onChange?(false)
        f.coordinator.refresh(now: Date().addingTimeInterval(3))
        precondition(f.page.events("statechange").count == sent + 2)

        // Supply, append, jump and replace go to the party.
        _ = await f.response(f.send("supply", session: session, payload: ["requestId": need["requestId"]!,
            "items": [Fixture.item("c"), Fixture.item("d"), Fixture.item("e")]]), error: "invalid_request")
        _ = await f.response(f.send("supply", session: session, payload: ["requestId": need["requestId"]!,
            "items": [Fixture.item("c")]]))
        precondition(link.supplied == 1 && link.ids == ["a", "b", "c"])
        _ = await f.response(f.send("supply", session: session, payload: ["requestId": need["requestId"]!, "items": [Fixture.item("x")]]))
        precondition(link.supplied == 1, "A repeated supply is accepted once")
        _ = await f.response(f.send("append", session: session, payload: ["items": [Fixture.item("b")]]), error: "invalid_request")
        _ = await f.response(f.send("append", session: session, payload: ["items": [Fixture.item("d")]]))
        _ = await f.response(f.send("jump", session: session, payload: ["index": 2]))
        precondition(link.jumps == [2])
        _ = await f.response(f.send("replace", session: session, payload: ["items": [Fixture.item("r1"), Fixture.item("r2")], "startIndex": 1]))
        precondition(link.ids == ["r1", "r2"] && link.current == 1)

        // A refused supply that settles the request isn't asked for again.
        f.coordinator.refresh(now: Date().addingTimeInterval(4))
        let next = f.page.events("needitems").last?["detail"] as! [String: Any]
        link.failure = PageCastPartyFailure(code: "unsupported_target", clearNeed: true)
        _ = await f.response(f.send("supply", session: session, payload: ["requestId": next["requestId"]!,
            "items": [Fixture.item("local")], "endOfList": true]), error: "unsupported_target")
        let asked = f.page.events("needitems").count
        f.coordinator.refresh(now: Date().addingTimeInterval(20))
        precondition(f.page.events("needitems").count == asked && f.coordinator.isLinked)

        // A refusal that ends the session replies with its code and ends it.
        link.failure = PageCastPartyFailure(code: "not_allowed", endSession: "not_allowed")
        _ = await f.response(f.send("jump", session: session, payload: ["index": 0]), error: "not_allowed")
        precondition(!f.coordinator.isLinked && link.closed)
        precondition(f.page.events("ended").last.map { ($0["detail"] as? [String: Any])?["reason"] as? String } == "not_allowed")

        // The party ending the session, or the party going away, unlinks the website.
        let again = await f.response(f.send("open", payload: ["items": [Fixture.item("z")]]))["sessionId"] as! String
        _ = await f.response(f.send("ping", session: again, payload: ["ready": true]))
        f.transport.partyLinks.last!.onFinish?("superseded")
        precondition(!f.coordinator.isLinked)
        _ = await f.response(f.send("open", payload: ["items": [Fixture.item("y")]]))
        f.transport.partyLinks.last!.availability = PageCastPartyFailure(code: "receiver_stopped", endSession: "receiver_stopped")
        f.coordinator.refresh()
        precondition(!f.coordinator.isLinked)
        precondition(f.page.events("ended").last.map { ($0["detail"] as? [String: Any])?["reason"] as? String } == "receiver_stopped")

        // Waiting for the host (an "Ask me" party) never asks the website for more.
        let asking = await f.response(f.send("open", payload: ["items": [Fixture.item("w")]]))["sessionId"] as! String
        f.transport.partyLinks.last!.suppressed = true
        let before = f.page.events("needitems").count
        _ = await f.response(f.send("ping", session: asking, payload: ["ready": true]))
        precondition(f.page.events("needitems").count == before)
        // The party can refuse to start.
        f.transport.partyStartFailure = "not_allowed"
        _ = await f.response(f.send("open", payload: ["items": [Fixture.item("v")]]), error: "not_allowed")
        precondition(!f.coordinator.isLinked)
        print("PASS website casts and linked sessions go to a selected watch party")
    }

    @MainActor static func main() async {
        for host in BrowserCastingPolicy.blockedHosts {
            let restricted = Fixture(approved: true)
            restricted.page.pageCastOrigin = "https://player.\(host):8443"
            restricted.permissions.approve(restricted.page.pageCastOrigin!)
            for operation in ["destination", "choose_destination", "cast", "open", "play"] {
                let id = restricted.send(operation, payload: ["url": "https://media.example/movie.mp4"])
                _ = await restricted.response(id, error: "not_allowed")
                precondition(restricted.coordinator.presentation == nil && restricted.transport.sends.isEmpty)
            }
        }

        // Demand is deterministic regardless of the developer's configured preference.
        let previous = UserDefaults.standard.object(forKey: "website_cast_prefetch")
        UserDefaults.standard.set(3, forKey: "website_cast_prefetch")
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: "website_cast_prefetch") }
            else { UserDefaults.standard.removeObject(forKey: "website_cast_prefetch") }
        }
        await rejectsWebsiteWebhooks()
        await watchPartyTarget()
        destinationIdsArePerOrigin()
        await destinationConsent()
        await unifiedPlayback()
        await permissionFlow()
        await privatePermissionsAndPayloads()
        await phoneFetchedPlaybackCarriesGrants()
        await playWithoutDestinationUsesTheCurrentOne()
        await localSessionReplacesItsQueue()
        await demandAndSupply()
        await ownership()
        await cancellationDuringDNS()
        await navigationAndSupersession()
        await concurrentAndDuplicateAppend()
        await revocationAndReceiverSwitch()
        await stoppedAndUnlinked()
        await replacementAndTransportFailure()
        await receiverSelection()
        print("Website cast coordinator behavior checks passed")
    }
}
