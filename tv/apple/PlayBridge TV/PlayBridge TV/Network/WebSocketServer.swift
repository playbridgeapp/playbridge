import Foundation
import Network
import SwiftUI
import UIKit
import Combine
import SwiftProtobuf
import CryptoKit

struct PairingRequest {
    let deviceName: String
    let deviceUUID: String
    let sasCode: String
    let connection: NWConnection
    let createdAt: Date = Date()
}

struct ConnectionHandshake {
    let deviceName: String
    let deviceUUID: String
    let commit: String
    let tvEphPriv: Curve25519.KeyAgreement.PrivateKey
    let tvEphPub: Data
    let nonceT: Data
    var senderEphPub: Data?
    var nonceS: Data?
    var sharedSecret: Data?
    var sasCode: String?
}

// MARK: - Server Logic
class WebSocketServer: ObservableObject {
    private var tlsListener: NWListener?
    private var connectedConnections: [NWConnection] = []
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var capabilitySubscriptions = ReceiverCapabilitySubscription<ObjectIdentifier>()
    private var connectionAuthorization = ConnectionAuthorization<ObjectIdentifier>()
    private var connectionDeviceNames: [ObjectIdentifier: String] = [:]
    private var authenticationTimeouts: [ObjectIdentifier: DispatchWorkItem] = [:]
    @Published var currentSenderName: String? = nil
    private var historyStore: HistoryStore?
    let progressWebhook = PlaybackProgressWebhook()
    var playlistStore: PlaylistStore?
    /// Page-controlled media plays only through the embedded proxy; cast-sheet media stays direct.
    let pageMedia: PageMediaRouter
    /// Commands that change the queue run in arrival order, behind any page-media registration.
    private var commandChain: Task<Void, Never> = Task {}
    private let commandChainLock = NSLock()

    private var inProgressHandshakes: [ObjectIdentifier: ConnectionHandshake] = [:]
    private var failedAttempts: [String: Int] = [:]
    private var lockoutUntil: [String: Date] = [:]
    private var commandResults: [String: [String: Any]] = [:]
    private var commandResultOrder: [String] = []
    private var pendingCommandIDs: Set<String> = []

    private(set) var playbackSessionID: Int = 0
    @Published private(set) var playRequestNonce: Int = 0
    private var reusePlaybackSessionOnce = false

    @MainActor
    func replaceCurrentPlayRequest(_ next: Playbridge_PlayPayload?) {
        if currentPlayRequest != nil {
            historyStore?.flushProgress()
        }
        guard let next else {
            currentPlayRequest = nil
            return
        }
        let transition = TogetherPlaybackPolicy.transition(
            hasActiveRequest: currentPlayRequest != nil,
            activeIsImage: currentPlayRequest?.resolvedMediaKind == .image,
            incomingIsImage: next.resolvedMediaKind == .image,
            currentNonce: playRequestNonce
        )
        reusePlaybackSessionOnce = transition.reuseSession
        playRequestNonce = transition.nextNonce
        currentPlayRequest = next
    }
    @Published var currentPlayRequest: Playbridge_PlayPayload? {
        willSet {
            if newValue != nil {
                if reusePlaybackSessionOnce {
                    reusePlaybackSessionOnce = false
                } else {
                    playbackSessionID &+= 1
                }
            } else {
                reusePlaybackSessionOnce = false
            }
        }
        didSet {
            if currentPlayRequest == nil {
                activePlaybackEngine = nil
                pageMedia.releaseAll()
            }
            // Keep the phone's now-playing context in sync without it having to poll.
            broadcast(playbackContextFrame())
        }
    }
    /// Engine id included on player `context` frames. Cleared when playback ends.
    private var activePlaybackEngine: String?

    func setPlaybackEngine(_ engine: String) {
        guard currentPlayRequest != nil, activePlaybackEngine != engine, !engine.isEmpty else { return }
        activePlaybackEngine = engine
        broadcast(playbackContextFrame())
    }

    func playbackContextFrame() -> [String: Any] {
        let active = currentPlayRequest != nil ? "player" : "idle"
        return PlayerPlaybackReport.context(
            active: active,
            engine: active == "player" ? activePlaybackEngine : nil)
    }
    @Published var skipPreplayForCurrentRequest = false
    @Published var isAuthenticated = false
    @Published var pendingPairingRequest: PairingRequest?
    @Published var pairedDevicesList: [PairedDevice] = []
    @Published var connectedCount: Int = 0
    @Published var connectedDeviceNames: [String] = []
    @Published var localIP: String = "0.0.0.0"
    @Published var serverState: String = "Stopped"
    // Bound wss:// port (the port external senders connect to). Nil until TLS starts.
    @Published var wssPort: UInt16?

    var deviceName: String { UIDevice.current.name }
    private let legacyAuthorizedTokensKey = "pb_authorized_tokens"
    private let authorizedTokenVerifiersKey = "pb_authorized_token_verifiers"
    private let deviceUUIDKey = "pb_device_uuid"
    private let pairedDevicesKey = "pb_paired_devices"
    private let receiverPortKey = "pb_receiver_port"
    private static let defaultReceiverPort: UInt16 = 8765
    private static let maxReceiverPortAttempts = 32

    private var autoTimeoutWork: DispatchWorkItem?
    private var keepaliveTimer: Timer?
    private var restartWork: DispatchWorkItem?
    private var restartAttempts = 0

    /// SPKI pin of our TLS cert, sent to senders at pairing. Nil until the
    /// wss:// listener starts.
    private var certFingerprint: String?

    private var deviceUUID: String {
        if let uuid = UserDefaults.standard.string(forKey: deviceUUIDKey) { return uuid }
        let newUUID = UUID().uuidString
        UserDefaults.standard.set(newUUID, forKey: deviceUUIDKey)
        return newUUID
    }

    private var pairingCredentials = PairingCredentialState()

    private func loadAndMigratePairingCredentials() -> PairingCredentialState {
        let defaults = UserDefaults.standard
        let devices: [PairedDevice]
        if let data = defaults.data(forKey: pairedDevicesKey),
           let decoded = try? JSONDecoder().decode([PairedDevice].self, from: data) {
            devices = decoded
        } else {
            devices = []
        }

        let legacyTokens = Set(
            defaults.stringArray(forKey: legacyAuthorizedTokensKey) ?? []
        )
        let storedVerifiers = Set(
            defaults.stringArray(forKey: authorizedTokenVerifiersKey) ?? []
        )
        return PairingCredentialState.migrated(
            pairedDevices: devices,
            legacyAuthorizedTokens: legacyTokens,
            authorizedTokenVerifiers: storedVerifiers
        )
    }

    private func persistPairingCredentials() {
        let defaults = UserDefaults.standard
        guard let devicesData = try? JSONEncoder().encode(pairingCredentials.pairedDevices) else {
            return
        }

        // Write both verifier-backed records before removing the legacy plaintext key.
        // If the process exits between writes, the next launch safely repeats migration.
        defaults.set(devicesData, forKey: pairedDevicesKey)
        defaults.set(
            Array(pairingCredentials.authorizedTokenVerifiers),
            forKey: authorizedTokenVerifiersKey
        )
        defaults.removeObject(forKey: legacyAuthorizedTokensKey)
        pairedDevicesList = pairingCredentials.pairedDevices
    }

    /// Re-broadcasts `playlist_status` whenever the queue changes — including index moves
    /// driven by the player UI (next/jump), which never pass through the server.
    private var playlistCancellable: AnyCancellable?
    private var subtitleStyleObserver: NSObjectProtocol?
    private var fontReceivers: [ObjectIdentifier: SubtitleFontReceiver] = [:]

    init(historyStore: HistoryStore? = nil, playlistStore: PlaylistStore? = nil,
         pageMedia: PageMediaRouter = PageMediaRouter(proxy: TVProxyHost.shared)) {
        self.pageMedia = pageMedia
        self.historyStore = historyStore
        self.playlistStore = playlistStore
        self.localIP = getIPAddress()
        self.pairingCredentials = loadAndMigratePairingCredentials()
        persistPairingCredentials()

        // objectWillChange fires *before* the mutation lands; the debounce hop onto the
        // main queue ensures we serialize the post-mutation queue state.
        playlistCancellable = playlistStore?.objectWillChange
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.broadcastPlaylistStatus() }

