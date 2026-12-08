import Foundation
import Combine
import Network
import UIKit

/// Top-level glue the UI observes: owns discovery, the socket, the inbound coordinator, and
/// credential persistence. Mirrors the role of `ConnectionViewModel` on Android.
final class ConnectionViewModel: ObservableObject {
    @MainActor weak var atvRemote: AtvRemoteCoordinator?
    @MainActor let navigationDispatcher = RemoteNavigationDispatcher()
    @Published var websitePlayerItem: PlayerItem?
    @MainActor private var preparedWebsitePlayback: WebsitePhonePlayback?
    @MainActor private var websitePhonePlayback: WebsitePhonePlayback?
    let browser = BonjourBrowser()
    let googleCastBrowser = GoogleCastBrowser()
    let dlnaBrowser = DLNABrowser()
    let rokuBrowser = DLNABrowser(kind: .roku)
    let dialBrowser = DLNABrowser(kind: .dial)
    let googleCast = GoogleCastController()
    let browserReceiver = BrowserReceiverController()
    let airPlay = AirPlayController()
    var isAirPlay: Bool { airPlay.selected }
    @Published private(set) var externalReceiver: ExternalReceiverDevice?
    /// Stable id of the selected browser page. Session ids change on reload.
    var selectedBrowserReceiverId: String?
    @Published private(set) var savedExternalReceiverDevices: [ExternalReceiverDevice] = []
    @Published var operationError: String?
    var isExternalReceiver: Bool { externalReceiver != nil }
    var supportsQueue: Bool { !isExternalReceiver && (nativeRemotePolicy.isLegacy || nativeRemotePolicy.allowsQueue("append")) }
    var supportsBrowser: Bool {
        !isAirPlay && !isExternalReceiver && (nativeRemotePolicy.isLegacy
            ? pairedDevice?.browsers.isEmpty == false : !nativeRemotePolicy.launchEngines.isEmpty)
    }
    @Published private(set) var receiverCapabilities: ReceiverCapabilities = .legacy
    private var pointerAnchorHeld = false
    private var pointerButtonHeld = false
    var nativeRemotePolicy: ReceiverRemotePolicy {
        var input = ReceiverRemoteState()
        input.connected = isConnected
        input.context = coordinator.activeContext == "browser_external" ? "browser" : coordinator.activeContext
        input.contextEngine = coordinator.contextEngine
        input.settingsEngine = coordinator.playerEngine
        input.players = pairedDevice?.players ?? []
        input.features = Set(pairedDevice?.features ?? [])
        input.mediaKind = coordinator.mediaKind
        input.durationMs = coordinator.playback?.durationMs ?? 0
        input.positionMs = coordinator.playback?.positionMs ?? 0
        input.active = ["playing", "paused", "buffering"].contains(coordinator.playback?.state ?? "")
        input.playing = coordinator.playback?.state == "playing"
        input.live = input.context == "player" && coordinator.playerIsLive
        input.seekable = input.context == "browser" ? input.durationMs > 0 : coordinator.playerIsSeekable
        input.availability = coordinator.receiverSettingsAvailability
        input.audioIDs = Set(coordinator.audioTracks.map(\.id))
        input.subtitleIDs = Set(coordinator.subtitleTracks.map(\.id))
        let metadata = ws.receiverCapabilitySession.snapshot
        return .resolve(isExternalReceiver || isAirPlay ? .legacy : metadata.authenticated ? metadata.capabilities : .malformedV1, state: input)
    }
    func supportsNativeMediaKind(_ kind: String) -> Bool {
        if isAirPlay { return kind == "video" || kind == "audio" }
        return isExternalReceiver || kind == "video" || pairedDevice?.mediaKinds?.contains(kind) == true
    }
    var destinationID: String? {
        if isAirPlay { return "airplay" }
        if externalReceiver?.protocolID == "browser", let receiverId = selectedBrowserReceiverId, !receiverId.isEmpty {
            return "browser:" + receiverId
        }
        return externalReceiver.map { $0.identity } ?? pairedDevice.map(deviceKey)
    }
    var receiverName: String? {
        if isAirPlay { return airPlay.routeName }
        if case .connected(let name, _) = state { return name }
        return externalReceiver?.name ?? pairedDevice?.name
    }
    let castHistory = CastHistoryStore()
    /// A manual media/queue action takes playlist ownership back from a website.
    var onUserMediaAction: (() -> Void)?
    /// The website controlling receiver playback, if any (set by ContentView from the page
    /// cast coordinator, so sheets don't depend on it being in their environment).
    var linkedReceiverSite: (() -> String?)?
    /// Unlink that website before the receiver link closes.
    var unlinkWebsite: (() -> Void)?
    /// The watch party is the selected target (set by ContentView from PhoneTogether).
    var isPartySelected: () -> Bool = { false }
    /// The selected party's room ID, for what websites see as their destination.
    var selectedPartyRoomId: () -> String? = { nil }
    /// Plays items in the party (the first plays, the rest go to Up next), or queues them all.
    var sendToParty: (_ items: [PartyQueueItem], _ queue: Bool) -> Bool = { _, _ in false }
    /// Tells the user why something can't go to the party.
    var partyNotice: (String) -> Void = { _ in }

    /// Casts go to the watch party, not a receiver.
    var partyTargetActive: Bool { isPartySelected() }

    @MainActor var websitePartySelected: Bool { partyTargetActive }

    /// A website's videos for the party, from its start index.
    @MainActor func sendWebsiteToParty(_ request: PageCastRequest) -> Bool {
        let items = request.items.dropFirst(request.startIndex).compactMap(PartyQueueItem.fromPageItem)
        // No onUserMediaAction: this is the website's own request, already in progress.
        return sendToParty(items, false)
    }

    /// Starts a website's linked session in the party (set by ContentView from PhoneTogether).
    var partyLinkStarter: (@MainActor (PageCastRequest) throws -> PageCastPartyLink)?

    @MainActor func startWebsitePartyLink(_ request: PageCastRequest) throws -> PageCastPartyLink {
        guard let partyLinkStarter else { throw PageCastError(code: "receiver_stopped") }
        return try partyLinkStarter(request)
    }

    /// With the party selected, sends a link there and returns true. Links only this phone
    /// can open are refused by the party with a message.
    private func castToPartyIfSelected(url: String, title: String?, headers: [String: String] = [:],
                                       subtitles: [String] = [], queue: Bool = false) -> Bool {
        guard partyTargetActive else { return false }
        _ = sendToParty([PartyQueueItem.of(url: url, title: title, headers: headers, subtitles: subtitles)], queue)
        return true
    }
    let ws = WebSocketClient()
    let coordinator = ConnectionCoordinator()
    /// The connected TV's subtitle style and fonts.
    private(set) lazy var tvSubtitles = TvSubtitleStyleController { [weak self] text in self?.ws.send(text) ?? false }
    let castPlaybackSession = CastPlaybackSession(renderer: CastSystemPlayback.shared)
    private var externalMediaKind = "video"

    @Published var state: ConnectionState = .disconnected
    @Published private(set) var nativeReceiverSelected = false
    /// Playback is aimed at the PlayBridge receiver. A live socket can stand by while this is false.
    @Published private(set) var playBridgeOutputSelected = false
    private(set) var destinationSelectionRevision: UInt64 = 0
    @Published var pairedDevice: PairedDevice?
    /// All TVs we've paired with (history), most-recent first.
    @Published var savedDevices: [PairedDevice] = []
    @Published var remoteTVRecords: [AtvTvRecord] = []
    @Published var remoteTVDiscoveries: [AtvDiscoveredDevice] = []
    @Published var remoteTVScanComplete = false
    @Published var remoteTVRecordsLoaded = false
    @MainActor var pendingPlayBridgeLaunch: (endpoint: String, expires: Date)?
    /// Reachability of saved TVs, keyed by `deviceKey`.
    @Published var onlineStatus: [String: Bool] = [:]

    private let store = PairingStore.shared
    private var routedStreamRegistrations: [PhoneProxyRegistration] = []
    private var subtitleFileServers: [LocalFileServer] = []
    private var pendingSubtitleConfirmations: [String: AnyCancellable] = [:]
    private var cancellables = Set<AnyCancellable>()
    /// The device we're currently bringing up, so we can persist a full record once paired.
    private(set) var connectingDevice: DiscoveredDevice?
    private var savedReconnectDiscovery: AnyCancellable?
    private var savedReconnectGeneration: UUID?
    private var savedReconnectTimeout: DispatchWorkItem?
    private var savedEndpointRefreshTimeout: DispatchWorkItem?
    private var discoveryOwners = 0
    /// Nearby shows Searching for this long, then Search again. Bonjour and Google Cast stay up.
    @Published private(set) var nearbySearchActive = false
    private var nearbySearchWindow: DispatchWorkItem?
    private static let nearbySearchWindowSeconds: TimeInterval = 15
    private var savedReceiverPathMonitor: AtvForegroundPathMonitor?
    private lazy var savedReachability = SavedReceiverReachability(
        keyFor: { $0.uuid.isEmpty ? "\($0.ip):\($0.port)" : $0.uuid },
        probe: { device, completion in
            guard let port = UInt16(exactly: device.wssPort ?? device.port), port > 0 else {
                completion(false)
                return {}
            }
            return Self.isReachable(host: device.ip, port: port, completion: completion)
        },
        publish: { [weak self] results in self?.onlineStatus = results }
    )
    private static let savedReconnectDiscoveryTimeout: TimeInterval = 10
    private var pendingWatchTogetherJoin: (
        id: UUID,
        deviceName: String?,
        continuation: CheckedContinuation<WatchTogetherTvJoinResult, Error>
    )?

    func deviceKey(_ d: PairedDevice) -> String { d.uuid.isEmpty ? "\(d.ip):\(d.port)" : d.uuid }

    init() {
        airPlay.onDestinationSelected = { [weak self] in self?.adoptAirPlayDestination() }
        airPlay.onUpdate = { [weak self] in self?.updateAirPlayState() }
        airPlay.onStop = { [weak self] in self?.releaseCastResources() }
        CastSystemPlayback.shared.onLocalPlaybackBegan = { [weak self] in self?.airPlay.suspendForLocalPlayback() }
        airPlay.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)
        airPlay.$error.compactMap { $0 }.receive(on: RunLoop.main).sink { [weak self] in self?.operationError = $0 }.store(in: &cancellables)
        // Every receiver's reports end up in the coordinator; cast history follows them.
        Publishers.CombineLatest3(coordinator.$playback, coordinator.$playlist, coordinator.$playerIsLive)
            .receive(on: RunLoop.main)
            .sink { [weak self] playback, playlist, live in self?.trackPlayback(playback, playlist: playlist, live: live) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in self?.flushCastProgress() }
            .store(in: &cancellables)
        castPlaybackSession.onCommand = { [weak self] command in
            guard let self, self.isConnected else { return false }
            guard self.isAirPlay || self.isExternalReceiver || self.nativeRemotePolicy.allowsControl(command) else { return false }
            self.control(command)
            return true
        }
        castPlaybackSession.onReconnect = { [weak self] in self?.reconnectActiveCast() }
        castPlaybackSession.onReleaseResources = { [weak self] in self?.releaseCastResources() }
        // The session runs on the main thread (see CastPlaybackSession).
        castPlaybackSession.holdsBetweenItems = { MainActor.assumeIsolated { PhoneQueueCoordinator.shared.active } }
        CastSystemPlayback.shared.onAction = { [weak self] action in
            self?.castPlaybackSession.perform(action) ?? false
        }
        googleCast.onReceiverEnded = { [weak self] in
            guard let self, isExternalReceiver else { return }
            castPlaybackSession.stopLocally()
            releaseCastResources()
            coordinator.clear()
        }
        if let data = UserDefaults.standard.data(forKey: "google_cast_saved_devices") {
            savedExternalReceiverDevices = (try? JSONDecoder().decode([ExternalReceiverDevice].self, from: data)) ?? []
        }
        pairedDevice = store.loadPairedDevice()
        let playBridgeRoute = (UserDefaults.standard.string(forKey: "last_receiver_protocol") ?? "playbridge") == "playbridge"
        nativeReceiverSelected = pairedDevice != nil && playBridgeRoute
        playBridgeOutputSelected = nativeReceiverSelected
        savedDevices = store.loadSavedDevices()
        // Migrate a pre-existing single paired device into the history list.
        if savedDevices.isEmpty, let p = pairedDevice {
            savedDevices = [p]
            store.saveSavedDevices(savedDevices)
        }

        coordinator.onWatchTogetherJoined = { [weak self] json in
            self?.handleWatchTogetherJoined(json)
        }
        // The coordinator delivers on the main queue.
        coordinator.onSubtitleMessage = { [weak self] json, session in
            MainActor.assumeIsolated { self?.tvSubtitles.handle(json, session: session) }
        }

        ws.onMessage = { [weak self] text in
            guard let self, !isExternalReceiver, !isAirPlay else { return }
            let sessionID = ws.capabilitySessionID
            coordinator.handle(text, sessionID: sessionID, isCurrentSession: { [weak self] in
                self?.ws.capabilitySessionID == sessionID && self?.ws.receiverCapabilitySession.snapshot.authenticated == true &&
                    self?.isExternalReceiver == false && self?.isAirPlay == false
            }, takePlaybackRequest: { [weak self] requestId in
                self?.ws.takePlaybackRequest(requestId) ?? false
            })
        }
        ws.onCredentials = { [weak self] creds in self?.persistCredentials(creds) }
        ws.onCapabilities = { [weak self] caps in self?.persistCapabilities(caps) }
        ws.onReceiverCapabilities = { [weak self] id, capabilities in
            // Called on main after authenticated socket/session and revision checks.
            guard let self, self.ws.capabilitySessionID == id, !self.isExternalReceiver, !self.isAirPlay else { return }
            if self.pointerAnchorHeld || self.pointerButtonHeld { self.endPointerGesture() }
            self.receiverCapabilities = capabilities
        }
        ws.onCapabilitySessionStarted = { [weak self] id in
            DispatchQueue.main.async {
                guard let self, self.ws.capabilitySessionID == id else { return }
                self.coordinator.beginReceiverSession(id)
                self.receiverCapabilities = .legacy
                self.pointerAnchorHeld = false
                self.pointerButtonHeld = false
                self.coordinator.clearReceiverMetadata()
            }
        }

        // Re-publish nested object changes so views observing the VM refresh.
        ws.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] value in
                guard let self else { return }
                if isExternalReceiver || isAirPlay {
                    // The sheet reads the socket while AirPlay is the output. Refresh when that link drops.
                    if !value.isConnected {
                        self.failPendingWatchTogetherJoin(WatchTogetherTvJoinError.disconnected())
                        self.objectWillChange.send()
                    }
                    return
                }
                state = value
                handleCastConnectionState(value)
                if !value.isConnected {
                    pendingSubtitleConfirmations.values.forEach { $0.cancel() }
                    pendingSubtitleConfirmations.removeAll()
                    failPendingWatchTogetherJoin(WatchTogetherTvJoinError.disconnected())
                }
            }
            .store(in: &cancellables)
        googleCast.$state.receive(on: RunLoop.main).sink { [weak self] value in
            guard let self, isExternalReceiver, externalReceiver?.protocolID != "browser" else { return }
            state = value
            handleCastConnectionState(value)
            if case .connected(let name, _) = value, var device = externalReceiver {
                device.name = name
                externalReceiver = device
                savedExternalReceiverDevices.removeAll { $0.identity == device.identity }
                savedExternalReceiverDevices.insert(device, at: 0)
                savedExternalReceiverDevices = Array(savedExternalReceiverDevices.prefix(20))
                UserDefaults.standard.set(try? JSONEncoder().encode(savedExternalReceiverDevices), forKey: "google_cast_saved_devices")
            }
            // The receiver may still be fetching media while its control socket
            // reconnects. The casting session owns bounded retention and cleanup.
        }.store(in: &cancellables)
        googleCast.$playback.receive(on: RunLoop.main).sink { [weak self] playback in
            guard let self, isExternalReceiver, externalReceiver?.protocolID != "browser", let playback else { return }
            coordinator.playback = playback
            coordinator.activeContext = playback.state == "stopped" ? "idle" : "player"
        }.store(in: &cancellables)
        // The view model is created on the main actor from the app scene.
        MainActor.assumeIsolated {
            browserReceiver.onActivate = { [weak self] session in
                guard let self else { return }
                let device = browserReceiver.receiver(for: session, lanHost: LocalFileServer.lanIPAddress())
                adoptBrowserReceiver(device, preservingPlayback: false, browserReceiverId: session.receiverId)
            }
            browserReceiver.onPlayback = { [weak self] sessionId, playback in
                self?.applyBrowserPlayback(sessionId, playback)
            }
            browserReceiver.onReadyChanged = { [weak self] in
                self?.syncBrowserConnection()
            }
            browserReceiver.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in
                self?.objectWillChange.send()
            }.store(in: &cancellables)
        }
        rokuBrowser.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)
        dialBrowser.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)
        dlnaBrowser.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)
        googleCastBrowser.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)
        coordinator.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        coordinator.$playback
            .receive(on: RunLoop.main)
            .sink { [weak self] playback in self?.refreshCastPlayback(playback) }
            .store(in: &cancellables)
        browser.$devices
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] devices in self?.refreshSavedEndpoints(devices) }
            .store(in: &cancellables)
        browser.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let monitor = AtvForegroundPathMonitor()
            self.savedReceiverPathMonitor = monitor
            monitor.start { [weak self] in self?.receiverNetworkChanged() }
        }
    }

    // MARK: - Discovery

    func startDiscovery() {
        discoveryOwners += 1
        guard discoveryOwners == 1 else { return }
        browser.start(owner: .userInterface)
        googleCastBrowser.start()
        dlnaBrowser.start()
        rokuBrowser.start()
        openNearbySearchWindow()
    }

    func stopDiscovery() {
        guard discoveryOwners > 0 else { return }
        discoveryOwners -= 1
        guard discoveryOwners == 0 else { return }
        browser.stop(owner: .userInterface)
        googleCastBrowser.stop()
        dlnaBrowser.stop()
        rokuBrowser.stop()
        dialBrowser.stop()
        closeNearbySearchWindow()
    }

    /// Search again. A finished SSDP pass starts over. Bonjour and Google Cast are left running
    /// so devices already found stay on screen.
    func rescan() {
        if discoveryOwners == 0 {
            startDiscovery()
            return
        }
        if !dlnaBrowser.isScanning { dlnaBrowser.start() }
        if !rokuBrowser.isScanning { rokuBrowser.start() }
        openNearbySearchWindow()
    }

    private func openNearbySearchWindow() {
        nearbySearchWindow?.cancel()
        nearbySearchActive = true
        let window = DispatchWorkItem { [weak self] in
            self?.nearbySearchActive = false
            self?.nearbySearchWindow = nil
        }
        nearbySearchWindow = window
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.nearbySearchWindowSeconds, execute: window)
    }

    private func closeNearbySearchWindow() {
        nearbySearchWindow?.cancel()
        nearbySearchWindow = nil
        nearbySearchActive = false
    }

    // MARK: - Connect

    /// Connect to a device found via Bonjour. Reuses a saved token/pin if we've paired with it.
    func connect(to device: DiscoveredDevice) {
        destinationSelectionRevision &+= 1
        let sameReceiver = !isExternalReceiver && pairedDevice.map { SavedReceiverEndpoint.sameIdentity($0, device) } == true
        usePlayBridge(preservingPlayback: sameReceiver && castPlaybackSession.isActive)
        endSavedReconnectDiscovery()
        connectingDevice = device
        let saved = matchingSaved(for: device)
        pairedDevice = saved
        state = .connecting
        ws.connect(
            ip: device.ip,
            port: device.port,
            token: saved?.token ?? "",
            serverName: device.name,
            deviceName: store.localDeviceName,
            deviceUUID: store.localDeviceUUID,
            wssPort: device.wssPort,
            certFingerprint: saved?.certFingerprint
        )
    }

    func connectExternalReceiver(_ device: ExternalReceiverDevice, preservingPlayback: Bool = false) {
        if device.protocolID == "browser" {
            MainActor.assumeIsolated {
                let match = browserReceiver.state.ready.last { $0.sessionId == device.id }
                    ?? browserReceiver.state.ready.last { !$0.receiverId.isEmpty && $0.receiverId == selectedBrowserReceiverId }
                let target = match.map { browserReceiver.receiver(for: $0, lanHost: LocalFileServer.lanIPAddress()) } ?? device
                adoptBrowserReceiver(target, preservingPlayback: preservingPlayback, browserReceiverId: match?.receiverId)
            }
            return
        }
        selectedBrowserReceiverId = nil
        destinationSelectionRevision &+= 1
        guard device.protocolID != "dial" else { operationError = "DIAL devices require a supported receiver app; generic video sending is unavailable."; return }
        airPlay.disconnect()
        let preservingPlayback = (preservingPlayback || castPlaybackSession.isActive) && externalReceiver?.identity == device.identity
        // Switching devices leaves the previous one playing; nothing is stopped.
        if !preservingPlayback { endCastSessionKeepingServedMedia() }
        endSavedReconnectDiscovery()
        let device = (googleCastBrowser.devices + dlnaBrowser.devices + rokuBrowser.devices).first { $0.identity == device.identity } ?? device
        nativeReceiverSelected = false
        playBridgeOutputSelected = false
        externalReceiver = device
        connectingDevice = nil
        ws.disconnect()
        if !preservingPlayback {
            coordinator.clear()
            coordinator.activeContext = "idle"
        }
        operationError = nil
        state = .connecting
        UserDefaults.standard.set("google_cast", forKey: "last_receiver_protocol")
        googleCast.connect(device)
    }

    func forgetExternalReceiver(_ device: ExternalReceiverDevice) {
        savedExternalReceiverDevices.removeAll { $0.identity == device.identity }
        UserDefaults.standard.set(try? JSONEncoder().encode(savedExternalReceiverDevices), forKey: "google_cast_saved_devices")
    }

    private func usePlayBridge(preservingPlayback: Bool = false) {
        airPlay.disconnect()
        // Switching devices leaves the previous one playing; nothing is stopped.
        if !preservingPlayback { endCastSessionKeepingServedMedia() }
        externalReceiver = nil
        googleCast.disconnect()
        nativeReceiverSelected = true
        playBridgeOutputSelected = true
        UserDefaults.standard.set("playbridge", forKey: "last_receiver_protocol")
    }

    /// Manual IP entry (no Bonjour). Pairs if we have no token for this address.
    func connectManual(ip: String, port: Int = ProtocolConstants.defaultPort, wssPort: Int? = nil) {
        let device = DiscoveredDevice(ip: ip, port: port, name: ip, wssPort: wssPort)
        connect(to: device)
    }

    /// Retry the last chosen receiver after launch or a return from the background.
    /// An explicit disconnect selects this phone, and pairing/security failures need
    /// user action rather than an automatic retry.
    func reconnectLastReceiverIfNeeded() {
        if isAirPlay { airPlay.refreshRoute(); return }
        guard PlayOnPreferences.autoConnectEnabled() else { return }
        switch state {
        case .disconnected, .error:
            break
        default:
            return
        }

        let route = UserDefaults.standard.string(forKey: "last_receiver_protocol")
        if route == "google_cast" {
            guard GoogleCastNativeAvailability.isAvailable else { return }
            switch googleCast.state {
            case .disconnected, .error:
                if let device = externalReceiver ?? savedExternalReceiverDevices.first {
                    connectExternalReceiver(device, preservingPlayback: castPlaybackSession.isActive)
                }
            default:
                break
            }
        } else if route == nil || route == "playbridge" {
            guard pairedDevice != nil else { return }
            switch ws.state {
            case .disconnected, .error:
                reconnectSaved()
            default:
                break
            }
        }
    }

    /// Reconnect to the previously paired PlayBridge device.
    func reconnectSaved() { reconnectSaved(toHost: nil) }
    func reconnectSaved(toHost host: String?) {
        let route = UserDefaults.standard.string(forKey: "last_receiver_protocol")
        guard route != "google_cast", route != "this_phone" else { return }
        refreshSavedEndpoints(browser.devices)
        guard let saved = pairedDevice else { return }
        state = .connecting
        endSavedReconnectDiscovery()
        connectingDevice = DiscoveredDevice(ip: host ?? saved.ip, port: saved.port, name: saved.name,
                                            uuid: saved.uuid, wssPort: saved.wssPort)
        ws.connect(
            ip: host ?? saved.ip,
            port: saved.port,
            token: saved.token ?? "",
            serverName: saved.name,
            deviceName: store.localDeviceName,
            deviceUUID: store.localDeviceUUID,
            wssPort: saved.wssPort,
            certFingerprint: saved.certFingerprint
        )
        beginSavedReconnectDiscovery(for: saved)
    }

    /// Connect to a specific saved TV from the history list.
    func connectSaved(_ device: PairedDevice) {
        destinationSelectionRevision &+= 1
        let current = savedDevices.first { deviceKey($0) == deviceKey(device) } ?? device
        let device = SavedReceiverEndpoint.refresh(current, from: browser.devices)
        let sameReceiver = !isExternalReceiver && pairedDevice.map { deviceKey($0) == deviceKey(device) } == true
        usePlayBridge(preservingPlayback: sameReceiver && castPlaybackSession.isActive)
        endSavedReconnectDiscovery()
        pairedDevice = device
        store.savePairedDevice(device) // Selection must survive even when the receiver is stopped.
        state = .connecting
        connectingDevice = DiscoveredDevice(ip: device.ip, port: device.port, name: device.name,
                                            uuid: device.uuid, wssPort: device.wssPort)
        ws.connect(
            ip: device.ip,
            port: device.port,
            token: device.token ?? "",
            serverName: device.name,
            deviceName: store.localDeviceName,
            deviceUUID: store.localDeviceUUID,
            wssPort: device.wssPort,
            certFingerprint: device.certFingerprint
        )
        beginSavedReconnectDiscovery(for: device)
    }

    /// Keep launch reconnect discovery independent of the discovery screen. The stored
    /// endpoint is tried immediately; a live Bonjour endpoint for the same UUID replaces
    /// it once, without disturbing the receiver's token, pin, or capabilities.
    private func beginSavedReconnectDiscovery(for saved: PairedDevice) {
        guard !saved.uuid.isEmpty else { return }

        let generation = UUID()
        savedReconnectGeneration = generation
        browser.start(owner: .savedReconnect)
        savedReconnectDiscovery = browser.$devices
            .receive(on: RunLoop.main)
            .sink { [weak self] devices in
                guard let live = devices.first(where: { SavedReceiverEndpoint.sameUUID($0.uuid, saved.uuid) }) else { return }
                // `$devices` can synchronously emit its current value while the
                // cancellable is still being assigned. Defer handling so cleanup can
                // always cancel the installed subscription and prevent duplicate retries.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.savedReconnectGeneration == generation else { return }
                    self.handleSavedReconnectEndpoint(live, replacing: saved)
                }
            }

        let timeout = DispatchWorkItem { [weak self] in
            self?.endSavedReconnectDiscovery()
        }
        savedReconnectTimeout = timeout
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.savedReconnectDiscoveryTimeout,
            execute: timeout
        )
    }

    private func handleSavedReconnectEndpoint(
        _ live: DiscoveredDevice,
        replacing saved: PairedDevice
    ) {
        let refreshed = SavedReceiverEndpoint.refresh(saved, from: [live])
        guard !SavedReceiverEndpoint.sameAddress(refreshed, saved) else { return }
        endSavedReconnectDiscovery()
        refreshSavedEndpoints([live])
        // Refresh the next connection without interrupting a healthy active session.
        guard !ws.state.isConnected else { return }
        pairedDevice = refreshed
        connectingDevice = DiscoveredDevice(
            ip: refreshed.ip,
            port: refreshed.port,
            name: refreshed.name,
            uuid: refreshed.uuid,
            wssPort: refreshed.wssPort
        )
        ws.connect(
            ip: refreshed.ip,
            port: refreshed.port,
            token: refreshed.token ?? "",
            serverName: refreshed.name,
            deviceName: store.localDeviceName,
            deviceUUID: store.localDeviceUUID,
            wssPort: refreshed.wssPort,
            certFingerprint: refreshed.certFingerprint
        )
    }

    private func endSavedReconnectDiscovery() {
        savedReconnectGeneration = nil
        savedReconnectTimeout?.cancel()
        savedReconnectTimeout = nil
        savedReconnectDiscovery?.cancel()
        savedReconnectDiscovery = nil
        browser.stop(owner: .savedReconnect)
    }

    /// Remove one saved TV from history (and disconnect if it's the active one).
    func forget(_ device: PairedDevice) {
        endSavedReconnectDiscovery()
        let list = SavedReceiverEndpoint.removingDevice(device, from: store.loadSavedDevices(), keyFor: deviceKey)
        store.saveSavedDevices(list)
        savedDevices = list
        savedReachability.recheck(savedDevices)
        if let active = pairedDevice, deviceKey(active) == deviceKey(device) {
            ws.disconnect()
            store.clearPairedDevice()
            pairedDevice = nil
            connectingDevice = nil
        }
    }

    /// Drop only the failing TV's stale saved entry, token, and TLS pin, then start a fresh
    /// code-verified pairing flow with the TV currently answering at that address.
    func pairAgain() {
        let saved = pairedDevice
        let fallback = connectingDevice.map {
            PairedDevice(ip: $0.ip, port: $0.port, name: $0.name, uuid: $0.uuid, wssPort: $0.wssPort)
        }
        guard let source = saved ?? fallback else { return }
        let target = SavedReceiverEndpoint.repairingTarget(from: source, discovered: browser.devices)
        if let saved {
            forget(saved)
        } else {
            endSavedReconnectDiscovery()
            ws.disconnect()
            connectingDevice = nil
        }
        pairFresh(at: target)
    }

    private func pairFresh(at target: DiscoveredDevice) {
        destinationSelectionRevision &+= 1
        usePlayBridge(preservingPlayback: false)
        endSavedReconnectDiscovery()
        connectingDevice = target
        pairedDevice = nil
        state = .connecting
        ws.connect(
            ip: target.ip,
            port: target.port,
            token: "",
            serverName: target.name,
            deviceName: store.localDeviceName,
            deviceUUID: store.localDeviceUUID,
            wssPort: target.wssPort,
            certFingerprint: nil
        )
    }

    /// A bounded Bonjour refresh updates saved UUIDs even in the saved-device sheet.
    /// External discovery remains confined to the setup/discovery screen.
    func pingSavedDevices() {
        if savedDevices.contains(where: { !$0.uuid.isEmpty }) {
            if savedEndpointRefreshTimeout == nil { browser.start(owner: .savedDevices) }
            savedEndpointRefreshTimeout?.cancel()
            let timeout = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.browser.stop(owner: .savedDevices)
                self.savedEndpointRefreshTimeout = nil
            }
            savedEndpointRefreshTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
        }
        refreshSavedEndpoints(browser.devices)
    }

    private func refreshSavedEndpoints(_ devices: [DiscoveredDevice]) {
        let refreshed = SavedReceiverEndpoint.refreshHistory(savedDevices, from: devices)
        let changedAddresses = zip(savedDevices, refreshed).compactMap { old, new in
            SavedReceiverEndpoint.sameAddress(old, new) ? nil : new
        }
        if refreshed != savedDevices {
            savedDevices = refreshed
            store.saveSavedDevices(refreshed)
        }
        if let current = pairedDevice {
            let updated = SavedReceiverEndpoint.refresh(current, from: devices)
            if updated != current {
                pairedDevice = updated
                store.savePairedDevice(updated)
            }
        }
        if !changedAddresses.isEmpty { savedReachability.invalidate() }
        savedReachability.recheck(refreshed)
    }

    private func receiverNetworkChanged() {
        savedReachability.invalidate()
        browser.restart()
        pingSavedDevices()
    }

    private static func isReachable(host: String, port: UInt16, timeout: TimeInterval = 2.0, completion: @escaping (Bool) -> Void) -> () -> Void {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { completion(false); return {} }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        var finished = false
        var pendingTimeout: DispatchWorkItem?
        func finish(_ ok: Bool) {
            if finished { return }
            finished = true
            pendingTimeout?.cancel()
            pendingTimeout = nil
            conn.stateUpdateHandler = nil
            conn.cancel()
            completion(ok)
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            case .failed, .cancelled: finish(false)
            default: break
            }
        }
        conn.start(queue: .main)
        let deadline = DispatchWorkItem { finish(false) }
        pendingTimeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: deadline)
        return { finish(false) }
    }

    private func upsertSaved(_ device: PairedDevice) {
        var list = store.loadSavedDevices()
        list.removeAll { deviceKey($0) == deviceKey(device) }
        list.insert(device, at: 0)
        store.saveSavedDevices(list)
        savedDevices = list
        savedReachability.recheck(SavedReceiverEndpoint.refreshHistory(list, from: browser.devices))
    }

    func disconnect() { leaveReceiver(keepingServedMedia: false) }

    /// Close the receiver link and aim playback at this phone. `keepingServedMedia` leaves
    /// the phone's file server, stream relays and subtitle servers running, so a TV playing
    /// media this phone serves keeps going until the phone can no longer serve it.
    private func leaveReceiver(keepingServedMedia: Bool) {
        destinationSelectionRevision &+= 1
        nativeReceiverSelected = false
        playBridgeOutputSelected = false
        onUserMediaAction?()
        airPlay.disconnect()
        state = .disconnected
        if keepingServedMedia { endCastSessionKeepingServedMedia() } else { endCastSession() }
        UserDefaults.standard.set("this_phone", forKey: "last_receiver_protocol")
        pendingSubtitleConfirmations.values.forEach { $0.cancel() }
        pendingSubtitleConfirmations.removeAll()
        if !keepingServedMedia {
            subtitleFileServers.forEach { $0.stop() }
            subtitleFileServers.removeAll()
        }
        if isExternalReceiver {
            // Clear routing intent before the transport publishes its disconnect state.
            selectedBrowserReceiverId = nil
            externalReceiver = nil
            googleCast.disconnect()
            state = .disconnected
            coordinator.clear()
            coordinator.activeContext = "idle"
            if !keepingServedMedia { routedStreamRegistrations.removeAll() }
            return
        }
        if !keepingServedMedia { routedStreamRegistrations.removeAll() }
        endSavedReconnectDiscovery()
        ws.disconnect()
    }

    /// A PlayBridge socket is up. This phone or AirPlay can still be the selected output.
    var playBridgeLinkConnected: Bool {
        ws.isConnected && pairedDevice != nil && externalReceiver == nil
    }

    /// Non-nil while the TV plays media this phone serves (phone files, streams relayed
    /// through the phone, AirPlay from this phone). It may cut out after switching to this
    /// phone, so the picker confirms first. The value names what is playing, when known.
    var phoneServedTVPlayback: String? {
        let title = castPlaybackSession.snapshot?.title ?? ""
        if isAirPlay { return airPlay.playing || airPlay.buffering ? title : nil }
        let serving = !routedStreamRegistrations.isEmpty || LocalFileServer.shared.isServing
        guard serving, castPlaybackSession.isActive else { return nil }
        if isExternalReceiver { return isConnected ? title : nil }
        return playBridgeOutputSelected && playBridgeLinkConnected ? title : nil
    }

    /// Aim playback at this phone. Nothing is stopped on the TV: the receiver link closes
    /// (pairing is kept, so picking the TV again reconnects), and media this phone serves
    /// keeps being served while it can. It may still cut out later, e.g. in the background.
    func selectThisPhone() {
        leaveReceiver(keepingServedMedia: true)
    }

    /// Aim playback at the PlayBridge receiver. An open socket is reused.
    func selectNativeReceiver() {
        guard externalReceiver == nil, let device = pairedDevice else { return }
        destinationSelectionRevision &+= 1
        if airPlay.selected { airPlay.disconnect() }
        nativeReceiverSelected = true
        playBridgeOutputSelected = true
        UserDefaults.standard.set("playbridge", forKey: "last_receiver_protocol")
        if ws.isConnected {
            state = ws.state
        } else {
            connectSaved(device)
        }
    }

    /// Submit the 6-digit SAS code the user read off the TV during pairing.
    func submitPairingCode(_ code: String) { ws.submitPairingCode(code) }

    func forgetDevice() {
        endCastSession()
        if let active = pairedDevice { forget(active); return }
        ws.disconnect()
        store.clearPairedDevice()
        connectingDevice = nil
    }

    // MARK: - Commands

    var isConnected: Bool { state.isConnected }
    var supportsQueueV1: Bool {
        let features = Set(pairedDevice?.features ?? [])
        return ["queue_crud_v1", "stable_item_ids", "command_results"]
            .allSatisfy(features.contains)
    }

    func cast(urlString: String, title: String? = nil) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onUserMediaAction?()
        if castToPartyIfSelected(url: trimmed, title: title) { return }
        if isAirPlay { sendAirPlayURL(trimmed, title: title, headers: [:], contentType: nil); return }
        if isExternalReceiver { sendExternalReceiverURL(trimmed, title: title, contentType: nil, headers: [:]); return }
        SenderDebugNetwork.request("Cast output", url: trimmed)
        sendMediaCommand(WireProtocol.singleVideoCommand(url: trimmed, title: title, languages: castLanguages))
    }

    /// The phone's preferred audio and subtitle languages (Settings → Audio & subtitles), sent
    /// with video casts so a TV that supports them opens the matching tracks.
    var castLanguages: WireProtocol.CastLanguages {
        let preferences = PhonePlayerPreferences.load(from: .standard)
        return .init(audio: preferences.audioLanguage,
                     subtitles: preferences.subtitlesEnabled ? preferences.subtitleLanguage : nil)
    }

    /// A PlayBridge receiver is connected, so a list of phone files can be started on it
    /// (Play all, Shuffle, Slideshow). Unlike `localQueueSupported`, it doesn't need the
    /// receiver's player to be open already.
    var localListSupported: Bool {
        isConnected && playBridgeOutputSelected && !isAirPlay && !isExternalReceiver
    }

    /// Local library media is already served by this phone; do not wrap its LAN URL in a remote proxy.
    /// The receiver's open player takes queue adds (adding to a queue another sender started).
    var localQueueSupported: Bool {
        isConnected && playBridgeOutputSelected && !isAirPlay && !isExternalReceiver && nativeRemotePolicy.allowsQueue("append")
    }

    /// The receiver can move queued items, so Play next can place them after the current one.
    var localQueueReorders: Bool { localQueueSupported && supportsQueueV1 && nativeRemotePolicy.allowsQueue("move") }

    /// Appends one phone file (already served by this phone) to the receiver's queue under
    /// `itemId`, tied to `playbackId`, and waits for the receiver to confirm it.
    func queueLocalMedia(url: String, title: String, contentType: String, displayDurationMs: Int? = nil,
                         visualMetadata: [String: Any]? = nil, itemId: String, playbackId: String) async -> QueueCommandResult? {
        guard localQueueSupported, supportsQueueV1 else { return nil }
        let kind = contentType.hasPrefix("image/") ? "image" : contentType.hasPrefix("audio/") ? "audio" : "video"
        let requestID = UUID().uuidString
        let command = WireProtocol.queueVideoCommand(
            url: url, title: title, contentType: contentType, mediaKind: kind,
            languages: kind == "video" ? castLanguages : .none, playbackId: playbackId, useQueueV1: true, displayDurationMs: displayDurationMs,
            itemId: itemId, visualMetadata: visualMetadata, requestID: requestID
        )
        return await sendConfirmedQueueCommand(command, requestID: requestID)
    }

    /// Sends a queue command carrying `requestID` and waits for the receiver's result.
    /// Nil when it couldn't be sent or wasn't confirmed in time.
    func sendConfirmedQueueCommand(_ command: String, requestID: String, timeout: TimeInterval = 8) async -> QueueCommandResult? {
        await withCheckedContinuation { (continuation: CheckedContinuation<QueueCommandResult?, Never>) in
            var finished = false
            var subscription: AnyCancellable?
            let finish: (QueueCommandResult?) -> Void = { result in
                guard !finished else { return }
                finished = true
                subscription?.cancel()
                continuation.resume(returning: result)
            }
            subscription = coordinator.$lastCommandResult
                .compactMap { $0 }
                .filter { $0.requestId == requestID }
                .first()
                .receive(on: DispatchQueue.main)
                .sink { finish($0) }
            guard ws.send(command) else { finish(nil); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }

    /// False when it couldn't be sent to a PlayBridge receiver; AirPlay and external
    /// receivers load asynchronously and report their own errors.
    @discardableResult
    func castLocalMedia(url: String, title: String, contentType: String, subtitles: [String] = [], displayDurationMs: Int? = nil,
                        visualMetadata: [String: Any]? = nil, itemId: String? = nil) -> Bool {
        onUserMediaAction?()
        if partyTargetActive {
            partyNotice("Files stored on this phone can't be played in a watch party.")
            return false
        }
        if isAirPlay { sendAirPlayURL(url, title: title, headers: [:], contentType: contentType, local: true); return true }
        let kind = contentType.hasPrefix("image/") ? "image" : contentType.hasPrefix("audio/") ? "audio" : "video"
        noteNewCast(mediaKind: kind, title: title)
        if isExternalReceiver, let mediaURL = URL(string: url) {
            Task { @MainActor in
                do { _ = try await externalLoad(url: mediaURL, title: title, contentType: contentType) }
                catch { operationError = "Couldn’t send this file to the connected device. Check the connection and supported media formats." }
            }
            return true
        }
        guard playBridgeOutputSelected else { return false }
        return ws.send(WireProtocol.singleVideoCommand(url: url, title: title, contentType: contentType, subtitles: subtitles,
                                                       mediaKind: kind, languages: kind == "video" ? castLanguages : .none,
                                                       displayDurationMs: displayDurationMs, itemId: itemId,
                                                       visualMetadata: visualMetadata))
    }

    /// Cast an arbitrary media URL with optional request headers (IPTV channels and
    /// saved collection items, which may require a Referer/User-Agent).
    func castMedia(url: String, title: String? = nil, headers: [String: String] = [:], contentType: String? = nil) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onUserMediaAction?()
        if castToPartyIfSelected(url: trimmed, title: title, headers: headers) { return }
        if isAirPlay { sendAirPlayURL(trimmed, title: title, headers: headers, contentType: contentType); return }
        if isExternalReceiver { sendExternalReceiverURL(trimmed, title: title, contentType: contentType, headers: headers); return }
        SenderDebugNetwork.request("Cast output", url: trimmed, headers: headers)
        sendMediaCommand(WireProtocol.singleVideoCommand(
            url: trimmed,
            title: title,
            contentType: contentType,
            subtitles: [],
            headers: headers,
            detectedBy: "iptv",
            languages: castLanguages
        ))
    }

    /// Cast a browser-detected stream: chosen quality URL (or the master), `mediaHeaders`,
    /// attached subtitles. Mirrors the Android `CastSheet` → `createSingleVideoCommandJson` path.
    func castStream(_ video: DetectedVideo, quality: VideoQuality? = nil, subtitles: [String] = [], playerMode: String? = nil) {
        onUserMediaAction?()
        if castToParty(video, quality: quality, subtitles: subtitles, queue: false) { return }
        if isAirPlay {
            sendAirPlayURL(quality?.url ?? video.url, title: video.displayTitle,
                headers: VideoDetector.mediaHeaders(for: video), contentType: video.contentType,
                subtitles: subtitles.compactMap { URL(string: $0).map { AirPlaySubtitleSource(url: $0, headers: [:], title: "Subtitle") } })
            return
        }
        if isExternalReceiver {
            guard subtitles.isEmpty else { operationError = "External subtitles are not supported by this receiver adapter yet."; return }
            sendExternalReceiverURL(quality?.url ?? video.url, title: video.displayTitle, contentType: video.contentType, headers: VideoDetector.mediaHeaders(for: video))
            return
        }
        let url = quality?.url ?? video.url
        let headers = VideoDetector.mediaHeaders(for: video)
        let kind = video.isImage ? "image" : video.isAudio ? "audio" : "video"
        SenderDebugNetwork.request("Browser cast output", url: url, headers: headers)
        sendMediaCommand(WireProtocol.singleVideoCommand(
            url: url,
            title: video.displayTitle,
            contentType: video.contentType,
            subtitles: subtitles,
            mediaKind: kind,
            headers: headers,
            detectedBy: video.detectedBy,
            playerMode: playerMode,
            languages: kind == "video" ? castLanguages : .none
        ))
    }

    /// With the party selected, sends a detected video there (direct link, page headers) and
    /// returns true. Pictures aren't shared in parties.
    @discardableResult
    func castToParty(_ video: DetectedVideo, quality: VideoQuality? = nil, subtitles: [String] = [], queue: Bool) -> Bool {
        guard partyTargetActive else { return false }
        if video.isImage {
            partyNotice(queue ? "Pictures can't be added to the party queue." : "Pictures can't be shared in a watch party yet.")
            return true
        }
        _ = sendToParty([PartyQueueItem.of(url: quality?.url ?? video.url, title: video.displayTitle,
                                           headers: VideoDetector.mediaHeaders(for: video),
                                           // Subtitles this phone serves can't reach the others.
                                           subtitles: subtitles.filter { PartyMediaURL.evaluate($0).rejection == nil })], queue)
        return true
    }

    /// Retain phone routes beyond sheet dismissal and across queued items.
    @MainActor
    func sendRoutedStream(_ media: RoutedStream, video: DetectedVideo, subtitles: [RoutedStream], queue: Bool, subtitleTitles: [String] = [], airPlayRequest: UUID? = nil) async throws {
        onUserMediaAction?()
        let kind = video.isImage ? "image" : video.isAudio ? "audio" : "video"
        let contentType = video.contentType ?? ((video.isImage || video.isAudio)
            ? URL(string: video.url).map(LocalFileServer.mimeType(for:)) : nil)
        let historyCommand = WireProtocol.singleVideoCommand(
            url: media.sourceURL ?? video.url, title: video.displayTitle,
            contentType: contentType, subtitles: subtitles.compactMap(\.sourceURL),
            subtitleResources: subtitles.map { sub in
                ["url": sub.sourceURL ?? sub.url.absoluteString,
                 "headers": sub.sourceURL == nil ? sub.headers : sub.sourceHeaders] as [String: Any]
            },
            mediaKind: kind,
            headers: media.sourceURL == nil ? VideoDetector.mediaHeaders(for: video) : media.sourceHeaders,
            detectedBy: video.detectedBy)
        if isAirPlay {
            let request = airPlayRequest ?? airPlay.beginRequest(queue: queue)
            guard airPlay.generation == request else { throw CancellationError() }
            let routed = try await prepareAirPlayMedia(media, contentType: contentType)
            guard isAirPlay else { throw CancellationError() }
            let sources = subtitles.enumerated().map { index, sub in
                AirPlaySubtitleSource(url: sub.url, headers: sub.headers,
                    title: subtitleTitles.indices.contains(index) ? subtitleTitles[index] : "Subtitle \(index + 1)")
            }
            try await airPlay.send(media: routed, title: video.displayTitle, kind: kind, subtitles: sources, queue: queue, request: request)
            if !queue { recordCast(historyCommand) }
            return
        }
        if isExternalReceiver {
            guard !queue, subtitles.isEmpty else { throw StreamRoutingError.message("Queueing and external subtitles are not supported by this receiver adapter yet.") }
            let target = destinationID
            noteNewCast(mediaKind: kind, title: video.displayTitle)
            let extra = try await externalLoad(url: media.url, title: video.displayTitle,
                contentType: video.kind == .hls ? "application/vnd.apple.mpegurl" : contentType, headers: media.headers)
            guard destinationID == target, isExternalReceiver, isConnected else { throw CancellationError() }
            routedStreamRegistrations = [media.registration, extra].compactMap { $0 }
            recordCast(historyCommand)
            return
        }
        guard playBridgeOutputSelected else { throw StreamRoutingError.message("This phone is the selected output.") }
        if !queue {
            noteNewCast(mediaKind: kind, title: video.displayTitle)
            routedStreamRegistrations.removeAll()
        }
        guard !queue || nativeRemotePolicy.allowsQueue("append") else { throw StreamRoutingError.message("Queueing is unavailable on this receiver.") }
        routedStreamRegistrations.append(contentsOf: ([media] + subtitles).compactMap(\.registration))
        let urls = subtitles.map { $0.url.absoluteString }
        let resources: [[String: Any]] = subtitles.map { subtitle in
            var resource: [String: Any] = ["url": subtitle.url.absoluteString]
            if !subtitle.headers.isEmpty { resource["headers"] = subtitle.headers }
            return resource
        }
        let languages = kind == "video" ? castLanguages : .none
        let message = queue
            ? WireProtocol.queueVideoCommand(url: media.url.absoluteString, title: video.displayTitle,
                contentType: contentType, subtitles: urls, subtitleResources: resources,
                mediaKind: kind, headers: media.headers, detectedBy: video.detectedBy, languages: languages)
            : WireProtocol.singleVideoCommand(url: media.url.absoluteString, title: video.displayTitle,
                contentType: contentType, subtitles: urls, subtitleResources: resources,
                mediaKind: kind, headers: media.headers, detectedBy: video.detectedBy, languages: languages)
        if ws.send(message) { recordCast(historyCommand) }
    }

    /// Queue a browser-detected stream.
    func queueStream(_ video: DetectedVideo, quality: VideoQuality? = nil, subtitles: [String] = [], playerMode: String? = nil) {
        onUserMediaAction?()
        if castToParty(video, quality: quality, subtitles: subtitles, queue: true) { return }
        if isAirPlay {
            sendAirPlayURL(quality?.url ?? video.url, title: video.displayTitle,
                headers: VideoDetector.mediaHeaders(for: video), contentType: video.contentType, queue: true,
                subtitles: subtitles.compactMap { URL(string: $0).map { AirPlaySubtitleSource(url: $0, headers: [:], title: "Subtitle") } })
            return
        }
        guard !isExternalReceiver else { operationError = "Queueing is not supported by this receiver adapter yet."; return }
        guard nativeRemotePolicy.allowsQueue("append") else { return }
        let url = quality?.url ?? video.url
        let headers = VideoDetector.mediaHeaders(for: video)
        let kind = video.isImage ? "image" : video.isAudio ? "audio" : "video"
        SenderDebugNetwork.request("Browser queue output", url: url, headers: headers)
        sendMediaCommand(WireProtocol.queueVideoCommand(
            url: url,
            title: video.displayTitle,
            contentType: video.contentType,
            subtitles: subtitles,
            mediaKind: kind,
            headers: headers,
            detectedBy: video.detectedBy,
            playerMode: playerMode,
            languages: kind == "video" ? castLanguages : .none,
            playbackId: supportsQueueV1 ? coordinator.playlist?.playbackId : nil,
            useQueueV1: supportsQueueV1
        ))
    }

    /// Open a URL on the TV browser.
    func browseTo(url: String, browserMode: String? = nil, desktopMode: Bool = false) {
        guard !isExternalReceiver else { operationError = "This receiver cannot open a browser page."; return }
        guard playBridgeOutputSelected else { return }
        guard nativeRemotePolicy.allowsLaunch(browserMode) else { return }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onUserMediaAction?()
        SenderDebugNetwork.request("Browser command output", url: trimmed)
        let mode = !nativeRemotePolicy.isLegacy && (browserMode == nil || browserMode == "tv")
            ? nativeRemotePolicy.launchEngines.first : browserMode
        ws.send(WireProtocol.browserCommand(
            url: trimmed,
            browserMode: mode,
            desktopMode: desktopMode
        ))
    }

    func control(_ command: String, onSent: (() -> Void)? = nil) {
        guard isAirPlay || isExternalReceiver || nativeRemotePolicy.allowsControl(command) else { return }
        if command == "stop" || command == "end_receiver" { onUserMediaAction?() }
        if isAirPlay {
            switch command {
            case "play": airPlay.play()
            case "pause": airPlay.pause()
            case "play_pause": airPlay.toggle()
            case "stop": airPlay.stop()
            case "next": airPlay.next()
            case "seek_back": airPlay.seek(airPlay.position - 10)
            case "seek_forward": airPlay.seek(airPlay.position + 10)
            default:
                if command.hasPrefix("seek_to:"), let ms = Double(command.dropFirst(8)) { airPlay.seek(ms / 1000) }
                if command.hasPrefix("sub_track:") { airPlay.selectSubtitle(Int(command.dropFirst(10))) }
                if command.hasPrefix("audio_track:"), let id = Int(command.dropFirst(12)) { airPlay.selectAudio(id) }
            }
            onSent?()
            return
        }
        guard isConnected else { operationError = "Reconnect to the receiver to control playback."; return }
        if command == "play" {
            castPlaybackSession.allowNewPlayback()
            CastSystemPlayback.shared.userRequestedPlayback()
        }
        guard isExternalReceiver else {
            if ws.send(WireProtocol.controlCommand(command)) {
                onSent?()
                if command == "stop" {
                    castPlaybackSession.stopLocally()
                    releaseCastResources()
                }
            }
            return
        }
        let target = destinationID
        Task { @MainActor in
            do {
                if externalReceiver?.protocolID == "browser" {
                    try await controlBrowser(command)
                } else {
                    try await googleCast.control(command)
                }
                if destinationID == target { onSent?() }
                if destinationID == target, command == "stop" || command == "end_receiver" {
                    castPlaybackSession.stopLocally()
                    releaseCastResources()
                }
            }
            catch { operationError = error.localizedDescription }
        }
    }

    func addSubtitle(url: String, headers: [String: String] = [:], label: String? = nil) -> Bool {
        guard isConnected, !isExternalReceiver else { return false }
        if isAirPlay {
            guard let source = URL(string: url), ["http", "https"].contains(source.scheme?.lowercased() ?? ""),
                  airPlay.current != nil, !airPlay.preparing else { return false }
            airPlay.addSubtitle(.init(url: source, headers: headers, title: label ?? "Added subtitle"))
            return true
        }
        let policy = nativeRemotePolicy
        let structured = pairedDevice?.features?.contains("subtitle_resource_add_v1") == true &&
            (policy.isLegacy || policy.tracks.contains("subtitle_resource_add"))
        if !policy.isLegacy && !structured {
            return headers.isEmpty && policy.tracks.contains("subtitle_url_add") && ws.send(WireProtocol.controlCommand("add_subtitle:\(url)"))
        }
        guard structured else {
            return headers.isEmpty && ws.send(WireProtocol.controlCommand("add_subtitle:\(url)"))
        }
        let requestID = UUID().uuidString
        guard ws.send(WireProtocol.addSubtitleCommand(url: url, headers: headers, label: label,
                                                      requestID: requestID)) else { return false }
        pendingSubtitleConfirmations[requestID] = coordinator.$lastCommandResult
            .compactMap { $0 }
            .filter { $0.requestId == requestID }
            .first()
            .sink { [weak self] result in
                guard let self else { return }
                self.pendingSubtitleConfirmations.removeValue(forKey: requestID)
                if !result.ok {
                    self.operationError = result.error == "no_active_playback" ? "No video is playing on the receiver."
                        : result.error == "subtitle_unavailable" ? "The receiver could not load this subtitle."
                        : "The receiver did not accept this subtitle."
                }
            }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, let pending = self.pendingSubtitleConfirmations.removeValue(forKey: requestID) else { return }
            pending.cancel()
            self.operationError = "The receiver did not confirm this subtitle."
        }
        return true
    }

    func serveLocalSubtitle(_ fileURL: URL) async -> String? {
        let server = LocalFileServer()
        guard let url = await server.serve(fileURL: fileURL) else { return nil }
        if subtitleFileServers.count >= 16 { subtitleFileServers.removeFirst().stop() }
        subtitleFileServers.append(server)
        return url
    }

    func setCastVolume(_ level: Double) {
        guard isExternalReceiver else { return }
        if externalReceiver?.protocolID == "browser" {
            let fraction = min(1, max(0, level))
            Task { @MainActor in
                guard let sessionId = alignedBrowserSessionID() else { return }
                do { try await browserReceiver.control(sessionId: sessionId, action: "set_volume", value: fraction) }
                catch { operationError = error.localizedDescription }
            }
            return
        }
        Task { @MainActor in
            do { try await googleCast.setVolume(level) }
            catch { operationError = error.localizedDescription }
        }
    }

    private func adoptBrowserReceiver(_ device: ExternalReceiverDevice, preservingPlayback: Bool, browserReceiverId: String? = nil) {
        let nextReceiverId = browserReceiverId.flatMap { $0.isEmpty ? nil : $0 }
        let sameBrowser = externalReceiver?.protocolID == "browser" && nextReceiverId != nil && nextReceiverId == selectedBrowserReceiverId
        destinationSelectionRevision &+= 1
        let keep = (preservingPlayback || castPlaybackSession.isActive) && (externalReceiver?.identity == device.identity || sameBrowser)
        if !keep { endCastSession() }
        airPlay.disconnect()
        nativeReceiverSelected = false
        playBridgeOutputSelected = false
        externalReceiver = device
        if let nextReceiverId { selectedBrowserReceiverId = nextReceiverId }
        connectingDevice = nil
        googleCast.disconnect()
        ws.disconnect()
        if !keep {
            coordinator.clear()
            coordinator.activeContext = "idle"
        }
        operationError = nil
        state = .connected(serverName: device.name.isEmpty ? "Browser" : device.name, secure: true)
        UserDefaults.standard.set("browser", forKey: "last_receiver_protocol")
    }

    @MainActor
    private func syncBrowserConnection() {
        guard externalReceiver?.protocolID == "browser" else { return }
        let ready = browserReceiver.state.ready
        let running = browserReceiver.state.running
        let followed: BrowserOutputFollow
        if let receiverId = selectedBrowserReceiverId, !receiverId.isEmpty {
            followed = BrowserReceiverState.follow(receiverId: receiverId, ready: ready, hostRunning: running)
        } else if !running {
            followed = .stopped
        } else if let id = externalReceiver?.id, let match = ready.last(where: { $0.sessionId == id }) {
            followed = .connected(match)
        } else {
            followed = .connecting
        }
        switch followed {
        case .connected(let session):
            let device = browserReceiver.receiver(for: session, lanHost: LocalFileServer.lanIPAddress())
            let changed = externalReceiver?.id != device.id || externalReceiver?.name != device.name
            if changed { externalReceiver = device }
            if !session.receiverId.isEmpty { selectedBrowserReceiverId = session.receiverId }
            if changed || !isConnected {
                state = .connected(serverName: device.name.isEmpty ? "Browser" : device.name, secure: true)
            }
        case .connecting:
            if isConnected { state = .connecting }
        case .stopped:
            clearBrowserOutput()
        }
    }

    /// Session id to send with browser_load and browser_control. A reloaded page
    /// has a new session id and the same receiver id.
    @MainActor
    private func alignedBrowserSessionID() -> String? {
        guard externalReceiver?.protocolID == "browser" else { return nil }
        if let receiverId = selectedBrowserReceiverId, !receiverId.isEmpty,
           let match = browserReceiver.state.ready.last(where: { $0.receiverId == receiverId }) {
            if externalReceiver?.id != match.sessionId || externalReceiver?.name != match.name {
                externalReceiver = browserReceiver.receiver(for: match, lanHost: LocalFileServer.lanIPAddress())
            }
            return match.sessionId
        }
        return externalReceiver?.id
    }

    private func clearBrowserOutput() {
        guard externalReceiver?.protocolID == "browser" else { return }
        selectedBrowserReceiverId = nil
        externalReceiver = nil
        state = .disconnected
        castPlaybackSession.stopLocally()
        releaseCastResources()
        coordinator.clear()
        coordinator.activeContext = "idle"
        if UserDefaults.standard.string(forKey: "last_receiver_protocol") == "browser" {
            UserDefaults.standard.set("this_phone", forKey: "last_receiver_protocol")
        }
    }

    @MainActor
    private func applyBrowserPlayback(_ sessionId: String, _ playback: BrowserPlaybackSnapshot) {
        guard externalReceiver?.protocolID == "browser" else { return }
        let readyMatch = selectedBrowserReceiverId.flatMap { id in
            id.isEmpty ? nil : browserReceiver.state.ready.last { $0.receiverId == id }
        }
        if let readyMatch {
            guard sessionId == readyMatch.sessionId else { return }
            if externalReceiver?.id != readyMatch.sessionId || externalReceiver?.name != readyMatch.name {
                externalReceiver = browserReceiver.receiver(for: readyMatch, lanHost: LocalFileServer.lanIPAddress())
            }
        } else if browserReceiver.state.running {
            // The old session ended while the host is still up. Keep the last
            // playback snapshot until this same browser connects again.
            return
        } else if sessionId != externalReceiver?.id {
            return
        }
        let status = TvPlaybackStatus(state: playback.state, positionMs: playback.positionMs, durationMs: playback.durationMs, title: playback.title)
        coordinator.playback = status
        coordinator.activeContext = playback.state == "stopped" ? "idle" : "player"
        coordinator.playerIsSeekable = playback.durationMs > 0
        coordinator.playerIsLive = false
        refreshCastPlayback(status)
    }

    /// Browser casts keep header-bound streams on the phone proxy. A Via proxy
    /// failure uses Via phone so the TV page never receives the raw credentials.
    @MainActor
    private func prepareExternal(url: String, headers: [String: String], contentType: String?) async throws -> RoutedStream {
        let route = StreamRoute(rawValue: UserDefaults.standard.string(forKey: "stream_route_default") ?? "direct") ?? .direct
        let configuration = StreamProxySettingsStore.load()
        let service = StreamRouteService()
        if externalReceiver?.protocolID != "browser" {
            return try await service.prepare(url: url, headers: headers, contentType: contentType, route: route, configuration: configuration)
        }
        do {
            return try await service.prepare(url: url, headers: headers, contentType: contentType, route: route, configuration: configuration)
        } catch {
            guard route == .proxy else { throw error }
            return try await service.prepare(url: url, headers: headers, contentType: contentType, route: .phone, configuration: configuration)
        }
    }

    /// Loads the URL on the selected external receiver. Header-bound browser
    /// streams are registered Via phone first. The returned registration is an
    /// extra phone route the caller must retain.
    @MainActor
    private func externalLoad(url: URL, title: String?, contentType: String?, headers: [String: String] = [:], startPositionMs: Int? = nil) async throws -> PhoneProxyRegistration? {
        if externalReceiver?.protocolID != "browser" {
            try await googleCast.load(url: url, title: title, contentType: contentType)
            if let startPositionMs, startPositionMs > 0 {
                try await googleCast.control("seek_to:\(startPositionMs)")
            }
            return nil
        }
        var playURL = url
        var extra: PhoneProxyRegistration?
        if !headers.isEmpty {
            let packaged = try await StreamRouteService().prepare(url: url.absoluteString, headers: headers,
                contentType: contentType, route: .phone, configuration: StreamProxySettingsStore.load())
            playURL = packaged.url
            extra = packaged.registration
        }
        guard let sessionId = alignedBrowserSessionID() else {
            throw StreamRoutingError.message("Browser receiver is not selected.")
        }
        try await browserReceiver.load(sessionId: sessionId, url: playURL, title: title, contentType: contentType, startPositionMs: startPositionMs)
        coordinator.playback = TvPlaybackStatus(state: "playing", positionMs: Int64(startPositionMs ?? 0), durationMs: 0, title: title)
        coordinator.activeContext = "player"
        coordinator.playerIsSeekable = true
        coordinator.playerIsLive = false
        return extra
    }

    @MainActor
    private func controlBrowser(_ command: String) async throws {
        guard let sessionId = alignedBrowserSessionID() else { return }
        switch command {
        case "play", "pause", "stop":
            try await browserReceiver.control(sessionId: sessionId, action: command, value: nil)
            let stateName = command == "play" ? "playing" : command == "pause" ? "paused" : "stopped"
            if var playback = coordinator.playback {
                playback.state = stateName
                coordinator.playback = playback
            }
            coordinator.activeContext = command == "stop" ? "idle" : "player"
        case "end_receiver":
            try await browserReceiver.disconnect(sessionId: sessionId)
            clearBrowserOutput()
        case "seek_back", "seek_forward":
            let delta: Int64 = command == "seek_forward" ? 10_000 : -10_000
            let position = max(0, (coordinator.playback?.positionMs ?? 0) + delta)
            try await browserReceiver.control(sessionId: sessionId, action: "seek", value: Double(position))
            if var playback = coordinator.playback {
                playback.positionMs = position
                coordinator.playback = playback
            }
        case let value where value.hasPrefix("seek_to:"):
            guard let milliseconds = Double(value.dropFirst("seek_to:".count)), milliseconds >= 0 else {
                throw StreamRoutingError.message("Invalid seek position.")
            }
            try await browserReceiver.control(sessionId: sessionId, action: "seek", value: milliseconds)
            if var playback = coordinator.playback {
                playback.positionMs = Int64(milliseconds)
                coordinator.playback = playback
            }
        default:
            throw StreamRoutingError.message("This control is unavailable on this receiver.")
        }
    }

    private func sendExternalReceiverURL(_ url: String, title: String?, contentType: String?, headers: [String: String]) {
        let target = destinationID
        Task { @MainActor in
            do {
                let media = try await prepareExternal(url: url, headers: headers, contentType: contentType)
                guard destinationID == target, isExternalReceiver else { return }
                if media.registration != nil && media.url.host == "127.0.0.1" { throw StreamRoutingError.message("Connect to Wi-Fi to send via phone.") }
                noteNewCast(mediaKind: contentType?.hasPrefix("image/") == true ? "image" : contentType?.hasPrefix("audio/") == true ? "audio" : "video", title: title)
                let extra = try await externalLoad(url: media.url, title: title, contentType: contentType, headers: media.headers)
                guard destinationID == target, isExternalReceiver else { return }
                routedStreamRegistrations = [media.registration, extra].compactMap { $0 }
                recordCast(WireProtocol.singleVideoCommand(url: url, title: title, contentType: contentType, headers: headers))
            } catch { if destinationID == target { operationError = error.localizedDescription } }
        }
    }
    func browserControl(_ action: String, onSent: (() -> Void)? = nil) {
        guard isConnected, nativeRemotePolicy.isLegacy ? supportsBrowser : nativeRemotePolicy.allowsBrowser(action) else { return }
        let relative = !nativeRemotePolicy.isLegacy && ["seek_back", "seek_forward"].contains(action)
        let wireAction = relative ? nativeRemotePolicy.browserRelativeSeek(forward: action == "seek_forward") : action
        if let wireAction, ws.send(WireProtocol.browserControlCommand(wireAction)) { onSent?() }
    }

    @MainActor func remote(_ key: String) { routeRemoteKey(key) }

    @MainActor func receiverRemoteKey(_ key: String, onSent: (() -> Void)? = nil) {
        guard isConnected else { return }
        guard isExternalReceiver else {
            guard nativeRemotePolicy.allowsKey(key) else { return }
            if ws.send(WireProtocol.remoteCommand(key: key)) {
                if nativeRemotePolicy.hasVolume("level_report") {
                    let step = nativeRemotePolicy.volume?.step ?? (nativeRemotePolicy.volume?.scope == "system" ? 1.0 / 16 : 0.05)
                    coordinator.beginVolumeIntent(key: key, step: step)
                }
                onSent?()
            }
            return
        }
        switch key {
        case "volume_up": adjustExternalVolume(up: true, onSent: onSent)
        case "volume_down": adjustExternalVolume(up: false, onSent: onSent)
        default:
            if externalReceiver?.protocolID == "roku" { sendRokuKeypress(key, onSent: onSent) }
        }
    }

    func jump(to item: PlaylistEpisode) {
        if isAirPlay {
            if let itemId = item.itemId, let id = UUID(uuidString: itemId) { airPlay.jump(to: id) }
            return
        }
        let itemJump = supportsQueueV1 && (nativeRemotePolicy.isLegacy || item.itemId != nil && nativeRemotePolicy.allowsQueue("jump_item"))
        guard itemJump || nativeRemotePolicy.allowsQueue("jump_index") else { return }
        ws.send(WireProtocol.playlistJumpCommand(
            index: item.index,
            itemId: itemJump ? item.itemId : nil,
            playbackId: itemJump ? coordinator.playlist?.playbackId : nil,
            useQueueV1: itemJump
        ))
    }
    func queryQueue() {
        guard nativeRemotePolicy.isLegacy || isConnected && nativeRemotePolicy.reporting.contains("playlist_status") else { return }
        guard supportsQueueV1 else { queryContext(); return }
        ws.send(WireProtocol.queueQuery())
    }
    func removeFromQueue(itemIds: [String]) {
        guard supportsQueueV1, !itemIds.isEmpty else { return }
        guard nativeRemotePolicy.allowsQueue("remove") else { return }
        onUserMediaAction?()
        ws.send(WireProtocol.queueRemove(
            itemIds: itemIds,
            playbackId: coordinator.playlist?.playbackId
        ))
    }
    func moveInQueue(itemId: String, beforeItemId: String?) {
        guard supportsQueueV1 else { return }
        guard nativeRemotePolicy.allowsQueue("move") else { return }
        onUserMediaAction?()
        ws.send(WireProtocol.queueMove(
            itemId: itemId,
            beforeItemId: beforeItemId,
            playbackId: coordinator.playlist?.playbackId
        ))
    }
    func clearQueue() {
        guard supportsQueueV1 else { return }
        guard nativeRemotePolicy.allowsQueue("clear") else { return }
        onUserMediaAction?()
        ws.send(WireProtocol.queueClear(playbackId: coordinator.playlist?.playbackId))
    }
    func mouse(event: String, dx: Float = 0, dy: Float = 0) {
        let finishing = event == "up" && pointerButtonHeld
        guard finishing || nativeRemotePolicy.allowsMouse(event) else { return }
        if event == "transform_anchor" { pointerAnchorHeld = true }
        if event == "down" { pointerButtonHeld = true }
        if event == "up" { pointerButtonHeld = false }
        ws.sendMouse(event: event, dx: dx, dy: dy, state: nativeRemotePolicy.state)
    }
    func endPointerGesture() {
        if nativeRemotePolicy.isLegacy { ws.endPointerGesture(); return }
        if pointerButtonHeld { ws.sendMouse(event: "up", state: nativeRemotePolicy.state); pointerButtonHeld = false }
        if pointerAnchorHeld { ws.endPointerGesture(); pointerAnchorHeld = false }
    }
    @MainActor func setReceiverVolume(_ level: Double) {
        guard !combinedRemote.fullControlReady else { return }
        let policy = nativeRemotePolicy
        guard let scope = policy.volume?.scope, policy.allowsAbsoluteVolume(scope: scope, level: level) else { return }
        ws.send(WireProtocol.volumeCommand(scope: scope, level: level))
    }
    func queryContext() {
        if isAirPlay { airPlay.refreshRoute() }
        else if !isExternalReceiver { ws.send(WireProtocol.contextQuery()) }
    }
    func queryUserScripts() { guard canManageBrowser("manage_user_scripts") else { return }; ws.send(WireProtocol.userScriptQuery()) }
    func installUserScript(name: String, content: String) { guard canManageBrowser("manage_user_scripts") else { return }; ws.send(WireProtocol.userScript(name: name, content: content)) }
    func queryUserAgents() { guard canManageBrowser("manage_user_agent") else { return }; ws.send(WireProtocol.userAgentQuery()) }
    func setUserAgent(name: String, value: String, save: Bool) {
        guard canManageBrowser("manage_user_agent") else { return }
        ws.send(WireProtocol.userAgent(name: name, value: value, save: save))
    }
    private func canManageBrowser(_ operation: String) -> Bool {
        isConnected && (nativeRemotePolicy.isLegacy ? supportsBrowser : nativeRemotePolicy.allowsManager(operation))
    }

    private func adjustExternalVolume(up: Bool, onSent: (() -> Void)? = nil) {
        if externalReceiver?.protocolID == "roku" {
            sendRokuKeypress(up ? "volume_up" : "volume_down", onSent: onSent)
            return
        }
        guard externalReceiver?.protocolID == "google_cast" else { return }
        let target = destinationID
        Task { @MainActor in
            do {
                try await googleCast.adjustVolume(up: up)
                if destinationID == target { onSent?() }
            }
            catch { operationError = error.localizedDescription }
        }
    }

    private func rokuKeypressRequest(_ key: String) -> URLRequest? {
        let rokuKey: String
        switch key {
        case "dpad_up": rokuKey = "Up"
        case "dpad_down": rokuKey = "Down"
        case "dpad_left": rokuKey = "Left"
        case "dpad_right": rokuKey = "Right"
        case "dpad_center", "key_enter": rokuKey = "Select"
        case "back": rokuKey = "Back"
        case "home": rokuKey = "Home"
        case "volume_up": rokuKey = "VolumeUp"
        case "volume_down": rokuKey = "VolumeDown"
        default: return nil
        }
        guard rokuKey.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let host = externalReceiver?.addresses.first, !host.isEmpty else { return nil }
        let literal = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(literal):\(externalReceiver?.port ?? 8060)/keypress/\(rokuKey)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        return request
    }
    private func sendRokuKeypress(_ key: String, onSent: (() -> Void)? = nil) {
        guard let request = rokuKeypressRequest(key) else { return }
        let target = destinationID
        URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            guard error == nil, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
            Task { @MainActor in
                if self?.destinationID == target { onSent?() }
            }
        }.resume()
    }

    @MainActor func sendExternalNavigation(_ key: String, authority: () -> Bool) async throws {
        guard authority(), isConnected, externalReceiver?.protocolID == "roku",
              let request = rokuKeypressRequest(key) else { throw AtvClientError.superseded }
        let target = destinationID
        let (_, response) = try await URLSession.shared.data(for: request)
        guard destinationID == target else { throw AtvClientError.superseded }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw AtvClientError.rejected }
    }

    private func sendMediaCommand(_ command: String) {
        // A standing-by receiver stays connected, but new videos stay on this phone.
        guard playBridgeOutputSelected || !playBridgeLinkConnected else { return }
        guard isConnected else { operationError = "Connect a device before casting."; return }
        if ws.send(command) {
            if let json = try? JSONSerialization.jsonObject(with: Data(command.utf8)) as? [String: Any],
               json["action"] as? String == "playlist" {
                let first = (json["payload"] as? [String: Any])?["items"] as? [[String: Any]]
                noteNewCast(mediaKind: first?.first?["mediaKind"] as? String ?? "video", title: first?.first?["title"] as? String)
                routedStreamRegistrations.removeAll()
            }
            recordCast(command)
        } else {
            // It never reached the TV: remembered as failed, so it can be tried again.
            recordCast(command, failure: CastPositionTracker.failNotSent)
        }
    }

    // MARK: - Cast history positions

    private var positionTracker = CastPositionTracker()
    /// The cast playing on a receiver now, for history's "Playing on…" row.
    @Published private(set) var castNowPlaying: NowPlaying?

    private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func saveProgress(_ write: CastPositionTracker.Write?) {
        guard let write else { return }
        let p = write.progress
        PhonePlaybackLog.log("history: save \(write.id.uuidString.prefix(8)) pos=\(p.positionMs) dur=\(p.durationMs) reported=\(p.positionReported) "
            + "finished=\(p.finished) live=\(p.live) failed=\(p.failureReason ?? "no") item=\(p.playlistIndex.map(String.init) ?? "-")")
        castHistory.update(write.id, progress: write.progress)
    }

    private var lastLoggedSample: String?

    private func trackPlayback(_ playback: TvPlaybackStatus?, playlist: PlaylistUiState?, live: Bool) {
        let sample = playback.map {
            PlaybackSample(state: PlaybackSample.state($0.state), positionMs: $0.positionMs, durationMs: $0.durationMs,
                           isLive: live, title: $0.title, playlistIndex: playlist?.currentIndex,
                           playlistCount: playlist.map(\.totalCount))
        }
#if DEBUG
        let summary = sample.map { "\($0.state) pos=\($0.positionMs / 1000)s dur=\($0.durationMs / 1000)s live=\($0.isLive) "
            + "title=\($0.title == nil ? "none" : "set") item=\($0.playlistIndex.map(String.init) ?? "-")" } ?? "cleared"
        let coarse = summary.replacingOccurrences(of: #"pos=\d+s"#, with: "", options: .regularExpression)
        if coarse != lastLoggedSample {
            lastLoggedSample = coarse
            PhonePlaybackLog.log("history: report \(summary) receiver=\(receiverKind) tracking=\(positionTracker.activeID.map { String($0.uuidString.prefix(8)) } ?? "none") "
                + "titleMatches=\(positionTracker.titleMatches(sample?.title).map(String.init) ?? "n/a")")
        }
#endif
        saveProgress(positionTracker.onSample(sample, at: Self.nowMs))
        let now = positionTracker.nowPlaying
        if castNowPlaying != now { castNowPlaying = now }
    }

    /// Saves where the tracked cast got to, before the app is suspended.
    func flushCastProgress() { saveProgress(positionTracker.flush()) }

    /// The saved progress a replay resumes from, for the cast of that same message only.
    private var pendingResume: (command: String, progress: CastProgress)?

    private func beginTracking(_ id: UUID, command: String) {
        let resumed = pendingResume.flatMap { $0.command == command ? $0.progress : nil }
        pendingResume = nil
        guard castHistory.settings.rememberPosition, let items = CastHistoryStore.items(in: command) else {
            saveProgress(positionTracker.detach())
            return
        }
        let start = CastHistoryStore.startItem(in: command, items: items)
        let index = items.count > 1 ? items.firstIndex { ($0["url"] as? String) == (start["url"] as? String) } : nil
        PhonePlaybackLog.log("history: track \(id.uuidString.prefix(8)) receiver=\(receiverKind) items=\(items.count) title=\(start["title"] == nil ? "none" : "set")")
        saveProgress(positionTracker.begin(id, at: Self.nowMs, title: start["title"] as? String,
                                           playlistIndex: resumed?.playlistIndex ?? index,
                                           playlistCount: items.count > 1 ? items.count : nil, resumeFrom: resumed))
    }

    /// Where the next cast comes from: set by the cast sheet or a website just before it casts,
    /// used by the cast it starts within a few seconds, then forgotten.
    private var pendingCastOrigin: (origin: CastOrigin, at: Date)?

    func noteCastOrigin(_ origin: CastOrigin) { pendingCastOrigin = (origin, Date()) }

    /// The kind of device a cast goes to, for its history row.
    var receiverKind: String {
        if isAirPlay { return "airplay" }
        if let id = externalReceiver?.protocolID { return id }
        return "playbridge"
    }

    private func recordCast(_ command: String, origin explicit: CastOrigin? = nil, failure: String? = nil) {
        let pending = pendingCastOrigin.flatMap { Date().timeIntervalSince($0.at) < 15 ? $0.origin : nil }
        pendingCastOrigin = nil
        // Settings, bridged apps and private payloads are checked by the store, which saves
        // nothing for a skipped cast. The receiver preference is applied separately at transport
        // time and does not disable sender-side tracking.
        let id = castHistory.record(command, receiver: receiverName, receiverKind: receiverKind,
                                    origin: explicit ?? pending ?? CastOrigin(), failure: failure)
        // Queued items aren't what's playing; a skipped or failed cast has nothing to follow.
        if failure == nil, let id, Self.isPlaylistCommand(command) { beginTracking(id, command: command) }
    }

    private static func isPlaylistCommand(_ command: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(command.utf8)) as? [String: Any])?["action"] as? String == "playlist"
    }

    /// Whether the selected target can start a resumed cast part-way. The watch party and Roku
    /// play it from the start.
    @MainActor var resumeStartsPartWay: Bool { !partyTargetActive && receiverKind != "roku" }

    /// Casts a history entry again; `resume` starts at its saved item and position.
    @MainActor
    func replayCast(_ entry: CastHistoryStore.Entry, resume: Bool = false) async {
        let resumeIndex = resume ? entry.progress?.playlistIndex : nil
        let partWay = resumeStartsPartWay
        let resumeMs = resume && partWay ? max(0, entry.progress?.positionMs ?? 0) : 0
        pendingResume = resumeMs > 0 ? entry.progress.map { (entry.command, $0) } : nil
        PhonePlaybackLog.log("history: replay \(entry.id.uuidString.prefix(8)) resume=\(resume) at=\(resumeMs) item=\(resumeIndex.map(String.init) ?? "-") "
            + "receiver=\(receiverKind) party=\(partyTargetActive) airplay=\(isAirPlay) external=\(isExternalReceiver) saved=\(entry.progress?.positionMs ?? -1)")
        if partyTargetActive, let items = CastHistoryStore.items(in: entry.command) {
            onUserMediaAction?()
            let partyItems = items.compactMap { item -> PartyQueueItem? in
                guard let url = item["url"] as? String else { return nil }
                return PartyQueueItem.of(url: url, title: item["title"] as? String ?? entry.title,
                                         headers: item["headers"] as? [String: String] ?? [:],
                                         subtitles: item["subtitles"] as? [String] ?? [])
            }
            _ = sendToParty(partyItems, false)
            return
        }
        guard isConnected, let items = CastHistoryStore.items(in: entry.command) else {
            operationError = "Connect a device before replaying this cast."
            return
        }
        onUserMediaAction?()
        let target = destinationID
        let route = StreamRoute(rawValue: UserDefaults.standard.string(forKey: "stream_route_default") ?? "direct") ?? .direct
        let configuration = StreamProxySettingsStore.load()
        do {
            if isAirPlay {
                let request = airPlay.beginRequest(queue: false)
                let first = min(resumeIndex ?? 0, items.count - 1)
                for (index, item) in items.enumerated() where index >= first {
                    let media = try await StreamRouteService().prepare(url: item["url"] as! String,
                        headers: item["headers"] as? [String: String] ?? [:], contentType: item["contentType"] as? String,
                        route: route, configuration: configuration)
                    let routed = try await prepareAirPlayMedia(media, contentType: item["contentType"] as? String)
                    let resources = item["subtitleResources"] as? [[String: Any]] ?? []
                    let sources = (item["subtitles"] as? [String] ?? []).enumerated().compactMap { offset, raw -> AirPlaySubtitleSource? in
                        guard let url = URL(string: raw) else { return nil }
                        let headers = resources.first { $0["url"] as? String == raw }?["headers"] as? [String: String] ?? [:]
                        return .init(url: url, headers: headers, title: "Subtitle \(offset + 1)")
                    }
                    guard isAirPlay, destinationID == target else { throw CancellationError() }
                    try await airPlay.send(media: routed, title: item["title"] as? String ?? "AirPlay media",
                        kind: item["mediaKind"] as? String ?? "video", subtitles: sources, queue: index > first, request: request,
                        resumeAt: index == first ? Double(resumeMs) / 1000 : 0)
                }
                recordCast(entry.command, origin: CastOrigin(pageURL: entry.pageURL))
                return
            }
            if isExternalReceiver && (items.count != 1 || !(items[0]["subtitles"] as? [String] ?? []).isEmpty) {
                throw StreamRoutingError.message("This receiver does not support replaying playlists or external subtitles.")
            }
            var prepared: [[String: Any]] = []
            var registrations: [PhoneProxyRegistration] = []
            for original in items {
                var item = original
                let sourceHeaders = original["headers"] as? [String: String] ?? [:]
                let media = try await externalReceiver?.protocolID == "browser"
                    ? prepareExternal(url: original["url"] as! String, headers: sourceHeaders, contentType: original["contentType"] as? String)
                    : StreamRouteService().prepare(url: original["url"] as! String, headers: sourceHeaders,
                        contentType: original["contentType"] as? String, route: route, configuration: configuration)
                item["url"] = media.url.absoluteString
                item["headers"] = media.headers
                if let registration = media.registration { registrations.append(registration) }
                var subtitles: [String] = []
                for subtitle in original["subtitles"] as? [String] ?? [] {
                    let routed = try await StreamRouteService().prepare(url: subtitle,
                        headers: original["headers"] as? [String: String] ?? [:],
                        contentType: nil, route: route, configuration: configuration)
                    subtitles.append(routed.url.absoluteString)
                    if let registration = routed.registration { registrations.append(registration) }
                }
                item["subtitles"] = subtitles
                prepared.append(item)
            }
            guard destinationID == target, isConnected else { throw CancellationError() }
            noteNewCast(mediaKind: prepared.first?["mediaKind"] as? String ?? "video", title: prepared.first?["title"] as? String)
            if isExternalReceiver {
                let item = prepared[0]
                let extra = try await externalLoad(url: URL(string: item["url"] as! String)!,
                    title: item["title"] as? String, contentType: item["contentType"] as? String,
                    headers: item["headers"] as? [String: String] ?? [:], startPositionMs: resumeMs > 0 ? Int(resumeMs) : nil)
                if let extra { registrations.append(extra) }
            } else {
                guard playBridgeOutputSelected else { throw StreamRoutingError.message("This phone is the selected output.") }
                let saved = try JSONSerialization.jsonObject(with: Data(entry.command.utf8)) as? [String: Any]
                var payload = saved?["action"] as? String == "playlist"
                    ? saved?["payload"] as? [String: Any] ?? [:] : [:]
                if payload["startIndex"] == nil { payload["startIndex"] = 0 }
                if let resumeIndex, prepared.indices.contains(resumeIndex) { payload["startIndex"] = resumeIndex }
                if resumeMs > 0, let start = payload["startIndex"] as? Int, prepared.indices.contains(start) {
                    prepared[start]["startPositionMs"] = resumeMs
                }
                PhonePlaybackLog.log("history: replay playlist startIndex=\(payload["startIndex"] as? Int ?? -1) startPositionMs=\(prepared.compactMap { $0["startPositionMs"] as? Int64 })")
                payload["items"] = prepared
                let data = try JSONSerialization.data(withJSONObject: [
                    "type": "command", "action": "playlist", "payload": payload, "requestId": UUID().uuidString
                ] as [String: Any])
                guard ws.send(String(decoding: data, as: UTF8.self)) else { throw CancellationError() }
            }
            guard destinationID == target, isConnected else { throw CancellationError() }
            routedStreamRegistrations = registrations
            recordCast(entry.command, origin: CastOrigin(pageURL: entry.pageURL))
        } catch is CancellationError {
            operationError = "The receiver connection changed. Try replaying again."
        } catch { operationError = error.localizedDescription }
    }

    // MARK: - System playback and background casting

    private func adoptAirPlayDestination() {
        destinationSelectionRevision &+= 1
        let keepLink = playBridgeLinkConnected
        playBridgeOutputSelected = false
        if !keepLink {
            nativeReceiverSelected = false
            endCastSession()
        }
        endSavedReconnectDiscovery()
        externalReceiver = nil
        googleCast.disconnect()
        if !keepLink {
            ws.disconnect()
            connectingDevice = nil
        }
        operationError = nil
        UserDefaults.standard.set("airplay", forKey: "last_receiver_protocol")
        updateAirPlayState()
    }

    private func updateAirPlayState() {
        guard isAirPlay else { return }
        let nextState: ConnectionState = airPlay.routeAvailable ? .connected(serverName: airPlay.routeName, secure: false) : .disconnected
        if state != nextState { state = nextState }
        coordinator.activeContext = airPlay.current == nil ? "idle" : "player"
        coordinator.mediaKind = airPlay.current?.kind ?? "video"
        coordinator.playerIsLive = airPlay.current != nil && airPlay.duration == 0
        coordinator.playerIsSeekable = airPlay.duration > 0 && airPlay.routeAvailable
        coordinator.subtitleTracks = airPlay.tracks.map {
            MediaTrack(id: String($0.id), name: $0.title, selected: airPlay.selectedTrack == $0.id)
        }
        coordinator.audioTracks = airPlay.audioTracks.map {
            MediaTrack(id: String($0.id), name: $0.title, selected: airPlay.selectedAudioTrack == $0.id)
        }
        let entries = airPlay.current.map { [$0] + airPlay.upcoming } ?? []
        coordinator.playlist = entries.isEmpty ? nil : PlaylistUiState(currentIndex: 0, totalCount: entries.count,
            items: entries.enumerated().map { PlaylistEpisode(index: $0.offset, title: $0.element.title, itemId: $0.element.id.uuidString) })
        coordinator.playback = airPlay.current.map {
            TvPlaybackStatus(state: airPlay.buffering ? "buffering" : airPlay.playing ? "playing" : "paused",
                positionMs: Int64(airPlay.position * 1000), durationMs: Int64(airPlay.duration * 1000),
                title: $0.title, playbackId: $0.id.uuidString)
        }
    }

    @MainActor
    private func prepareAirPlayMedia(_ media: RoutedStream, contentType: String?) async throws -> RoutedStream {
        // A receiver cannot rely on AVURLAsset's private header options. Keep
        // protected upstream requests on the phone and expose an ordinary LAN URL.
        guard !media.headers.isEmpty else { return media }
        return try await StreamRouteService().prepare(url: media.url.absoluteString, headers: media.headers,
            contentType: contentType, route: .phone, configuration: .init())
    }

    private func sendAirPlayURL(_ url: String, title: String?, headers: [String: String], contentType: String?,
                               local: Bool = false, queue: Bool = false, subtitles: [AirPlaySubtitleSource] = []) {
        let destination = destinationID
        let attempt = airPlay.beginRequest(queue: queue)
        let route = local ? StreamRoute.direct : StreamRoute(rawValue: UserDefaults.standard.string(forKey: "stream_route_default") ?? "direct") ?? .direct
        Task { @MainActor in
            do {
                let media = try await StreamRouteService().prepare(url: url, headers: headers, contentType: contentType,
                    route: route, configuration: StreamProxySettingsStore.load())
                let routed = try await prepareAirPlayMedia(media, contentType: contentType)
                guard isAirPlay, destinationID == destination, airPlay.generation == attempt else { return }
                let kind = contentType?.hasPrefix("image/") == true ? "image" : contentType?.hasPrefix("audio/") == true ? "audio" : "video"
                try await airPlay.send(media: routed, title: title ?? "AirPlay media", kind: kind, subtitles: subtitles, queue: queue, request: attempt)
                if !queue { recordCast(WireProtocol.singleVideoCommand(url: url, title: title, contentType: contentType, headers: headers)) }
            } catch is CancellationError {} catch {
                if isAirPlay, airPlay.generation == attempt {
                    operationError = (error as? AirPlaySubtitleError)?.localizedDescription ?? (error as? StreamRoutingError)?.localizedDescription ?? "Couldn’t prepare this item for AirPlay."
                }
            }
        }
    }