        subtitleStyleObserver = NotificationCenter.default.addObserver(
            forName: .playBridgeSubtitleStyleDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.broadcast(SubtitleStyleStore.shared.wireDictionary())
            }
        }
    }

    func start(port: UInt16? = nil) {
        // ContentView owns app lifecycle. Its onAppear and scenePhase callbacks can
        // occur close together, so starting must be idempotent: cancelling and
        // immediately rebinding our own fresh listener looks like EADDRINUSE and
        // would incorrectly advance the persisted receiver port on every foreground.
        guard tlsListener == nil else { return }

        let preferredPort = port ?? storedReceiverPort
        serverState = "Starting..."
        wssPort = nil

        // wss is the default and only transport. Bonjour is attached only after
        // NWListener confirms that the selected port is ready to accept connections.
        startTLSListener(
            port: preferredPort,
            attemptsRemaining: Self.maxReceiverPortAttempts
        )
        startKeepalive()
    }

    private var storedReceiverPort: UInt16 {
        let stored = UserDefaults.standard.integer(forKey: receiverPortKey)
        guard stored >= 1, let port = UInt16(exactly: stored) else {
            return Self.defaultReceiverPort
        }
        return port
    }

    private func makeBonjourService(wssPort: UInt16) -> NWListener.Service {
        let txtDict: [String: Data] = [
            "uuid": deviceUUID.data(using: .utf8)!,
            "device_name": deviceName.data(using: .utf8)!,
            "wss_port": String(wssPort).data(using: .utf8)!,
        ]
        return NWListener.Service(
            name: deviceName, type: "_playbridge._tcp", domain: nil,
            txtRecord: NetService.data(fromTXTRecord: txtDict))
    }

    private func makeTCPOptions() -> NWProtocolTCP.Options {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 60
        tcp.keepaliveInterval = 30
        tcp.keepaliveCount = 3
        return tcp
    }

    /// Starts the encrypted wss:// listener on `port`. Address collisions advance
    /// through a bounded range; every other failure stops startup and is surfaced.
    private func startTLSListener(port: UInt16, attemptsRemaining: Int) {
        let identity: TLSIdentity.Result
        do {
            identity = try TLSIdentity.loadOrCreate(commonName: deviceName)
        } catch {
            print("[wss] TLS identity unavailable: \(error)")
            certFingerprint = nil
            serverState = "Secure server failed to start"
            return
        }
        certFingerprint = identity.fingerprint

        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(
            tlsOptions.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_local_identity(
            tlsOptions.securityProtocolOptions, identity.identity)

        let parameters = NWParameters(tls: tlsOptions, tcp: makeTCPOptions())
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        do {
            let l = try NWListener(using: parameters, on: NWEndpoint.Port(integerLiteral: port))
            l.stateUpdateHandler = { [weak self, weak l] state in
                guard let self, let l, self.tlsListener === l else { return }
                self.handleTLSListenerState(
                    state,
                    listener: l,
                    port: port,
                    attemptsRemaining: attemptsRemaining
                )
            }
            l.newConnectionHandler = { [weak self] connection in
                self?.handleNewConnection(connection)
            }
            tlsListener = l
            l.start(queue: .main)
        } catch {
            print("[wss] listener error: \(error)")
            if let nwError = error as? NWError, isAddressInUse(nwError) {
                retryAfterAddressInUse(port: port, attemptsRemaining: attemptsRemaining)
            } else {
                certFingerprint = nil
                serverState = "Error: \(error.localizedDescription)"
            }
        }
    }

    private func handleTLSListenerState(
        _ state: NWListener.State,
        listener: NWListener,
        port: UInt16,
        attemptsRemaining: Int
    ) {
        switch state {
        case .ready:
            // NWListener.service can be assigned after readiness. Doing so ensures a
            // collided candidate is never advertised and TXT/SRV use the bound port.
            listener.service = makeBonjourService(wssPort: port)
            wssPort = port
            UserDefaults.standard.set(Int(port), forKey: receiverPortKey)
            serverState = "Ready to connect"
            restartAttempts = 0
            print("[wss] listening on \(port)")
        case .failed(let error):
            let failedAfterReadiness = wssPort == port
            abandonTLSListener(listener)
            if isAddressInUse(error) {
                retryAfterAddressInUse(port: port, attemptsRemaining: attemptsRemaining)
            } else {
                certFingerprint = nil
                serverState = "Error: \(error.localizedDescription)"
                print("[wss] failed: \(error)")
                if failedAfterReadiness {
                    scheduleRestart(port: port)
                }
            }
        case .waiting(let error):
            if isAddressInUse(error) {
                abandonTLSListener(listener)
                retryAfterAddressInUse(port: port, attemptsRemaining: attemptsRemaining)
            } else {
                serverState = "Waiting: \(error.localizedDescription)"
            }
        case .setup:
            serverState = "Starting..."
        case .cancelled:
            serverState = "Stopped"
        @unknown default:
            break
        }
    }

    private func abandonTLSListener(_ listener: NWListener) {
        listener.stateUpdateHandler = nil
        listener.newConnectionHandler = nil
        listener.cancel()
        tlsListener = nil
        wssPort = nil
    }

    private func isAddressInUse(_ error: NWError) -> Bool {
        if case .posix(let code) = error { return code == .EADDRINUSE }
        return false
    }

    private func retryAfterAddressInUse(port: UInt16, attemptsRemaining: Int) {
        guard attemptsRemaining > 1, port < UInt16.max else {
            certFingerprint = nil
            serverState = "No available receiver port"
            print("[wss] no available port after bounded fallback from \(storedReceiverPort)")
            return
        }
        let nextPort = port + 1
        serverState = "Port \(port) in use; trying \(nextPort)"
        startTLSListener(port: nextPort, attemptsRemaining: attemptsRemaining - 1)
    }

    func stop() {
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
        restartWork?.cancel()
        restartWork = nil
        tlsListener?.stateUpdateHandler = nil
        tlsListener?.newConnectionHandler = nil
        tlsListener?.cancel()
        tlsListener = nil
        certFingerprint = nil
        autoTimeoutWork?.cancel()
        autoTimeoutWork = nil
        inProgressHandshakes.removeAll()
        for timeout in authenticationTimeouts.values { timeout.cancel() }
        authenticationTimeouts.removeAll()
        let connections = Array(activeConnections.values)
        activeConnections.removeAll()
        capabilitySubscriptions.removeAll()
        connectionAuthorization.removeAll()
        connectionDeviceNames.removeAll()
        connectedConnections.removeAll()
        for connection in connections {
            connection.stateUpdateHandler = nil
            connection.viabilityUpdateHandler = nil
            connection.cancel()
        }
        refreshConnectedStats()
        isAuthenticated = false
        pendingPairingRequest = nil
        serverState = "Stopped"
        wssPort = nil
    }

    func restart(port: UInt16? = nil) {
        stop()
        start(port: port)
    }

    /// A listener that was previously ready may fail after a network transition.
    /// Recover that listener on the same selected port without treating the failure
    /// as a collision or scanning additional ports.
    private func scheduleRestart(port: UInt16) {
        restartWork?.cancel()
        let delay = min(pow(2.0, Double(restartAttempts)), 30.0)
        restartAttempts += 1
        let work = DispatchWorkItem { [weak self] in self?.restart(port: port) }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func startKeepalive() {
        keepaliveTimer?.invalidate()
        keepaliveTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            for connection in self.connectedConnections { self.sendPing(to: connection) }
        }
    }

    private func sendPing(to connection: NWConnection) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
        let context = NWConnection.ContentContext(identifier: "keepalive-ping", metadata: [metadata])
        connection.send(content: Data(), contentContext: context, isComplete: true,
                        completion: .contentProcessed({ [weak self] error in
            if let error = error {
                print("Keepalive ping failed for \(connection.endpoint): \(error)")
                self?.removeConnection(connection)
            }
        }))
    }

    private func handleNewConnection(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        activeConnections[id] = connection
        // Includes clients that stall before sending a pairing reveal.
        let timeout = DispatchWorkItem { [weak self, weak connection] in
            guard let self, let connection,
                  !self.connectionAuthorization.isAuthorized(id, credentials: self.pairingCredentials) else { return }
            self.removeConnection(connection)
        }
        authenticationTimeouts[id] = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: timeout)
        connection.viabilityUpdateHandler = { [weak self] isViable in
            if !isViable { self?.removeConnection(connection) }
        }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let error):
                print("WebSocket connection (\(connection.endpoint)) failed: \(error)")
                self?.removeConnection(connection)
            case .cancelled:
                self?.removeConnection(connection)
            default: break
            }
        }
        connection.start(queue: .main)
        receiveMessages(from: connection)
    }

    private func getIPAddress(from connection: NWConnection) -> String {
        if case let .hostPort(host, _) = connection.endpoint {
            switch host {
            case .name(let name, _):
                return name
            case .ipv4(let address):
                return "\(address)"
            case .ipv6(let address):
                return "\(address)"
            @unknown default:
                return "unknown"
            }
        }
        return "unknown"
    }

    private func handleHandshakeFailure(for connection: NWConnection) {
        let connId = ObjectIdentifier(connection)
        guard inProgressHandshakes.removeValue(forKey: connId) != nil else { return }
        
        DispatchQueue.main.async {
            self.serverState = "Incorrect code or connection lost"
            // Wait 3 seconds and reset to "Ready to connect"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                if self.serverState == "Incorrect code or connection lost" {
                    self.serverState = "Ready to connect"
                }
            }
        }
    }

    private func removeConnection(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard activeConnections.removeValue(forKey: id) != nil else { return }
        authenticationTimeouts.removeValue(forKey: id)?.cancel()
        capabilitySubscriptions.remove(id)
        connectionAuthorization.remove(id)
        connectionDeviceNames.removeValue(forKey: id)
        fontReceivers.removeValue(forKey: id)?.abandon()
        connection.stateUpdateHandler = nil
        connection.viabilityUpdateHandler = nil
        connection.cancel()
        handleHandshakeFailure(for: connection)
        DispatchQueue.main.async {
            self.connectedConnections.removeAll(where: { $0 === connection })
            self.refreshConnectedStats()
            self.isAuthenticated = !self.connectedConnections.isEmpty
            if self.pendingPairingRequest?.connection === connection {
                self.autoTimeoutWork?.cancel()
                self.autoTimeoutWork = nil
                self.pendingPairingRequest = nil
            }
        }
    }

    private func receiveMessages(from connection: NWConnection) {
        connection.receiveMessage { [weak self] content, context, _, error in
            guard let self, self.activeConnections[ObjectIdentifier(connection)] != nil else { return }
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                as? NWProtocolWebSocket.Metadata
            if error != nil || metadata?.opcode == .close {
                self.removeConnection(connection)
                return
            }
            if let content, metadata?.opcode == .binary {
                if self.connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: self.pairingCredentials),
                   let pointer = ImagePointer(packet: content) {
                    self.handleImagePointer(pointer)
                }
            } else if let content, metadata?.opcode == .text,
                      let jsonString = String(data: content, encoding: .utf8) {
                self.handleMessage(jsonString, data: content, from: connection)
            }
            self.receiveMessages(from: connection)
        }
    }

    // MARK: - Message Dispatch
    // Use JSONSerialization for the outer envelope (proto MessageEnvelope omits `payload`).
    // Use SwiftProtobuf JSON for all typed sub-messages.

    private func handleMessage(_ jsonString: String, data: Data, from connection: NWConnection) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msgType = json["type"] as? String else {
            print("WebSocket Error: Failed to parse message")
            return
        }