#if DEBUG
    var castPlaybackDiagnostics: String {
        "PlayBridge background casting\nConnected: \(isConnected)\nPlayback: \(coordinator.playback?.state ?? "none")\nPhone routes retained: \(routedStreamRegistrations.count)\n\(CastSystemPlayback.shared.diagnostics)"
    }
#endif

    func applicationBecameActive() {
        receiverNetworkChanged()
        castPlaybackSession.tick()
        Task { @MainActor in self.browserReceiver.resumeIfNeeded() }
        reconnectLastReceiverIfNeeded()
    }

    private func noteNewCast(mediaKind: String, title: String? = nil) {
        coordinator.beginNativePlayback()
        externalMediaKind = mediaKind
        castPlaybackSession.beginPlayback(title: title, receiverName: receiverName ?? "TV", mediaKind: mediaKind)
        CastSystemPlayback.shared.userRequestedPlayback()
    }

    private func handleCastConnectionState(_ value: ConnectionState) {
        castPlaybackSession.connectionChanged(connected: value.isConnected)
        switch value {
        case .authFailed, .pinMismatch, .pairingDenied, .waitingForApproval, .waitingForCodeInput, .verifyingCode:
            // Background reconnect must never bypass pairing or certificate checks.
            endCastSession()
        default: break
        }
    }

    private func refreshCastPlayback(_ playback: TvPlaybackStatus?) {
        guard !isAirPlay else { return }
        castPlaybackSession.receive(playback,
            receiverName: receiverName ?? "TV",
            mediaKind: isExternalReceiver ? externalMediaKind : coordinator.mediaKind,
            speed: Double(coordinator.playerSpeed),
            isLive: coordinator.playerIsLive,
            canSeek: coordinator.playerIsSeekable)
    }

    private func reconnectActiveCast() {
        guard castPlaybackSession.isActive else { return }
        switch state {
        case .disconnected, .error:
            if let device = externalReceiver { connectExternalReceiver(device, preservingPlayback: true) }
            else { reconnectSaved() }
        default: break // Connecting/retrying and security states own their lifecycle.
        }
    }

    private func releaseCastResources() {
        routedStreamRegistrations.removeAll()
        subtitleFileServers.forEach { $0.stop() }
        subtitleFileServers.removeAll()
        LocalFileServer.shared.stop()
    }

    /// End the cast session when playback moves to another device or this phone, but keep
    /// serving what the previous device plays (file server, relays). The next cast replaces it.
    private func endCastSessionKeepingServedMedia() {
        castPlaybackSession.end(releaseResources: false)
        castPlaybackSession.allowNewPlayback()
        coordinator.clear()
        coordinator.activeContext = "idle"
    }

    private func endCastSession() {
        castPlaybackSession.end()
        castPlaybackSession.allowNewPlayback()
        releaseCastResources()
        coordinator.clear()
        coordinator.activeContext = "idle"
    }

    // MARK: - Persistence

    /// Find a previously-paired record for `device` so we can reuse its token + SPKI pin.
    /// Returns nil when there's no match — never falls back to the active device, or we'd
    /// try to validate a new TV against another TV's pin ("fingerprint changed").
    private func matchingSaved(for device: DiscoveredDevice) -> PairedDevice? {
        savedDevices.first { SavedReceiverEndpoint.sameIdentity($0, device) }
    }

    private func persistCredentials(_ creds: WebSocketClient.IssuedCredentials) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.ws.capabilitySessionID == creds.sessionID else { return }
            guard !isExternalReceiver else { return }
            guard let d = connectingDevice else { return }
            var device = PairedDevice(
                ip: d.ip, port: d.port, name: d.name, uuid: d.uuid,
                wssPort: d.wssPort, certFingerprint: creds.certFingerprint
            )
            device.players = pairedDevice?.players ?? []
            device.browsers = pairedDevice?.browsers ?? []
            device.mediaKinds = pairedDevice?.mediaKinds ?? []
            device.features = pairedDevice?.features
            // Store token alongside the rest of the record (the whole struct lives in the Keychain).
            var stored = device
            stored.setToken(creds.token)
            store.savePairedDevice(stored)
            upsertSaved(stored)
            self.pairedDevice = stored
        }
    }

    private func persistCapabilities(_ caps: WebSocketClient.TvCapabilities) {
        DispatchQueue.main.async {
            guard !self.isExternalReceiver, !self.isAirPlay, self.ws.capabilitySessionID == caps.sessionID else { return }
            if self.pointerAnchorHeld || self.pointerButtonHeld { self.endPointerGesture() }
            self.receiverCapabilities = caps.receiverCapabilities
            guard var device = self.pairedDevice ?? self.store.loadPairedDevice() else { return }
            if caps.hasLegacyAdvertisement {
                device.players = caps.players
                device.browsers = caps.browsers
                device.mediaKinds = caps.mediaKinds
                device.features = caps.features
            }
            device.receiverCapabilitiesData = caps.receiverCapabilities.storage
            self.store.savePairedDevice(device)
            self.upsertSaved(device)
            self.pairedDevice = device
        }
    }
}

extension ConnectionViewModel: PageCastTransport {
    /// Internal route identity. Session checks compare this; do not send it to a website.
    var playbackDestination: [String: Any] {
        // Sites see the party as their destination while it's selected, as on Android.
        if let room = selectedPartyRoomId() {
            return ["id": "watch_party:\(room)", "name": "Watch party", "kind": "external", "connected": true]
        }
        let local = UserDefaults.standard.string(forKey: "last_receiver_protocol") == "this_phone" || (destinationID == nil)
        if local { return ["id": "this-device", "name": "This device", "kind": "local", "connected": true] }
        return ["id": destinationID ?? "unavailable", "name": receiverName ?? "TV",
                "kind": isAirPlay || isExternalReceiver ? "external" : "native", "connected": isConnected]
    }

    @MainActor func startWebsiteExternalPlayback(_ request: PageCastRequest) async throws {
        guard isConnected, isAirPlay || isExternalReceiver, request.items.count == 1 else { throw PageCastError(code: "unsupported_target") }
        let target = destinationID
        let item = request.items[0]
        let resources = item["subtitleResources"] as? [[String: Any]] ?? []
        var urls = item["subtitles"] as? [String] ?? []
        for resource in resources { if let url = resource["url"] as? String, !urls.contains(url) { urls.append(url) } }
        // Only AirPlay can show website subtitles. Elsewhere the video plays without them, as on Android.
        if !isAirPlay { urls = [] }
        // The device fetches the website's media from this phone's checked proxy, never directly (#480).
        let origins = WebsitePhonePlayback.allowedPrivateOrigins(item)
        let routed = try await StreamRouteService.website(allowedPrivateOrigins: origins, local: false)
            .prepareWebsite(url: item["url"] as! String, headers: item["headers"] as? [String: String] ?? [:],
                            contentType: item["contentType"] as? String)
        // AirPlay subtitles are downloaded by this phone, so they use loopback registrations.
        var subtitleRoutes: [String: RoutedStream] = [:]
        for raw in urls {
            let resource = resources.first { $0["url"] as? String == raw }
            subtitleRoutes[raw] = try await StreamRouteService.website(allowedPrivateOrigins: origins, local: true)
                .prepareWebsite(url: raw, headers: resource?["headers"] as? [String: String] ?? [:], contentType: nil)
        }
        try Task.checkCancellation()
        guard target == destinationID, isConnected else { throw PageCastError(code: "receiver_changed") }
        let resume = item["start_position_ms"] as? Int ?? 0
        var browserRegistration: PhoneProxyRegistration?
        if isAirPlay {
            let attempt = airPlay.beginRequest(queue: false)
            let subtitles = urls.enumerated().map { offset, raw -> AirPlaySubtitleSource in
                let resource = resources.first { $0["url"] as? String == raw }
                return .init(url: subtitleRoutes[raw]!.url, headers: [:],
                    title: resource?["label"] as? String ?? resource?["language"] as? String ?? "Subtitle \(offset + 1)")
            }
            try await airPlay.send(media: routed, title: item["title"] as? String ?? "Video",
                kind: item["mediaKind"] as? String ?? "video", subtitles: subtitles, queue: false, request: attempt,
                resumeAt: Double(resume) / 1000)
        } else {
            browserRegistration = try await externalLoad(url: routed.url, title: item["title"] as? String,
                contentType: item["contentType"] as? String, headers: routed.headers, startPositionMs: resume)
            noteNewCast(mediaKind: item["mediaKind"] as? String ?? "video", title: item["title"] as? String)
            if externalReceiver?.protocolID != "browser" { coordinator.playback = googleCast.playback }
        }
        try Task.checkCancellation()
        guard target == destinationID, isConnected else { throw PageCastError(code: "receiver_changed") }
        routedStreamRegistrations = ([routed.registration, browserRegistration] + subtitleRoutes.values.map(\.registration)).compactMap { $0 }
        recordCast(request.playlistCommand(allowedPrivateOrigins: []))
    }
    @MainActor var websiteLocalState: [String: Any]? { websitePhonePlayback?.snapshot() }
    @MainActor func selectWebsiteLocalDestination() { disconnect() }
    @MainActor func startWebsiteLocalPlayback(_ request: PageCastRequest, event: @escaping (String, [String: Any]) -> Void) async throws {
        guard playbackDestination["id"] as? String == "this-device" else { throw PageCastError(code: "receiver_changed") }
        let playback = try await WebsitePhonePlayback.start(request, event: event)
        try Task.checkCancellation()
        guard playbackDestination["id"] as? String == "this-device" else { playback.session.close(); throw PageCastError(code: "receiver_changed") }
        preparedWebsitePlayback?.session.close()
        preparedWebsitePlayback = playback
    }
    @MainActor func commitWebsiteLocalPlayback() {
        guard let playback = preparedWebsitePlayback else { return }
        preparedWebsitePlayback = nil
        websitePhonePlayback?.session.close()
        websitePhonePlayback = playback
        var presentation = PlayerItem(session: playback.session)
#if DEBUG
        presentation.report = { [weak session = playback.session] in
            session?.diagnosticsReport() ?? "PlayBridge native playback diagnostics\nSession has closed."
        }
#endif
        websitePlayerItem = presentation
    }
    @MainActor func cancelWebsiteLocalPreparation() {
        preparedWebsitePlayback?.session.close(); preparedWebsitePlayback = nil
    }
    @MainActor func appendWebsiteLocalItems(_ items: [[String: Any]], endOfList: Bool) { websitePhonePlayback?.append(items, endOfList: endOfList) }
    @MainActor func jumpWebsiteLocalItem(_ index: Int) async throws {
        guard let websitePhonePlayback else { throw PageCastError(code: "session_ended") }
        try await websitePhonePlayback.jump(index)
    }
    @MainActor func replaceWebsiteLocalPlayback(_ request: PageCastRequest) async throws {
        guard let websitePhonePlayback else { throw PageCastError(code: "session_ended") }
        try await websitePhonePlayback.replace(request)
    }
    @MainActor func detachWebsiteLocalPlayback() { websitePhonePlayback?.detach() }