#if DEBUG
        print("WebSocket Received: \(msgType)")
#endif

        switch msgType {
        case "ping":
            send(json: ["type": "pong"], to: connection)
        case "pairing_commit":
            if let msg = try? Playbridge_PairingCommitMessage(jsonString: jsonString) {
                handlePairingCommit(msg, from: connection)
            }
        case "pairing_reveal":
            if let msg = try? Playbridge_PairingRevealMessage(jsonString: jsonString) {
                handlePairingReveal(msg, from: connection)
            }
        case "pairing_confirmation":
            if let msg = try? Playbridge_PairingConfirmationMessage(jsonString: jsonString) {
                handlePairingConfirmation(msg, from: connection)
            }
        case "auth":
            if let msg = try? Playbridge_AuthMessage(jsonString: jsonString) {
                handleAuth(msg, from: connection)
            }
        case "command":
            if connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials) {
                handleCommand(
                    action: json["action"] as? String,
                    payload: json["payload"],
                    requestID: json["requestId"] as? String,
                    from: connection
                )
            }
        case "watch_together_join":
            if connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials) {
                handleWatchTogetherJoin(json, from: connection)
            }
        case "subtitle_style_query":
            if connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials) {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.send(json: SubtitleStyleStore.shared.wireDictionary(), to: connection)
                }
            }
        case "subtitle_style":
            if connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials) {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let result = SubtitleStyleStore.shared.applyFromPhoneJSON(json)
                    if !result.changed {
                        self.send(json: SubtitleStyleStore.shared.wireDictionary(), to: connection)
                    }
                }
            }
        case "subtitle_font_begin":
            if connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials) {
                handleSubtitleFontBegin(json, from: connection)
            }
        case "subtitle_font_chunk":
            if connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials) {
                handleSubtitleFontChunk(json, from: connection)
            }
        case "subtitle_font_end":
            if connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials) {
                handleSubtitleFontEnd(json, from: connection)
            }
        case "subtitle_font_remove":
            if connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials),
               let family = json["family"] as? String {
                DispatchQueue.main.async {
                    SubtitleStyleStore.shared.removeFont(family)
                }
            }
        default:
            break
        }
    }

    private func fontReceiver(for connection: NWConnection) -> SubtitleFontReceiver {
        let id = ObjectIdentifier(connection)
        if let existing = fontReceivers[id] {
            return existing
        }
        let receiver = SubtitleFontReceiver(install: SubtitleFontLibrary.shared.add)
        fontReceivers[id] = receiver
        return receiver
    }

    private func sendFontReply(
        _ result: SubtitleFontReceiver.Result,
        transferId: String,
        to connection: NWConnection
    ) {
        switch result {
        case .ack(let received):
            send(json: [
                "type": "subtitle_font_ack",
                "transferId": transferId,
                "received": received,
            ], to: connection)
        case .installed(let family):
            send(json: [
                "type": "subtitle_font_result",
                "transferId": transferId,
                "ok": true,
                "family": family,
            ], to: connection)
        case .failed(let code):
            send(json: [
                "type": "subtitle_font_result",
                "transferId": transferId,
                "ok": false,
                "error": code,
            ], to: connection)
        }
    }

    private func handleSubtitleFontBegin(_ json: [String: Any], from connection: NWConnection) {
        guard let transferId = json["transferId"] as? String,
              let sha256 = json["sha256"] as? String,
              let rawSize = json["size"] as? NSNumber,
              CFGetTypeID(rawSize) != CFBooleanGetTypeID() else {
            return
        }
        let result = fontReceiver(for: connection).begin(
            transferId: transferId,
            size: rawSize.int64Value,
            sha256: sha256
        )
        sendFontReply(result, transferId: transferId, to: connection)
    }

    private func handleSubtitleFontChunk(_ json: [String: Any], from connection: NWConnection) {
        guard let transferId = json["transferId"] as? String,
              let data = json["data"] as? String,
              let rawOffset = json["offset"] as? NSNumber,
              CFGetTypeID(rawOffset) != CFBooleanGetTypeID() else {
            return
        }
        let result = fontReceiver(for: connection).chunk(
            transferId: transferId,
            offset: rawOffset.intValue,
            base64: data
        )
        sendFontReply(result, transferId: transferId, to: connection)
    }

    private func handleSubtitleFontEnd(_ json: [String: Any], from connection: NWConnection) {
        guard let transferId = json["transferId"] as? String else { return }
        let receiver = fontReceiver(for: connection)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = receiver.end(transferId: transferId)
            DispatchQueue.main.async {
                guard let self else { return }
                if case .installed(let family) = result {
                    SubtitleStyleStore.shared.completeFontInstall(family: family)
                }
                self.sendFontReply(result, transferId: transferId, to: connection)
            }
        }
    }

    @MainActor
    func playForWatchTogether(_ payload: Playbridge_PlayPayload) -> Bool {
        guard playlistStore?.setPlaylist(items: [payload], startIndex: 0) == true else {
            return false
        }
        let nextItem = playlistStore?.currentItem ?? payload
        TrackPreferences.shared.reset()
        progressWebhook.finish(clear: true)
        currentSenderName = nil
        skipPreplayForCurrentRequest = true
        replaceCurrentPlayRequest(nextItem)
        return true
    }

    private func handleWatchTogetherJoin(_ json: [String: Any], from connection: NWConnection) {
        guard let invite = json["invite"] as? String, !invite.isEmpty, invite.count <= 2048 else {
            send(json: ["type": "watch_together_joined", "ok": false, "error": "invalid_invite"], to: connection)
            return
        }
        let from = ((json["from"] as? String) ?? "").prefix(128)
        DispatchQueue.main.async {
            TvTogether.shared.joinFromPhone(invite: invite, from: String(from)) { [weak self] joined, error in
                var reply: [String: Any] = [
                    "type": "watch_together_joined",
                    "ok": joined != nil,
                ]
                if let joined {
                    reply["member"] = joined.member
                    reply["box_pk"] = joined.boxKey
                    reply["sign_pk"] = joined.signKey
                } else {
                    reply["error"] = error ?? "unavailable"
                }
                self?.send(json: reply, to: connection)
            }
        }
    }

    // MARK: - SAS Pairing Handshake

    private func recordPairingFailure(ip: String) {
        let attempts = (failedAttempts[ip] ?? 0) + 1
        failedAttempts[ip] = attempts
        if attempts >= 3 {
            lockoutUntil[ip] = Date().addingTimeInterval(60) // 60s lockout
            failedAttempts[ip] = 0
            print("[server] IP \(ip) locked out for 60 seconds due to 3 failed pairing attempts")
        }
    }

    private func handlePairingCommit(_ msg: Playbridge_PairingCommitMessage, from connection: NWConnection) {
        let ip = getIPAddress(from: connection)
        
        // 1. Rate-limiting check
        if let lockout = lockoutUntil[ip], lockout > Date() {
            print("[server] IP \(ip) is locked out from pairing")
            send(json: ["type": "pairing_denied"], to: connection)
            connection.cancel()
            return
        }
        
        // 2. Concurrency check (only one pairing at a time)
        if pendingPairingRequest != nil || !inProgressHandshakes.isEmpty {
            send(json: ["type": "pairing_denied"], to: connection)
            connection.cancel()
            return
        }
        
        // 3. Generate TV keypair and nonceT
        let keys = SasCrypto.generateX25519KeyPair()
        let nonceT = SasCrypto.generateNonce(size: 16)
        
        let handshake = ConnectionHandshake(
            deviceName: msg.deviceName,
            deviceUUID: msg.deviceUuid,
            commit: msg.commit,
            tvEphPriv: keys.privateKey,
            tvEphPub: keys.publicKeyBytes,
            nonceT: nonceT
        )
        
        inProgressHandshakes[ObjectIdentifier(connection)] = handshake
        
        // 4. Respond with challenge
        let challenge: [String: Any] = [
            "type": "pairing_challenge",
            "tvEphPub": keys.publicKeyBytes.base64EncodedString(),
            "nonceT": nonceT.base64EncodedString()
        ]
        send(json: challenge, to: connection)
    }

    private func handlePairingReveal(_ msg: Playbridge_PairingRevealMessage, from connection: NWConnection) {
        let connId = ObjectIdentifier(connection)
        guard var handshake = inProgressHandshakes[connId] else {
            send(json: ["type": "pairing_denied"], to: connection)
            connection.cancel()
            return
        }
        
        guard let senderEphPubBytes = Data(base64Encoded: msg.senderEphPub),
              let nonceSBytes = Data(base64Encoded: msg.nonceS) else {
            send(json: ["type": "pairing_denied"], to: connection)
            connection.cancel()
            return
        }
        
        // Verify commitment: commit == SHA-256(senderEphPub || nonceS)
        var combined = Data()
        combined.append(senderEphPubBytes)
        combined.append(nonceSBytes)
        let calculatedCommit = SasCrypto.sha256(combined).base64EncodedString()
        
        if calculatedCommit != handshake.commit {
            print("[server] Commitment mismatch — denying pairing")
            send(json: ["type": "pairing_denied"], to: connection)
            removeConnection(connection)
            recordPairingFailure(ip: getIPAddress(from: connection))
            return
        }
        
        handshake.senderEphPub = senderEphPubBytes
        handshake.nonceS = nonceSBytes
        
        // Compute ECDH shared secret
        do {
            let sharedSecret = try SasCrypto.calculateECDH(privateKey: handshake.tvEphPriv, publicKeyBytes: senderEphPubBytes)
            handshake.sharedSecret = sharedSecret
            
            // Compute transcript and SAS code
            guard let commitBytes = Data(base64Encoded: handshake.commit) else {
                send(json: ["type": "pairing_denied"], to: connection)
                removeConnection(connection)
                return
            }
            var transcript = Data()
            transcript.append(commitBytes)
            transcript.append(handshake.tvEphPub)
            transcript.append(handshake.nonceT)
            transcript.append(senderEphPubBytes)
            transcript.append(nonceSBytes)
            
            let sas = SasCrypto.generateSAS(sharedSecret: sharedSecret, transcript: transcript)
            handshake.sasCode = sas
            inProgressHandshakes[connId] = handshake
            
            // Present the code on the screen
            let request = PairingRequest(
                deviceName: handshake.deviceName,
                deviceUUID: handshake.deviceUUID,
                sasCode: sas,
                connection: connection
            )
            DispatchQueue.main.async { self.pendingPairingRequest = request }
            
            autoTimeoutWork?.cancel()
            let uuid = handshake.deviceUUID
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.pendingPairingRequest?.deviceUUID == uuid else { return }
                self.denyPairing()
            }
            autoTimeoutWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work) // 60s timeout
        } catch {
            print("[server] ECDH calculation error: \(error)")
            send(json: ["type": "pairing_denied"], to: connection)
            removeConnection(connection)
        }
    }

    private func handlePairingConfirmation(_ msg: Playbridge_PairingConfirmationMessage, from connection: NWConnection) {
        let connId = ObjectIdentifier(connection)
        guard let handshake = inProgressHandshakes[connId],
              let pending = pendingPairingRequest,
              pending.connection === connection else {
            send(json: ["type": "pairing_denied"], to: connection)
            connection.cancel()
            return
        }
        
        // Derive confirmation key and expected MAC
        guard let commitBytes = Data(base64Encoded: handshake.commit),
              let senderEphPub = handshake.senderEphPub,
              let nonceS = handshake.nonceS,
              let sharedSecret = handshake.sharedSecret else {
            send(json: ["type": "pairing_denied"], to: connection)
            connection.cancel()
            return
        }
        
        var transcript = Data()
        transcript.append(commitBytes)
        transcript.append(handshake.tvEphPub)
        transcript.append(handshake.nonceT)
        transcript.append(senderEphPub)
        transcript.append(nonceS)
        
        let prk = SasCrypto.hkdfExtract(salt: nil, ikm: sharedSecret)
        let confirmationKey = SasCrypto.hkdfExpand(
            prk: prk,
            info: "confirmationKey".data(using: .utf8),
            length: 32
        )
        let expectedMac = SasCrypto.hmacSha256(key: confirmationKey, data: transcript).base64EncodedString()
        
        if msg.mac == expectedMac {
            approvePairing(handshake: handshake, connection: connection)
        } else {
            print("[server] Confirmation MAC mismatch — denying pairing")
            denyPairing()
            recordPairingFailure(ip: getIPAddress(from: connection))
        }
    }

    private func approvePairing(handshake: ConnectionHandshake, connection: NWConnection) {
        autoTimeoutWork?.cancel()
        autoTimeoutWork = nil

        let token = UUID().uuidString

        guard let commitBytes = Data(base64Encoded: handshake.commit),
              let senderEphPub = handshake.senderEphPub,
              let nonceS = handshake.nonceS,
              let sharedSecret = handshake.sharedSecret else {
            send(json: ["type": "pairing_denied"], to: connection)
            removeConnection(connection)
            return
        }
        var transcript = Data()
        transcript.append(commitBytes)
        transcript.append(handshake.tvEphPub)
        transcript.append(handshake.nonceT)
        transcript.append(senderEphPub)
        transcript.append(nonceS)

        do {
            let transcriptHash = SasCrypto.sha256(transcript)
            let prk = SasCrypto.hkdfExtract(salt: nil, ikm: sharedSecret)
            let credentialKey = SasCrypto.hkdfExpand(
                prk: prk,
                info: "playbridgeCredentialKey-v1".data(using: .utf8),
                length: 32
            )
            let credentialNonce = SasCrypto.generateNonce(size: 12)
            let credentials = TvCapabilities.buildCredentialBundlePayload(
                token: token,
                certFingerprint: certFingerprint
            )
            let plaintext = try JSONSerialization.data(withJSONObject: credentials)
            let ciphertext = try SasCrypto.aesGcmEncrypt(
                key: credentialKey,
                nonce: credentialNonce,
                plaintext: plaintext,
                aad: transcriptHash
            )
            pairingCredentials.authorize(
                deviceUUID: handshake.deviceUUID,
                deviceName: handshake.deviceName,
                token: token
            )
            persistPairingCredentials()
            disconnectRevokedClients()
            send(json: [
                "type": "pairing_approved",
                "nonce": credentialNonce.base64EncodedString(),
                "ciphertext": ciphertext.base64EncodedString(),
            ], to: connection)
        } catch {
            print("[server] Failed to protect pairing credentials")
            send(json: ["type": "pairing_denied"], to: connection)
            removeConnection(connection)
            return
        }
        
        let ip = getIPAddress(from: connection)
        failedAttempts.removeValue(forKey: ip)
        lockoutUntil.removeValue(forKey: ip)
        
        inProgressHandshakes.removeValue(forKey: ObjectIdentifier(connection))
        completeAuth(from: connection, token: token, sendAuthResponse: false)
        pendingPairingRequest = nil
    }

    func denyPairing() {
        guard let request = pendingPairingRequest else { return }
        autoTimeoutWork?.cancel()
        autoTimeoutWork = nil
        send(json: ["type": "pairing_denied"], to: request.connection)
        
        let connId = ObjectIdentifier(request.connection)
        inProgressHandshakes.removeValue(forKey: connId)
        
        request.connection.cancel()
        pendingPairingRequest = nil
    }

    // MARK: - Auth

    /// Players this receiver advertises to the phone at auth, so the phone's player picker
    /// shows "TV Default" + AVPlayer + MPV. A concrete choice is honored per cast in
    /// `PlayerView` via the play payload's `playerMode`. (No browsers — Apple TV has no web view.)
    static let capabilityPlayers = PlaybackEngine.capabilityPlayers
    static let capabilityFeatures = TvCapabilities.defaultFeatures
    static let capabilitiesDescriptor = TvCapabilities.currentDescriptor

    /// Posted (on main) when the phone sends a `control` command (userInfo["command"]) or a
    /// `remote` key (userInfo["key"]). The active player view observes these.
    static let controlCommand = Notification.Name("PlayBridgeControlCommand")
    static let remoteKey = Notification.Name("PlayBridgeRemoteKey")
    static let queueChange = Notification.Name("PlayBridgeQueueChange")
    /// Posted when a client (re)connects; the active player re-broadcasts status + tracks.
    static let resyncRequest = Notification.Name("PlayBridgeResync")
    /// Absolute app volume. userInfo["level"] is a finite number in [0, 1].
    static let imagePointer = Notification.Name("PlayBridgeImagePointer")

    private func handleImagePointer(_ pointer: ImagePointer) {
        guard (playlistStore?.currentItem ?? currentPlayRequest)?.resolvedMediaKind == .image else { return }
        NotificationCenter.default.post(name: Self.imagePointer, object: pointer)
    }

    static let appVolumeCommand = Notification.Name("PlayBridgeAppVolume")

    /// Broadcast the current queue as `playlist_status`, matching the Android receiver's
    /// format. Echoes each item's series context (season/episode/imdbId/bingeGroup) so the
    /// phone can re-attach its lazy episode queue and match watch progress. Always sends —
    /// even when empty — so the phone clears a stale episode list.
    func broadcastPlaylistStatus(to connection: NWConnection? = nil) {
        guard let store = playlistStore else { return }
        let items: [[String: Any]] = store.items.enumerated().map { index, item in
            var obj: [String: Any] = [
                "index": index,
                "title": item.titleOrNil ?? "Item \(index + 1)",
                "itemId": store.itemIDs[index],
            ]
            if item.hasVisualMetadata {
                let vm = item.visualMetadata
                if vm.hasSeason { obj["season"] = Int(vm.season) }
                if vm.hasEpisode { obj["episode"] = Int(vm.episode) }
                if vm.hasImdbID { obj["imdbId"] = vm.imdbID }
                if vm.hasTmdbID { obj["tmdbId"] = vm.tmdbID }
            }
            if item.hasBingeGroup { obj["bingeGroup"] = item.bingeGroup }
            return item.resolvedMediaKind.enriching(obj)
        }
        var status: [String: Any] = [
            "type": "playlist_status",
            "items": items,
            "currentIndex": store.items.isEmpty ? 0 : max(store.currentIndex, 0),
            "totalCount": store.items.count,
            "queueRevision": store.queueRevision,
        ]
        if let playbackID = store.playbackID { status["playbackId"] = playbackID }
        if let currentItemID = store.currentItemID { status["currentItemId"] = currentItemID }
        if let connection { send(json: status, to: connection) } else { broadcast(status) }
    }

    /// Send a JSON object to every connected client (now-playing status, tracks, context, …).
    func broadcast(_ json: [String: Any]) {
        guard !connectedConnections.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: enriched(json)) else { return }
        let context = NWConnection.ContentContext(
            identifier: "broadcast", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        for connection in connectedConnections {
            connection.send(content: data, contentContext: context, isComplete: true,
                            completion: .contentProcessed({ _ in }))
        }
    }

    /// Status and timeline frames name the item they describe, so a phone never
    /// applies one item's chapters or position to the next.
    private func enriched(_ json: [String: Any]) -> [String: Any] {
        guard ["status", "timeline"].contains(json["type"] as? String), let store = playlistStore else { return json }
        var result = json
        if json["type"] as? String == "status", let item = store.currentItem {
            result = item.resolvedMediaKind.enriching(result)
        }
        if let playbackID = store.playbackID { result["playbackId"] = playbackID }
        if let currentItemID = store.currentItemID { result["currentItemId"] = currentItemID }
        return result
    }

    private func handleAuth(_ msg: Playbridge_AuthMessage, from connection: NWConnection) {
        guard msg.hasToken else {
            send(json: ["type": "auth_response", "success": false], to: connection)
            return
        }
        if pairingCredentials.isTokenAuthorized(msg.token) {
            pairingCredentials.updateLastConnected(token: msg.token)
            persistPairingCredentials()
            completeAuth(from: connection, token: msg.token)
        } else {
            send(json: ["type": "auth_response", "success": false], to: connection)
        }
    }

    private func completeAuth(
        from connection: NWConnection,
        token: String,
        sendAuthResponse: Bool = true
    ) {
        DispatchQueue.main.async {
            let id = ObjectIdentifier(connection)
            guard self.activeConnections[id] != nil,
                  self.pairingCredentials.isTokenAuthorized(token) else { return }
            self.connectionAuthorization.authorize(id, token: token)
            if let name = self.pairingCredentials.deviceName(forToken: token) {
                self.connectionDeviceNames[id] = name
            }
            self.authenticationTimeouts.removeValue(forKey: id)?.cancel()
            self.isAuthenticated = true
            if !self.connectedConnections.contains(where: { $0 === connection }) {
                self.connectedConnections.append(connection)
            }
            self.refreshConnectedStats()
            if sendAuthResponse {
                // Safe on reconnect: the sender has already pinned this TLS identity.
                let response = TvCapabilities.buildAuthResponsePayload(
                    certFingerprint: self.certFingerprint
                )
                self.send(json: response, to: connection)
            }
            // Re-sync now-playing for a client that connected mid-playback: context + a nudge
            // for the active player to re-broadcast its status, tracks, and settings.
            self.broadcast(self.playbackContextFrame())
            // Sync the queue too, so a re-connecting phone can re-attach its episode queue.
            self.broadcastPlaylistStatus()
            NotificationCenter.default.post(name: Self.resyncRequest, object: nil)
        }
    }

    // MARK: - Paired Device Management

    func forgetDevice(_ device: PairedDevice) {
        pairingCredentials.forgetDevice(deviceUUID: device.deviceUUID)
        persistPairingCredentials()
        disconnectRevokedClients()
    }

    func forgetAllDevices() {
        pairingCredentials.forgetAllDevices()
        persistPairingCredentials()
        disconnectRevokedClients()
    }

    private func disconnectRevokedClients() {
        for connection in connectedConnections {
            if !connectionAuthorization.isAuthorized(ObjectIdentifier(connection), credentials: pairingCredentials) {
                removeConnection(connection)
            }
        }
    }

    // MARK: - Command Handling

    private func handleCommand(
        action: String?,
        payload: Any?,
        requestID: String?,
        from connection: NWConnection
    ) {
        guard let action = action else {
            print("WebSocket Command Error: missing 'action'")
            completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
            return
        }
        if let requestID, let cached = commandResults[requestID] {
            send(json: cached, to: connection)
            if action.hasPrefix("queue_") || action == "playlist_jump" {
                broadcastPlaylistStatus(to: connection)
            }
            return
        }
        if let requestID, pendingCommandIDs.contains(requestID) { return }
        let isLateSubtitle = action == "control"
            && (payload as? [String: Any])?["command"] as? String == "add_subtitle"
        if let requestID,
           action == "play" || action == "playlist" || action == "playlist_jump"
            || action.hasPrefix("queue_") || isLateSubtitle {
            pendingCommandIDs.insert(requestID)
        }

        // context_query carries no payload — answer it (player vs idle, plus the active
        // engine when one is on screen) and replay the queue and player snapshots.
        if action == "receiver_capabilities_subscribe" {
            let id = ObjectIdentifier(connection)
            if let frame = capabilitySubscriptions.subscribe(
                id, authorized: connectionAuthorization.isAuthorized(id, credentials: pairingCredentials)) {
                send(json: frame, to: connection)
            }
            return
        }
        if action == "context_query" {
            DispatchQueue.main.async {
                self.send(json: self.playbackContextFrame(), to: connection)
                self.broadcastPlaylistStatus(to: connection)
                NotificationCenter.default.post(name: Self.resyncRequest, object: nil)
            }
            return
        }
        if action == "queue_query" {
            DispatchQueue.main.async {
                self.broadcastPlaylistStatus(to: connection)
                self.completeCommand(requestID, ok: true, to: connection)
            }
            return
        }
        if action == "mouse" {
            if let fields = payload as? [String: Any], let pointer = ImagePointer(json: fields) {
                handleImagePointer(pointer)
            }
            return
        }
        // Absolute app volume. Any other scope is ignored and is not applied
        // to system volume or HDMI-CEC.
        if action == "volume" {
            let fields = payload as? [String: Any]
            DispatchQueue.main.async {
                guard self.currentPlayRequest != nil, let fields,
                      let accepted = PlayerAppVolume.absoluteLevel(in: fields) else { return }
                NotificationCenter.default.post(
                    name: Self.appVolumeCommand, object: nil,
                    userInfo: ["level": accepted])
            }
            return
        }

        guard var payloadObj = payload else {
            print("WebSocket Command Error: missing 'payload' for action \(action)")
            completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
            return
        }
        // Optional reporting must never prevent the media command from decoding.
        if action == "playlist", var object = payloadObj as? [String: Any], let webhook = object["progressWebhook"] {
            if let fields = webhook as? [String: Any],
               let url = fields["url"] as? String, let token = fields["bearerToken"] as? String {
                object["progressWebhook"] = ["url": url, "bearerToken": token]
            } else {
                object.removeValue(forKey: "progressWebhook")
                print("Progress webhook disabled: invalid configuration")
            }
            payloadObj = object
        }
        guard JSONSerialization.isValidJSONObject(payloadObj),
              let payloadData = try? JSONSerialization.data(withJSONObject: payloadObj),
              let payloadJson = String(data: payloadData, encoding: .utf8) else {
            print("WebSocket Command Error: failed to re-encode payload for action \(action)")
            completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
            return
        }

#if DEBUG
        print("WebSocket Handling Command: \(action)")
#endif

        switch action {
        case "play":
            if var p = try? Playbridge_PlayPayload(jsonString: payloadJson), p.validURL != nil {
                p.sanitizePreferredLanguages()
                handlePlay(p, requestID: requestID, connection: connection)
            } else {
                completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
            }
        case "playlist":
            if var p = try? Playbridge_PlaylistPayload(jsonString: payloadJson) {
                for index in p.items.indices {
                    p.items[index].sanitizePreferredLanguages()
                }
                handlePlaylist(p, requestID: requestID, connection: connection)
            } else {
                completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
            }
        case "queue_add":
            guard let p = try? Playbridge_QueueAddPayload(jsonString: payloadJson) else {
                completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                return
            }
            let candidates = (p.items.isEmpty && p.hasItem ? [p.item] : p.items).map { item -> Playbridge_PlayPayload in
                var copy = item
                copy.sanitizePreferredLanguages()
                return copy
            }
            let valid = candidates.filter { $0.validURL != nil }
            ordered { [self] in
                guard let store = self.playlistStore else { return }
                guard requestID == nil || store.playbackID != nil else {
                    self.completeCommand(requestID, ok: false, error: "no_active_playback", to: connection)
                    return
                }
                guard self.playbackMatches(p.hasIfPlaybackID ? p.ifPlaybackID : nil, store: store) else {
                    self.completeCommand(requestID, ok: false, error: "stale_playback", to: connection)
                    return
                }
                guard !valid.isEmpty, valid.count == candidates.count,
                      valid.count <= PlaylistStore.maxBatchItems else {
                    self.completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                    return
                }
                guard store.items.count + valid.count <= PlaylistStore.maxItems else {
                    self.completeCommand(requestID, ok: false, error: "queue_full", to: connection)
                    return
                }
                // Queued page items are registered when they come up; refuse them now
                // if the proxy could not route them.
                guard await self.admitPageMedia(valid, routing: nil) else {
                    self.completeCommand(requestID, ok: false, error: pageMediaUnavailableError, to: connection)
                    return
                }
                guard store.addToQueue(items: valid) else {
                    self.completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                    return
                }
                let senderName = self.connectionDeviceNames[ObjectIdentifier(connection)]
                self.completeCommand(requestID, ok: true, to: connection)
                self.broadcastPlaylistStatus(to: connection)
                let addedTitle = valid.count == 1 ? valid.first?.titleOrNil : "\(valid.count) items"
                NotificationCenter.default.post(
                    name: Self.queueChange,
                    object: nil,
                    userInfo: [
                        "kind": "add",
                        "title": addedTitle as Any,
                        "senderName": senderName as Any,
                    ]
                )
            }
        case "playlist_jump":
            guard let p = try? Playbridge_PlaylistJumpPayload(jsonString: payloadJson) else {
                completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                return
            }
            ordered { [self] in
                guard let store = self.playlistStore, store.playbackID != nil else {
                    self.completeCommand(requestID, ok: false, error: "no_active_playback", to: connection)
                    return
                }
                guard self.playbackMatches(p.hasIfPlaybackID ? p.ifPlaybackID : nil, store: store) else {
                    self.completeCommand(requestID, ok: false, error: "stale_playback", to: connection)
                    return
                }
                // Register the target before it becomes current, so a refusal leaves
                // the current item playing.
                let target = p.hasItemID ? store.itemIDs.firstIndex(of: p.itemID) : Int(p.index)
                if let target, store.items.indices.contains(target),
                   await !self.admitPageMedia([store.items[target]], routing: 0) {
                    self.completeCommand(requestID, ok: false, error: pageMediaUnavailableError, to: connection)
                    self.broadcastPlaylistStatus(to: connection)
                    return
                }
                let req = p.hasItemID
                    ? store.jumpTo(itemID: p.itemID)
                    : store.jumpTo(index: Int(p.index))
                if let req {
                    if req.recordsHistory, let url = req.validURL {
                        self.historyStore?.addToHistory(
                            url: url,
                            title: req.titleOrNil,
                            headers: req.headersOrNil
                        )
                    }
                    self.replaceCurrentPlayRequest(req)
                    self.completeCommand(requestID, ok: true, to: connection)
                    let senderName = self.connectionDeviceNames[ObjectIdentifier(connection)]
                    NotificationCenter.default.post(
                        name: Self.queueChange,
                        object: nil,
                        userInfo: [
                            "kind": "jump",
                            "title": req.titleOrNil as Any,
                            "index": store.currentIndex,
                            "count": store.items.count,
                            "senderName": senderName as Any,
                        ]
                    )
                } else {
                    self.completeCommand(requestID, ok: false, error: "item_not_found", to: connection)
                }
                self.broadcastPlaylistStatus(to: connection)
            }
        case "queue_remove":
            guard let p = try? Playbridge_QueueRemovePayload(jsonString: payloadJson) else {
                completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                return
            }
            ordered { [self] in
                guard let store = self.playlistStore, store.playbackID != nil else {
                    self.completeCommand(requestID, ok: false, error: "no_active_playback", to: connection)
                    return
                }
                guard self.playbackMatches(p.hasIfPlaybackID ? p.ifPlaybackID : nil, store: store) else {
                    self.completeCommand(requestID, ok: false, error: "stale_playback", to: connection)
                    return
                }
                guard !p.itemIds.isEmpty else {
                    self.completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                    return
                }
                let previousItemID = store.currentItemID
                if store.remove(itemIDs: Set(p.itemIds)) {
                    if previousItemID != store.currentItemID {
                        self.replaceCurrentPlayRequest(store.currentItem)
                    }
                    self.retainPageMedia()
                    self.completeCommand(requestID, ok: true, to: connection)
                } else {
                    self.completeCommand(requestID, ok: false, error: "item_not_found", to: connection)
                }
                self.broadcastPlaylistStatus(to: connection)
            }
        case "queue_move":
            guard let p = try? Playbridge_QueueMovePayload(jsonString: payloadJson), !p.itemID.isEmpty else {
                completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                return
            }
            ordered { [self] in
                guard let store = self.playlistStore, store.playbackID != nil else {
                    self.completeCommand(requestID, ok: false, error: "no_active_playback", to: connection)
                    return
                }
                guard self.playbackMatches(p.hasIfPlaybackID ? p.ifPlaybackID : nil, store: store) else {
                    self.completeCommand(requestID, ok: false, error: "stale_playback", to: connection)
                    return
                }
                let moved = store.move(
                    itemID: p.itemID,
                    beforeItemID: p.hasBeforeItemID ? p.beforeItemID : nil
                )
                self.completeCommand(requestID, ok: moved,
                                     error: moved ? nil : "item_not_found", to: connection)
                self.broadcastPlaylistStatus(to: connection)
            }
        case "queue_clear":
            guard let p = try? Playbridge_QueueClearPayload(jsonString: payloadJson) else {
                completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                return
            }
            ordered { [self] in
                guard let store = self.playlistStore, store.playbackID != nil else {
                    self.completeCommand(requestID, ok: false, error: "no_active_playback", to: connection)
                    return
                }
                guard self.playbackMatches(p.hasIfPlaybackID ? p.ifPlaybackID : nil, store: store) else {
                    self.completeCommand(requestID, ok: false, error: "stale_playback", to: connection)
                    return
                }
                self.progressWebhook.finish(clear: true)
                store.clear()
                self.currentPlayRequest = nil
                self.currentSenderName = nil
                self.pageMedia.releaseAll()
                self.completeCommand(requestID, ok: true, to: connection)
                self.broadcastPlaylistStatus(to: connection)
            }
        case "control":
            if let p = try? Playbridge_ControlPayload(jsonString: payloadJson), !p.command.isEmpty {
                if p.command == "add_subtitle" {
                    ordered { [self] in
                        await self.addLateSubtitle(p, requestID: requestID, connection: connection)
                    }
                    return
                }
                let senderName = self.connectionDeviceNames[ObjectIdentifier(connection)]
                DispatchQueue.main.async {
                    if StillWatchingGate.isPrompting {
                        if p.command == "stop" {
                            NotificationCenter.default.post(name: .playBridgeStillWatchingStop, object: nil)
                        } else {
                            NotificationCenter.default.post(name: .playBridgeStillWatchingResume, object: nil)
                        }
                        return
                    }
                    NotificationCenter.default.post(name: .playBridgeUserActivity, object: nil)
                    var info: [String: Any] = ["command": p.command]
                    if let senderName { info["senderName"] = senderName }
                    NotificationCenter.default.post(
                        name: Self.controlCommand, object: nil, userInfo: info)
                }
            }
        case "remote":
            if let p = try? Playbridge_RemotePayload(jsonString: payloadJson), !p.key.isEmpty {
                DispatchQueue.main.async {
                    if StillWatchingGate.isPrompting {
                        // Back dismisses the prompt. Home leaves playback for the idle screen.
                        // Every other remote key resumes playback.
                        if p.key == "back" || p.key == "home" {
                            NotificationCenter.default.post(
                                name: Self.remoteKey, object: nil, userInfo: ["key": p.key])
                            return
                        }
                        NotificationCenter.default.post(name: .playBridgeStillWatchingResume, object: nil)
                        return
                    }
                    NotificationCenter.default.post(name: .playBridgeUserActivity, object: nil)
                    NotificationCenter.default.post(
                        name: Self.remoteKey, object: nil, userInfo: ["key": p.key])
                }
            }
        default:
            print("Unknown command action: \(action)")
            completeCommand(requestID, ok: false, error: "unsupported", to: connection)
        }
    }

    /// Runs `work` on the main actor once every earlier ordered command has finished.
    private func ordered(_ work: @escaping @MainActor () async -> Void) {
        commandChainLock.lock()
        defer { commandChainLock.unlock() }
        let previous = commandChain
        commandChain = Task { @MainActor in
            await previous.value
            await work()
        }
    }

    /// Page items must be routable before the queue accepts them. `routing` is the
    /// index of the item that starts playing now; it is registered before the
    /// command succeeds. Cast-sheet items always pass without touching the proxy.
    private func admitPageMedia(_ items: [Playbridge_PlayPayload], routing index: Int?) async -> Bool {
        do {
            for item in items { try await pageMedia.preflight(item.pageMediaSource) }
            if let index { _ = try await pageMedia.route(items[index].pageMediaSource) }
            return true
        } catch {
            return false
        }
    }

    /// Keeps proxy registrations only for page items still in the queue.
    private func retainPageMedia() {
        guard let store = playlistStore else { return }
        pageMedia.retain(only: Set(store.items.filter(\.isPageControlled).map(\.pageMediaSource)))
    }

    private func addLateSubtitle(_ p: Playbridge_ControlPayload, requestID: String?, connection: NWConnection) async {
        guard p.hasSubtitleResource, ExternalSubtitleDownload.isValid(p.subtitleResource) else {
            completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
            return
        }
        guard let store = playlistStore, store.playbackID != nil else {
            completeCommand(requestID, ok: false, error: "no_active_playback", to: connection)
            return
        }
        var resource = p.subtitleResource
        if let item = store.currentItem, item.isPageControlled {
            // A website's subtitle is fetched by the proxy under the item's network policy.
            do {
                let proxied = try await pageMedia.lateSubtitle(
                    url: resource.url, headers: resource.headers, for: item.pageMediaSource)
                guard store.currentItem?.pageMediaSource == item.pageMediaSource else {
                    completeCommand(requestID, ok: false, error: "subtitle_unavailable", to: connection)
                    return
                }
                resource.url = proxied.absoluteString
                resource.headers = [:]
            } catch {
                completeCommand(requestID, ok: false, error: "subtitle_unavailable", to: connection)
                return
            }
        }
        var completed = false
        let finish: (Bool) -> Void = { [weak self] ok in
            guard let self, !completed else { return }
            completed = true
            self.completeCommand(requestID, ok: ok,
                                 error: ok ? nil : "subtitle_unavailable", to: connection)
        }
        let senderName = connectionDeviceNames[ObjectIdentifier(connection)]
        var info: [String: Any] = [
            "command": p.command,
            "subtitleResource": resource,
            "subtitleCompletion": finish,
        ]
        if let senderName { info["senderName"] = senderName }
        NotificationCenter.default.post(
            name: Self.controlCommand, object: nil,
            userInfo: info)
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { finish(false) }
    }

    private func playbackMatches(_ expected: String?, store: PlaylistStore) -> Bool {
        expected == nil || expected == store.playbackID
    }

    private func completeCommand(
        _ requestID: String?, ok: Bool, error: String? = nil, to connection: NWConnection
    ) {
        guard let requestID else { return }
        pendingCommandIDs.remove(requestID)
        var result: [String: Any] = [
            "type": "command_result",
            "requestId": requestID,
            "ok": ok,
            "queueRevision": playlistStore?.queueRevision ?? 0,
        ]
        if let error { result["error"] = error }
        if let playbackID = playlistStore?.playbackID { result["playbackId"] = playbackID }
        commandResults[requestID] = result
        commandResultOrder.removeAll { $0 == requestID }
        commandResultOrder.append(requestID)
        if commandResultOrder.count > 256 {
            let expired = commandResultOrder.removeFirst()
            commandResults.removeValue(forKey: expired)
        }
        send(json: result, to: connection)
    }

    func handlePlay(_ payload: Playbridge_PlayPayload, requestID: String? = nil, connection: NWConnection? = nil) {
        guard let url = payload.validURL else { return }
        var payload = payload
        payload.sanitizePreferredLanguages()
        print("WebSocket Play: \(payload.titleOrNil ?? "No Title")")
        #if DEBUG
        if payload.preferredAudioLanguageOrNil != nil || payload.preferredSubtitleLanguageOrNil != nil {
            print("[WebSocket] play preferred languages audio=\(payload.preferredAudioLanguageOrNil ?? "-") sub=\(payload.preferredSubtitleLanguageOrNil ?? "-")")
        }
        #endif
        debugLogNetworkRequest("WebSocket play", url: url, headers: payload.headersOrNil)
        ordered { [self] in
            guard await self.admitPageMedia([payload], routing: 0) else {
                if let connection { self.completeCommand(requestID, ok: false, error: pageMediaUnavailableError, to: connection) }
                return
            }
            guard self.playlistStore?.setPlaylist(items: [payload], startIndex: 0) == true else {
                if let connection { self.completeCommand(requestID, ok: false, error: "invalid_command", to: connection) }
                return
            }
            self.retainPageMedia()
            TrackPreferences.shared.reset() // new cast session — drop carried track picks
            self.progressWebhook.finish(clear: true)
            if payload.recordsHistory {
                self.historyStore?.addToHistory(url: url, title: payload.titleOrNil, headers: payload.headersOrNil)
            }
            if let connection { self.completeCommand(requestID, ok: true, to: connection) }
            self.currentSenderName = connection.flatMap { self.connectionDeviceNames[ObjectIdentifier($0)] }
            // A single play command has no preplay opt-in, so it never shows the screen.
            self.skipPreplayForCurrentRequest = true
            self.replaceCurrentPlayRequest(self.playlistStore?.currentItem ?? payload)
        }
    }

    private func handlePlaylist(_ payload: Playbridge_PlaylistPayload, requestID: String?, connection: NWConnection) {
        let indexed = payload.items.enumerated().filter { $0.element.validURL != nil }
        // Senders put artwork on the playlist; give it to items that carry none.
        let valid = indexed.map { entry -> Playbridge_PlayPayload in
            var item = entry.element
            if !item.hasVisualMetadata, payload.hasVisualMetadata { item.visualMetadata = payload.visualMetadata }
            return item
        }
        let startIndex = indexed.firstIndex { $0.offset == Int(payload.startIndex) } ?? 0
        print("WebSocket Playlist: \(valid.count)/\(payload.items.count) items, startIndex: \(payload.startIndex)")
        for (index, item) in valid.enumerated() {
            if let url = item.validURL {
                debugLogNetworkRequest(
                    "WebSocket playlist item \(index)",
                    url: url,
                    headers: item.headersOrNil
                )
            }
        }
        guard !valid.isEmpty,
              QueueItemIDs.resolve(payload.items.map { $0.hasItemID ? $0.itemID : nil }) != nil else {
            completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
            return
        }
        ordered { [self] in
            guard await self.admitPageMedia(valid, routing: startIndex) else {
                self.completeCommand(requestID, ok: false, error: pageMediaUnavailableError, to: connection)
                return
            }
            guard self.playlistStore?.setPlaylist(items: valid, startIndex: startIndex) == true else {
                self.completeCommand(requestID, ok: false, error: "invalid_command", to: connection)
                return
            }
            self.retainPageMedia()
            TrackPreferences.shared.reset() // new cast session — drop carried track picks
            self.progressWebhook.finish(clear: true)
            self.completeCommand(requestID, ok: true, to: connection)
            self.progressWebhook.configure(
                url: payload.hasProgressWebhook ? payload.progressWebhook.url : nil,
                token: payload.hasProgressWebhook ? payload.progressWebhook.bearerToken : nil,
                playbackID: self.playlistStore?.playbackID ?? UUID().uuidString)
            // Pre-play is opt-in; skipPreplay still wins.
            self.skipPreplayForCurrentRequest = !payload.preplay || payload.skipPreplay
            self.currentSenderName = self.connectionDeviceNames[ObjectIdentifier(connection)]
            if let first = self.playlistStore?.currentItem, let firstURL = first.validURL {
                if first.recordsHistory { self.historyStore?.addToHistory(url: firstURL, title: first.titleOrNil, headers: first.headersOrNil) }
                self.replaceCurrentPlayRequest(first)
            }
        }
    }

    func playBookmark(_ item: PlaybackHistoryItem, startOver: Bool) {
        guard let resume = historyStore?.resumePayload(for: item, startOver: startOver),
              !resume.items.isEmpty else { return }
        let payloads: [Playbridge_PlayPayload] = resume.items.enumerated().map { idx, qItem in
            var p = Playbridge_PlayPayload()
            p.url = qItem.url
            if let title = qItem.title { p.title = title }
            if let headers = qItem.headers, !headers.isEmpty { p.headers = headers }
            p.subtitleResources = qItem.subtitles.map { sub in
                var s = Playbridge_SubtitleResource()
                s.url = sub.url
                if let label = sub.label { s.label = label }
                if let lang = TrackLanguagePolicy.normalizedCode(sub.language) { s.language = lang }
                if let h = sub.headers, !h.isEmpty { s.headers = h }
                return s
            }
            if let audioLang = TrackLanguagePolicy.normalizedCode(qItem.preferredAudioLanguage) {
                p.preferredAudioLanguage = audioLang
            }
            if let subLang = TrackLanguagePolicy.normalizedCode(qItem.preferredSubtitleLanguage) {
                p.preferredSubtitleLanguage = subLang
            }
            if idx == resume.startIndex {
                p.startPositionMs = resume.startPositionMs
            } else if let pos = qItem.startPositionMs {
                p.startPositionMs = pos
            }
            if item.isPrivate {
                p.skipHistory = true
            }
            return p
        }
        let targetIndex = min(max(0, resume.startIndex), payloads.count - 1)
        let target = payloads[targetIndex]
        TrackPreferences.shared.reset()
        progressWebhook.finish(clear: true)
        currentSenderName = nil
        skipPreplayForCurrentRequest = true
        // Load even a single bookmark into the queue, like a cast. The player only acts on
        // Back, engine switches and phone commands for the queue's current item; with an
        // empty queue those were silently ignored.
        guard playlistStore?.setPlaylist(items: payloads, startIndex: targetIndex) == true else { return }
        if !item.isPrivate, let url = target.validURL {
            historyStore?.addToHistory(url: url, title: target.titleOrNil, headers: target.headersOrNil)
        }
        replaceCurrentPlayRequest(playlistStore?.currentItem ?? target)
    }

    private func refreshConnectedStats() {
        connectedCount = connectedConnections.count
        connectedDeviceNames = connectedConnections.compactMap { connectionDeviceNames[ObjectIdentifier($0)] }
    }

    // MARK: - Send

    private func send(json: [String: Any], to connection: NWConnection) {
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return }
        let context = NWConnection.ContentContext(
            identifier: "send", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        connection.send(
            content: data, contentContext: context, isComplete: true,
            completion: .contentProcessed({ _ in }))
    }

    private func getIPAddress() -> String {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0 {
            var ptr = ifaddr
            while ptr != nil {
                let interface = ptr?.pointee
                if interface?.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                    let name = String(cString: (interface?.ifa_name)!)
                    if name == "en0" || name == "en1" {
                        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        getnameinfo(
                            interface?.ifa_addr, socklen_t((interface?.ifa_addr.pointee.sa_len)!),
                            &hostname, socklen_t(hostname.count), nil, socklen_t(NI_MAXSERV),
                            NI_NUMERICHOST)
                        address = String(cString: hostname)
                    }
                }
                ptr = ptr?.pointee.ifa_next
            }
            freeifaddrs(ifaddr)
        }
        return address ?? "0.0.0.0"
    }
}