    var canReconnectWebsiteReceiver: Bool { !isAirPlay && !isExternalReceiver && pairedDevice != nil }
    var websitePlayback: TvPlaybackStatus? { coordinator.playback }
    var websitePlaylist: PlaylistUiState? { coordinator.playlist }
    var websiteContext: String { coordinator.activeContext }
    func reconnectWebsiteReceiver() { if let pairedDevice { connectSaved(pairedDevice) } }
    func queryWebsiteState() {
        guard isConnected, !isAirPlay, !isExternalReceiver else { return }
        queryContext()
        // Apple TV's context reply doesn't include its playlist. Recover a lost
        // queue broadcast explicitly so linked prefetch can resume after reconnect.
        if supportsQueueV1 && (nativeRemotePolicy.isLegacy || nativeRemotePolicy.reporting.contains("playlist_status")) { ws.send(WireProtocol.queueQuery()) }
    }
    func websiteMatchesReceiver(_ id: String) -> Bool {
        guard !isAirPlay, !isExternalReceiver, let pairedDevice else { return false }
        return deviceKey(pairedDevice) == id || "\(pairedDevice.ip):\(pairedDevice.port)" == id
    }

    func sendWebsiteCommand(action: String, payload: [String: Any]) -> Bool {
        guard playBridgeOutputSelected else { return false }
        if !nativeRemotePolicy.isLegacy {
            let operation = action == "queue_add" ? "append" : action == "playlist_jump" ? "jump_index" : ""
            guard nativeRemotePolicy.allowsQueue(operation) else { return false }
        }
        guard isConnected, !isAirPlay, !isExternalReceiver,
              let data = try? JSONSerialization.data(withJSONObject: ["type": "command", "action": action, "payload": payload]) else { return false }
        return ws.send(String(decoding: data, as: UTF8.self))
    }

    @MainActor
    func sendWebsitePlaylist(_ request: PageCastRequest, allowedPrivateOrigins: Set<String>) async throws {
        try Task.checkCancellation()
        guard isConnected, ws.isConnected else { throw PageCastError(code: "connect_failed") }
        guard playBridgeOutputSelected, !isAirPlay, !isExternalReceiver else { throw PageCastError(code: "unsupported_target") }
        let command = request.playlistCommand(allowedPrivateOrigins: allowedPrivateOrigins)
        guard !command.isEmpty else { throw PageCastError(code: "invalid_request") }
        // Drop the previous queue snapshot before waiting for this playlist's echo.
        coordinator.playlist = nil
        guard ws.send(command) else { throw PageCastError(code: "connect_failed") }
        let item = request.items[request.startIndex]
        noteNewCast(mediaKind: item["mediaKind"] as? String ?? "video", title: item["title"] as? String)
        routedStreamRegistrations.removeAll()
        recordCast(command)
    }

    var connectedPlayBridgeTvName: String? {
        guard playBridgeLinkConnected, !isAirPlay else { return nil }
        return pairedDevice?.name
    }

    var connectedPlayBridgeTvIdentity: WatchTogetherConnectedTv? {
        guard playBridgeLinkConnected, !isAirPlay, let device = pairedDevice else { return nil }
        let endpoint = device.ip.isEmpty ? nil : "\(device.ip):\(device.port)"
        return WatchTogetherConnectedTv(
            name: device.name,
            uuid: device.uuid,
            endpointKey: endpoint
        )
    }

    /// The connected TV keeps a subtitle style this phone can change.
    var tvSupportsSubtitleStyle: Bool {
        guard playBridgeLinkConnected, !isAirPlay, !isExternalReceiver else { return false }
        return pairedDevice?.features?.contains("subtitle_style_v1") == true
    }

    /// The connected TV also accepts custom subtitle fonts.
    var tvSupportsSubtitleFont: Bool {
        tvSupportsSubtitleStyle && pairedDevice?.features?.contains("subtitle_font_v1") == true
    }

    /// The connection the TV's subtitle replies must come on to count.
    var subtitleStyleSession: UUID { ws.capabilitySessionID }

    var tvSupportsWatchTogether: Bool {
        guard playBridgeLinkConnected, !isAirPlay else { return false }
        return pairedDevice?.features?.contains("watch_together_v1") == true
    }

    @MainActor
    func addTvToWatchTogether(invite: String, from: String) async throws -> WatchTogetherTvJoinResult {
        let deviceName = pairedDevice?.name
        guard tvSupportsWatchTogether, !invite.isEmpty else {
            throw WatchTogetherTvJoinError.unavailable(deviceName: deviceName)
        }
        failPendingWatchTogetherJoin(WatchTogetherTvJoinError.replaced)
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pendingWatchTogetherJoin = (id, deviceName, continuation)
                guard ws.send(WireProtocol.watchTogetherJoin(invite: invite, from: from)) else {
                    failPendingWatchTogetherJoin(WatchTogetherTvJoinError.disconnected(deviceName: deviceName), id: id)
                    return
                }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    self?.failPendingWatchTogetherJoin(WatchTogetherTvJoinError.timedOut(deviceName: deviceName), id: id)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.failPendingWatchTogetherJoin(CancellationError(), id: id)
            }
        }
    }

    private func handleWatchTogetherJoined(_ json: [String: Any]) {
        guard let pending = pendingWatchTogetherJoin else { return }
        pendingWatchTogetherJoin = nil
        if (json["ok"] as? Bool) == true,
           let member = json["member"] as? String, !member.isEmpty,
           let boxKey = json["box_pk"] as? String, !boxKey.isEmpty,
           let signKey = json["sign_pk"] as? String, !signKey.isEmpty {
            pending.continuation.resume(returning: WatchTogetherTvJoinResult(
                member: member, boxKey: boxKey, signKey: signKey
            ))
        } else {
            let reason = (json["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "unavailable"
            pending.continuation.resume(throwing: WatchTogetherTvJoinError.rejected(reason, deviceName: pending.deviceName))
        }
    }

    private func failPendingWatchTogetherJoin(_ error: Error, id: UUID? = nil) {
        guard let pending = pendingWatchTogetherJoin else { return }
        if let id, pending.id != id { return }
        pendingWatchTogetherJoin = nil
        if let joinError = error as? WatchTogetherTvJoinError {
            pending.continuation.resume(throwing: joinError.withDeviceNameIfMissing(pending.deviceName))
        } else {
            pending.continuation.resume(throwing: error)
        }
    }
}

extension ConnectionViewModel: WatchTogetherTvBridge {}

enum WatchTogetherTvJoinError: LocalizedError, Equatable {
    case unavailable(deviceName: String? = nil)
    case disconnected(deviceName: String? = nil)
    case timedOut(deviceName: String? = nil)
    case replaced
    case rejected(String, deviceName: String? = nil)

    func withDeviceNameIfMissing(_ name: String?) -> WatchTogetherTvJoinError {
        switch self {
        case .unavailable(nil): return .unavailable(deviceName: name)
        case .disconnected(nil): return .disconnected(deviceName: name)
        case .timedOut(nil): return .timedOut(deviceName: name)
        case .rejected(let code, nil): return .rejected(code, deviceName: name)
        default: return self
        }
    }

    private static func label(for deviceName: String?) -> String {
        let trimmed = deviceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "That device" : trimmed
    }

    var errorDescription: String? {
        switch self {
        case .unavailable(let deviceName):
            return "\(Self.label(for: deviceName)) does not support Watch Together yet."
        case .disconnected(let deviceName):
            return "Lost connection to \(Self.label(for: deviceName))."
        case .timedOut(let deviceName):
            return "\(Self.label(for: deviceName)) didn't answer the party invite in time."
        case .replaced:
            return "Cancelled by a newer join request."
        case .rejected(let code, let deviceName):
            let label = Self.label(for: deviceName)
            switch code {
            case "busy": return "\(label) is busy or already in another watch party."
            case "unreachable": return "\(label) couldn't reach the watch party server."
            case "room_limit": return "This watch party is full."
            case "relay_busy": return "The watch party server is busy. Try again in a moment."
            case "invalid_invite": return "The party invite couldn't be read by \(label)."
            default: return "\(label) couldn't join the watch party (\(code))."
            }
        }
    }
}

private extension PairedDevice {
    mutating func setToken(_ t: String) { self.token = t }
}
