package com.playbridge.player.server

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.BroadcastReceiver
import android.content.IntentFilter
import android.content.Intent
import android.os.Build
import android.database.ContentObserver
import android.media.AudioManager
import android.provider.Settings
import android.os.IBinder
import android.util.Log
import com.playbridge.player.logging.FileLogger
import com.playbridge.player.logging.DebugNetworkLogger
import com.playbridge.player.player.MpvProcess
import com.playbridge.player.player.RendererProcessSupervisor
import com.playbridge.player.player.RendererProcessPrewarmer
import androidx.core.app.NotificationCompat
import com.playbridge.player.MainActivity
import com.playbridge.player.mirror.ScreenMirrorActivity
import com.playbridge.player.mirror.ScreenMirrorReceiverController
import com.playbridge.player.R
import com.playbridge.shared.logging.redactUrlForLog
import com.playbridge.shared.protocol.IncomingMessage
import com.playbridge.shared.protocol.createCommandResultJson
import com.playbridge.shared.protocol.createContextJson
import com.playbridge.shared.protocol.encodeSubtitleResourceJson
import com.playbridge.shared.protocol.rejection
import com.playbridge.player.pairing.PairingStore
import com.playbridge.player.model.PairedDevice
import com.playbridge.player.userscript.UserScriptController
import com.playbridge.player.userscript.UserScriptReview
import com.playbridge.player.userscript.UserScriptRuntime
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import java.net.Inet4Address
import java.net.NetworkInterface

private const val TAG = "ServerService"
private const val CHANNEL_ID = "playbridge_server"
private const val CHANNEL_ID_LAUNCH = "playbridge_launch"
private const val NOTIFICATION_ID = 1
private const val NOTIFICATION_ID_LAUNCH = 2
private const val MPV_PROCESS_EXIT_TIMEOUT_MS = 5_000L

// browser_prefs keys for the TV browser User-Agent override (see IncomingMessage.UserAgent).
private const val KEY_ACTIVE_UA_NAME = "active_user_agent_name"
private const val KEY_ACTIVE_UA_VALUE = "active_user_agent_value"
// Newest part of the TV log sent per logs_query; the phone shows at most a few thousand lines.
private const val MAX_LOGS_REPLY_CHARS = 1_000_000
private const val KEY_SAVED_UAS = "saved_user_agents"

class ServerService : Service() {

    private val audioManager by lazy { getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    private val volumePublication = TvVolumePublication()
    private val volumeChanged = Runnable {
        webSocketServer?.refreshCapabilities()
        volumePublication.changed(currentVolumeState())?.let { frame ->
            scope.launch { webSocketServer?.broadcastStatus(frame) }
        }
    }
    private fun scheduleVolumeState() {
        mainHandler.removeCallbacks(volumeChanged)
        mainHandler.postDelayed(volumeChanged, 150L)
    }
    private val volumeObserver = object : ContentObserver(android.os.Handler(android.os.Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) = scheduleVolumeState()
    }
    private val volumeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = scheduleVolumeState()
    }
    private fun currentVolumeState(): TvVolumeState? = if (audioManager.isVolumeFixed) null else TvVolumeState(
        normalizedTvVolume(audioManager.getStreamVolume(AudioManager.STREAM_MUSIC), audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)),
        audioManager.isStreamMute(AudioManager.STREAM_MUSIC),
    )

    private val capabilityPackageReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.data?.schemeSpecificPart != TvCapabilityProvider.GECKO_PACKAGE) return
            // PACKAGE_REMOVED with replacing=true is only half of an upgrade.
            if (intent.action == Intent.ACTION_PACKAGE_REMOVED && intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)) return
            webSocketServer?.refreshCapabilities()
        }
    }

    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private val webhookTransport = PlaybackWebhookTransport()
    private val playbackWebhook = PlaybackWebhook(webhookTransport::send)
    private val pendingWebhooks = object : LinkedHashMap<Long, playbridge.ProgressWebhook?>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, playbridge.ProgressWebhook?>): Boolean = size > 8
    }
    private var webSocketServer: WebSocketServer? = null
    private lateinit var pairingStore: PairingStore
    private lateinit var userScripts: UserScriptController
    private lateinit var overlayWindow: OverlayWindowHelper
    private lateinit var screenMirrorController: ScreenMirrorReceiverController

    // Track what is currently active on the TV. @Volatile: written by main-thread
    // lifecycle setters and the broadcast receiver, read by the IO-dispatcher command
    // collector (handleMessage routes Remote/Mouse/BrowserControl on it).
    private val contextLock = Any()
    @Volatile
    private var activeContext: String = "idle"
        set(value) = synchronized(contextLock) {
            field = value
            // Both browser engines own their playback process; warming MPV/Exo there only
            // consumes memory. Cover every command and lifecycle context transition here.
            RendererProcessPrewarmer.setBrowserActive(value == "browser" || value == "browser_external")
        }
    private var activityLaunchesInFlight = 0
    @Volatile
    private var activePlayerEngine: String? = null
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    @Volatile
    private var pendingPlayerLaunchAfterMpvExit: Runnable? = null
    private var pendingPlayerLaunchGeneration = 0L
    private val pendingCommandIds = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    private val commandResultCache = object : LinkedHashMap<String, String>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?): Boolean = size > 256
    }

    private val _serverInfo = MutableStateFlow<ServerInfo?>(null)
    val serverInfo: StateFlow<ServerInfo?> = _serverInfo.asStateFlow()

    data class ServerInfo(
        val ip: String,
        val port: Int,
        val token: String
    )

    private lateinit var nsdManager: android.net.nsd.NsdManager
    private var registrationListener: android.net.nsd.NsdManager.RegistrationListener? = null

    // Receives ACTION_CONTEXT_IDLE from the tv/browser app (separate APK) when its
    // BrowserActivity is destroyed, so activeContext can be reset to "idle".
    private val contextIdleReceiver = object : android.content.BroadcastReceiver() {
        override fun onReceive(context: android.content.Context, intent: Intent) {
            if (intent.action == ACTION_CONTEXT_IDLE) {
                setContextIdleInternal(setOf("browser", "browser_external"))
            }
        }
    }

    private val externalBrowserContextReceiver = object : android.content.BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != ACTION_CONTEXT_BROWSER_EXTERNAL) return
            recoverExternalBrowserContextInternal()
        }
    }

    // Signature-protected plugin -> player channel. Only the external browser owns these
    // statuses; late messages after switching modes must not overwrite the phone scrubber.
    private val browserVideoStatusReceiver = object : android.content.BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != ACTION_BROWSER_VIDEO_STATUS) return
            intent.getStringExtra(EXTRA_BROWSER_VIDEO_STATUS_JSON)?.let(::receiveExternalBrowserVideoStatusInternal)
        }
    }

    private fun recoverExternalBrowserContextInternal() {
        synchronized(contextLock) {
            if (!canRecoverExternalBrowserContext(
                    activeContext,
                    activityLaunchesInFlight > 0 || pendingPlayerLaunchAfterMpvExit != null,
                )) return
            activeContext = "browser_external"
            activePlayerEngine = null
            broadcastContext()
        }
    }

    private fun receiveExternalBrowserVideoStatusInternal(json: String) {
        if (activeContext != "browser_external") return
        if (json.length > MAX_BROWSER_VIDEO_STATUS_BYTES ||
            json.toByteArray(Charsets.UTF_8).size > MAX_BROWSER_VIDEO_STATUS_BYTES) return
        try {
            if (org.json.JSONObject(json).optString("type") != "status") return
        } catch (_: Exception) { return }
        broadcastPlaylistStatusInternal(json)
    }

    private val playerProcessEventReceiver = object : android.content.BroadcastReceiver() {
        override fun onReceive(context: android.content.Context, intent: Intent) {
            if (intent.action != ACTION_PLAYER_PROCESS_EVENT) return
            when (intent.getStringExtra(EXTRA_PLAYER_PROCESS_EVENT)) {
                PLAYER_PROCESS_EVENT_STATUS -> intent.getStringExtra(EXTRA_PLAYER_STATUS_JSON)
                    ?.let(::broadcastPlaylistStatusInternal)
                PLAYER_PROCESS_EVENT_CONTEXT_PLAYER -> setContextPlayerInternal(
                    intent.getStringExtra(EXTRA_TARGET_PLAYER_ENGINE),
                )
                PLAYER_PROCESS_EVENT_CONTEXT_BROWSER -> setContextBrowserInternal()
                PLAYER_PROCESS_EVENT_CONTEXT_IDLE -> setContextIdleInternal(
                    onlyIfOneOf = setOf("player"),
                    onlyIfEngine = intent.getStringExtra(EXTRA_TARGET_PLAYER_ENGINE),
                )
                PLAYER_PROCESS_EVENT_LAUNCH_PLAYER -> playerLaunchIntent(intent)?.let {
                    launchAfterMpvProcessExit(
                        it,
                        "Launching replacement from private MPV process",
                    )
                }
            }
        }
    }

    private fun launchAfterMpvProcessExit(intent: Intent, reason: String) {
        // Reserve ownership throughout the async exit wait, including private-process launches
        // received by a freshly recreated service whose context was initially idle.
        setContextPlayerInternal(intent.getStringExtra(
            com.playbridge.player.player.PlayerHostActivity.EXTRA_RENDERER,
        ))
        MpvProcess.terminateRunningProcess(this)
        val generation = RendererProcessSupervisor.nextGeneration(
            RendererProcessSupervisor.Kind.MPV,
        )

        pendingPlayerLaunchAfterMpvExit?.let(mainHandler::removeCallbacks)
        val launch = Runnable {
            pendingPlayerLaunchAfterMpvExit = null
            if (_staticInstance === this &&
                RendererProcessSupervisor.isCurrentGeneration(
                    RendererProcessSupervisor.Kind.MPV,
                    generation,
                )
            ) {
                launchActivityFromBackground(intent, reason)
            }
        }
        pendingPlayerLaunchAfterMpvExit = launch
        pendingPlayerLaunchGeneration = generation

        FileLogger.i(TAG, "Waiting for private MPV process to exit before launching replacement")
        MpvProcess.awaitExit(this, MPV_PROCESS_EXIT_TIMEOUT_MS) { exited ->
            if (!exited) {
                FileLogger.e(
                    TAG,
                    "Private MPV process did not exit within ${MPV_PROCESS_EXIT_TIMEOUT_MS}ms; " +
                        "launching replacement after hard timeout",
                )
            }
            if (pendingPlayerLaunchAfterMpvExit === launch &&
                pendingPlayerLaunchGeneration == generation &&
                RendererProcessSupervisor.isCurrentGeneration(
                    RendererProcessSupervisor.Kind.MPV,
                    generation,
                )
            ) {
                launch.run()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun playerLaunchIntent(intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(EXTRA_PLAYER_LAUNCH_INTENT, Intent::class.java)
        } else {
            intent.getParcelableExtra(EXTRA_PLAYER_LAUNCH_INTENT)
        }

    private val subtitleStyles by lazy { com.playbridge.player.player.SubtitleStyleStore.get(this) }
    private val subtitleFonts by lazy { com.playbridge.shared.player.SubtitleFontReceiver(subtitleStyles::addFont) }

    override fun onCreate() {
        super.onCreate()
        _staticInstance = this
        pairingStore = PairingStore(applicationContext)
        // Every paired phone sees a style change, whether it came from TV Settings or a phone.
        scope.launch {
            kotlinx.coroutines.flow.combine(subtitleStyles.style, subtitleStyles.installedFonts) { style, _ -> style }
                .drop(1)
                .collect(::broadcastSubtitleStyle)
        }
        contentResolver.registerContentObserver(Settings.System.CONTENT_URI, true, volumeObserver)
        androidx.core.content.ContextCompat.registerReceiver(this, volumeReceiver, IntentFilter().apply {
            addAction("android.media.VOLUME_CHANGED_ACTION")
            addAction("android.media.STREAM_MUTE_CHANGED_ACTION")
        }, androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED)
        androidx.core.content.ContextCompat.registerReceiver(
            this, capabilityPackageReceiver,
            IntentFilter().apply {
                addAction(Intent.ACTION_PACKAGE_ADDED)
                addAction(Intent.ACTION_PACKAGE_REMOVED)
                addAction(Intent.ACTION_PACKAGE_CHANGED)
                addAction(Intent.ACTION_PACKAGE_REPLACED)
                addDataScheme("package")
            },
            androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        userScripts = UserScriptRuntime.attach(
            applicationContext,
            publishPrompt = { review, decision -> showScriptPrompt(review, decision) },
            clearPrompt = { clearUserScriptPrompt() },
        )
        userScripts.ensureMigrated()
        overlayWindow = OverlayWindowHelper(applicationContext)
        screenMirrorController = ScreenMirrorReceiverController(
            context = applicationContext,
            send = { frame -> scope.launch { webSocketServer?.broadcastStatus(frame) } },
            onEnded = { mainHandler.post { setContextIdleInternal(setOf("screen_mirror")) } },
        )
        _screenMirrorController = screenMirrorController
        nsdManager = getSystemService(Context.NSD_SERVICE) as android.net.nsd.NsdManager


        createNotificationChannel()
        val filter = android.content.IntentFilter().apply {
            addAction(ACTION_CONTEXT_IDLE)
        }
        // Require the signature-protected CONTEXT_IDLE permission so only our own
        // packages (signed with the same keystore) can reset activeContext.
        val contextIdlePermission = "com.playbridge.permission.CONTEXT_IDLE"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(
                contextIdleReceiver,
                filter,
                contextIdlePermission,
                null,
                RECEIVER_EXPORTED
            )
        } else {
            registerReceiver(contextIdleReceiver, filter, contextIdlePermission, null)
        }

        val browserVideoFilter = android.content.IntentFilter(ACTION_BROWSER_VIDEO_STATUS)
        val browserControlPermission = "com.playbridge.permission.BROWSER_CONTROL"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(browserVideoStatusReceiver, browserVideoFilter, browserControlPermission,
                null, RECEIVER_EXPORTED)
        } else {
            androidx.core.content.ContextCompat.registerReceiver(
                this, browserVideoStatusReceiver, browserVideoFilter, browserControlPermission,
                null, androidx.core.content.ContextCompat.RECEIVER_EXPORTED
            )
        }

        val playerProcessFilter = android.content.IntentFilter(ACTION_PLAYER_PROCESS_EVENT)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(playerProcessEventReceiver, playerProcessFilter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(playerProcessEventReceiver, playerProcessFilter)
        }
        androidx.core.content.ContextCompat.registerReceiver(
            this, externalBrowserContextReceiver,
            android.content.IntentFilter(ACTION_CONTEXT_BROWSER_EXTERNAL), browserControlPermission,
            null, androidx.core.content.ContextCompat.RECEIVER_EXPORTED
        )
        // The hello may arrive before ServerService is recreated; consume its resumed snapshot.
        PluginBridge.recoverContextIfResumed()
        // A surviving, resumed plugin can restore context after lmkd kills this process.
        // Older plugins simply ignore this command. Require the permission in both directions.
        sendPluginCommand(Intent(ACTION_BROWSER_CONTROL).apply {
            setPackage("com.playbridge.geckoview.plugin")
            putExtra(EXTRA_BROWSER_ACTION, "announce_context")
        })
        // If this Service was recreated without process death, prewarm may still be suspended
        // from its previous browser context. Reconcile after giving the reply a startup turn.
        mainHandler.postDelayed({
            if (_staticInstance === this) {
                RendererProcessPrewarmer.setBrowserActive(
                    activeContext == "browser" || activeContext == "browser_external",
                )
            }
        }, 1_500L)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                createNotification(),
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            )
        } else {
            startForeground(NOTIFICATION_ID, createNotification())
        }
        startServer()
        return START_STICKY
    }

    private fun registerNsdService(port: Int, wssPort: Int?) {
        if (registrationListener != null) return // Already registered

        val deviceName = advertisedDeviceName(this)

        scope.launch(kotlinx.coroutines.Dispatchers.IO) {
            val deviceId = pairingStore.getOrCreateDeviceId()
            val prefs = getSharedPreferences("browser_prefs", Context.MODE_PRIVATE)
            val preferredIp = prefs.getString("preferred_ip", "auto")

            val serviceInfo = android.net.nsd.NsdServiceInfo().apply {
                serviceName = deviceName
                serviceType = com.playbridge.shared.protocol.NsdConstants.SERVICE_TYPE
                setPort(port)
                setAttribute("uuid", deviceId)
                // Advertise wss_port only when the TLS listener actually bound, so
                // senders don't get stranded preferring a wss port that isn't up.
                if (wssPort != null) {
                    setAttribute(
                        com.playbridge.shared.protocol.NsdConstants.KEY_WSS_PORT,
                        wssPort.toString()
                    )
                }
                if (preferredIp != null && preferredIp != "auto" && preferredIp.isNotEmpty()) {
                    setAttribute("custom_ip", preferredIp)
                }
            }

            doRegisterNsdService(serviceInfo, attempt = 1, maxAttempts = 4)
        }
    }

    /**
     * Attempts to register the NSD service, retrying up to [maxAttempts] times with
     * increasing back-off (3 s, 6 s, 9 s …) on FAILURE_INTERNAL_ERROR (code 0).
     *
     * This handles the race that can occur when a server restart unregisters the old
     * NSD entry asynchronously — if the mDNS daemon hasn't finished tearing down the
     * previous record when the new registration arrives, Android returns error 0 and
     * the TV silently becomes undiscoverable.  Retrying after a short delay resolves it.
     */
    private fun doRegisterNsdService(
        serviceInfo: android.net.nsd.NsdServiceInfo,
        attempt: Int,
        maxAttempts: Int
    ) {
        registrationListener = object : android.net.nsd.NsdManager.RegistrationListener {
            override fun onServiceRegistered(nsdServiceInfo: android.net.nsd.NsdServiceInfo) {
                FileLogger.i(TAG, "NSD service registered: ${nsdServiceInfo.serviceName} (attempt $attempt)")
            }

            override fun onRegistrationFailed(si: android.net.nsd.NsdServiceInfo, errorCode: Int) {
                FileLogger.e(TAG, "NSD registration failed (attempt $attempt/$maxAttempts): error $errorCode")
                registrationListener = null
                if (attempt < maxAttempts) {
                    val delayMs = 3_000L * attempt   // 3 s, 6 s, 9 s
                    FileLogger.i(TAG, "Retrying NSD registration in ${delayMs / 1000}s…")
                    scope.launch(kotlinx.coroutines.Dispatchers.IO) {
                        kotlinx.coroutines.delay(delayMs)
                        // Only retry if nobody else re-registered in the meantime
                        if (registrationListener == null) {
                            doRegisterNsdService(serviceInfo, attempt + 1, maxAttempts)
                        }
                    }
                } else {
                    FileLogger.e(TAG, "NSD registration gave up after $maxAttempts attempts — device not discoverable via NSD. Use 'Restart Server' in Settings to try again.")
                }
            }

            override fun onServiceUnregistered(arg0: android.net.nsd.NsdServiceInfo) {
                FileLogger.d(TAG, "NSD service unregistered")
            }

            override fun onUnregistrationFailed(si: android.net.nsd.NsdServiceInfo, errorCode: Int) {
                FileLogger.e(TAG, "NSD unregistration failed: $errorCode")
            }
        }

        nsdManager.registerService(
            serviceInfo,
            android.net.nsd.NsdManager.PROTOCOL_DNS_SD,
            registrationListener
        )
    }

    private fun startServer() {
        if (webSocketServer != null) return  // Already running from a previous onStartCommand
        scope.launch(kotlinx.coroutines.Dispatchers.IO) {
            val port = pairingStore.serverPort.first()
            val ip = getLocalIpAddress(applicationContext) ?: "unknown"

            val tlsDir = java.io.File(filesDir, "tls").also { it.mkdirs() }
            webSocketServer = WebSocketServer(
                port = port,
                isTokenAuthorized = { token -> pairingStore.isTokenAuthorized(token) },
                deviceNameForToken = { token -> pairingStore.deviceNameForToken(token) },
                onPairingApproved = { deviceName, deviceUUID ->
                    val newToken = java.util.UUID.randomUUID().toString()
                    val receiverUUID = pairingStore.getOrCreateDeviceId()
                    pairingStore.addAuthorizedPairedDevice(
                        com.playbridge.player.model.PairedDevice(
                            id = java.util.UUID.randomUUID().toString(),
                            name = deviceName,
                            deviceUUID = deviceUUID,
                        ),
                        newToken,
                        legacyDeviceUUID = receiverUUID,
                    )
                    newToken
                },
                onPairingCompleted = { deviceUUID, approved ->
                    _pairingCompletions.tryEmit(PairingCompletion(deviceUUID, approved))
                },
                tlsDir = tlsDir,
                // Persist and advertise only after Java-WebSocket confirms the listener
                // is bound. The SRV port and wss_port must describe the same live endpoint.
                onWssReady = { actualPort ->
                    scope.launch {
                        pairingStore.setServerPort(actualPort)
                        _serverInfo.value = ServerInfo(ip = ip, port = actualPort, token = "")
                        registerNsdService(actualPort, actualPort)
                    }
                },
                // One publication owner refreshes this builder on package changes and auth.
                capabilities = { TvCapabilityProvider.current(this@ServerService) },
                initialVolumeState = { volumePublication.sync(currentVolumeState()) },
            ).also { server ->
                server.start()

                // Observe connection state for notification updates and expose to UI
                launch {
                    server.connectionState.collect { state ->
                        try {
                            updateNotification(state)
                            _connectionState.value = state

                            when (state) {
                                is WebSocketServer.ConnectionState.Connected -> overlayWindow.show()
                                is WebSocketServer.ConnectionState.Running,
                                is WebSocketServer.ConnectionState.Stopped -> overlayWindow.hide()
                                is WebSocketServer.ConnectionState.Error -> {
                                    // Delay hiding the overlay window to allow error feedback to be displayed in the foreground
                                    launch {
                                        delay(3000)
                                        if (server.connectionState.value !is WebSocketServer.ConnectionState.Connected) {
                                            overlayWindow.hide()
                                        }
                                    }
                                }
                                else -> Unit
                            }

                            // PairedDevice is recorded by onPairingApproved when pairing completes.
                        } catch (e: Exception) {
                            FileLogger.e(TAG, "connectionState collector crashed on state: $state", e)
                        }
                    }
                }

                // Observe connected client count
                launch {
                    server.connectedClientCount.collect { count ->
                        try {
                            _connectedClientCount.value = count
                        } catch (e: Exception) {
                            FileLogger.e(TAG, "connectedClientCount collector crashed", e)
                        }
                    }
                }

                // Forward pendingPairingRequest to the static flow for MainActivity to observe.
                launch {
                    server.pendingPairingRequest.collect { request ->
                        _pendingPairingRequest.value = request
                    }
                }

                // Expose commands for the activity to observe
                launch {
                    server.commands.collect { command ->
                        try {
                            handleMessage(command)
                        } catch (e: Exception) {
                            FileLogger.e(TAG, "commands collector crashed on command", e)
                        }
                    }
                }

                // When the phone sends request_pairing, bring the app to the foreground showing
                // PairingScreen so the user can read the PIN before typing it on the phone.
                launch {
                    server.connectionAttemptFlow.collect {
                        try {
                            // ── Context guard ────────────────────────────────────────────────────────
                            when (activeContext) {
                                "player", "external_player" -> {
                                    FileLogger.d(TAG, "request_pairing ignored — video is playing")
                                    return@collect
                                }
                                "browser" -> {
                                    FileLogger.d(TAG, "request_pairing ignored — browser is active")
                                    return@collect
                                }
                            }

                            overlayWindow.show()
                            val intent = Intent(applicationContext, MainActivity::class.java).apply {
                                action = ACTION_OPEN_PAIRING
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                            }
                            launchActivityFromBackground(intent, "New device connecting — showing pairing screen")
                        } catch (e: Exception) {
                            FileLogger.e(TAG, "connectionAttemptFlow collector crashed", e)
                        }
                    }
                }
            }

            FileLogger.i(TAG, "Server startup requested at $ip beginning with port $port")
        }
    }

    /** The paired phone's name for a connection, or null when it has none (the player then says "a phone"). */
    private fun senderNameOf(connectionId: Long): String? = webSocketServer?.pairedDeviceName(connectionId)

    /** Marks an in-process player intent as phone-originated, with the phone's name when known. */
    private fun Intent.putPhoneOrigin(connectionId: Long) {
        putExtra(EXTRA_FROM_PHONE, true)
        senderNameOf(connectionId)?.let { putExtra(EXTRA_SENDER_NAME, it) }
    }

    private fun handleMessage(command: WebSocketServer.RoutedCommand) {
        val msg = command.message
        val isQueueV1 = msg is IncomingMessage.QueueAdd || msg is IncomingMessage.PlaylistJump ||
            msg is IncomingMessage.QueueQuery || msg is IncomingMessage.QueueRemove ||
            msg is IncomingMessage.QueueMove || msg is IncomingMessage.QueueClear
        val isLateSubtitle = msg is IncomingMessage.Control && msg.payload.command == "add_subtitle"
        // A retried playlist must not start playback twice.
        val isPlaylist = msg is IncomingMessage.Playlist
        command.requestId?.takeIf { isQueueV1 || isLateSubtitle || isPlaylist }?.let { requestId ->
            val cached = synchronized(commandResultCache) { commandResultCache[requestId] }
            if (cached != null) {
                scope.launch { webSocketServer?.sendTo(command.connectionId, cached) }
                return
            }
            if (!pendingCommandIds.add(requestId)) return
        }
        if (msg is IncomingMessage.QueueQuery && activeContext != "player") {
            val pending = PendingQueueCommand(command.connectionId, command.requestId, msg)
            completeQueueCommand(
                pending,
                ok = true,
                error = null,
                playbackId = null,
                queueRevision = 0,
                playlistStatusJson = org.json.JSONObject().apply {
                    put("type", "playlist_status")
                    put("items", org.json.JSONArray())
                    put("currentIndex", 0)
                    put("totalCount", 0)
                    put("queueRevision", 0)
                }.toString(),
            )
            return
        }
        if (isQueueV1 && activeContext != "player") {
            completeQueueCommand(
                PendingQueueCommand(command.connectionId, command.requestId, msg),
                ok = false,
                error = "no_active_playback",
                playbackId = null,
                queueRevision = 0,
            )
            return
        }
        val isDebug = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (isDebug && msg !is IncomingMessage.Mouse) {
            // Incoming payloads can contain authenticated stream URLs and Cookie headers.
            // Keep debug logs structural; individual handlers log safe summaries below.
            logDebugLong(TAG, "Command received: ${msg.javaClass.simpleName}")
        }

        if (msg !is IncomingMessage.Mouse) {
            FileLogger.i(TAG, "=== MESSAGE RECEIVED ===")
            FileLogger.i(TAG, "Message type: ${msg.javaClass.simpleName}")
        }

        val replacesScreenMirror = msg is IncomingMessage.Browser ||
            msg is IncomingMessage.Playlist ||
            (msg is IncomingMessage.Control && msg.payload.command == "stop")
        if (activeContext == "screen_mirror" && replacesScreenMirror) {
            // Only commands that actually replace/stop the visible content end mirroring.
            // Status queries, volume keys, and unrelated management commands must not.
            screenMirrorController.stop("replaced_by_cast_command")
        }

        when (msg) {
            is IncomingMessage.Browser -> {
                val url = msg.payload.url
                val phoneBrowserMode = msg.payload.browser_mode ?: "webview"
                val tvBrowserMode = getSharedPreferences("browser_prefs", Context.MODE_PRIVATE)
                    .getString("browser_mode_override", "phone") ?: "phone"
                val browserMode = tvBrowserMode.takeIf { it == "webview" || it == "gecko" }
                    ?: phoneBrowserMode
                val desktopMode = msg.payload.desktop_mode ?: false
                // Cold-start case: a freshly launched browser reads its UA override straight
                // from prefs (live changes while already open go via ACTION_USER_AGENT_CHANGED).
                val userAgentValue = getSharedPreferences("browser_prefs", Context.MODE_PRIVATE)
                    .getString(KEY_ACTIVE_UA_VALUE, "") ?: ""

                FileLogger.i(TAG, "Browser command: ${redactUrlForLog(url)} (mode: $browserMode)")
                DebugNetworkLogger.urlAndHeaders(TAG, "Browser command", url, null)

                val useGecko = browserMode == "gecko"
                stopPlayerForBrowser()
                dismissBrowsers(
                    exceptPackage = if (useGecko && isGeckoApkInstalled()) {
                        "com.playbridge.geckoview.plugin"
                    } else {
                        packageName
                    },
                )

                if (useGecko) {
                    if (isGeckoApkInstalled()) {
                        activeContext = "browser_external"
                        broadcastContext()
                        val browserIntent = Intent("com.playbridge.player.ACTION_BROWSER").apply {
                            setPackage("com.playbridge.geckoview.plugin")
                            putExtra("extra_url", url)
                            putExtra("extra_browser_mode", browserMode)
                            putExtra("extra_desktop_mode", desktopMode)
                            putExtra(EXTRA_USER_AGENT_VALUE, userAgentValue)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        }
                        launchActivityFromBackground(browserIntent, "Opening GeckoView plugin")
                    } else {
                        FileLogger.w(TAG, "GeckoView requested but plugin not installed. Falling back to internal WebView.")
                        scope.launch {
                            try {
                                webSocketServer?.broadcastStatus(
                                    "{\"type\":\"browser_fallback\",\"message\":\"GeckoView engine not installed. Using System WebView.\"}"
                                )
                            } catch (e: Exception) {
                                FileLogger.e(TAG, "Failed to send browser fallback status", e)
                            }
                        }

                        activeContext = "browser"
                        broadcastContext()
                        val browserIntent = Intent("com.playbridge.player.ACTION_BROWSER_INTERNAL").apply {
                            setPackage(packageName)
                            putExtra("extra_url", url)
                            putExtra("extra_desktop_mode", desktopMode)
                            putExtra(EXTRA_USER_AGENT_VALUE, userAgentValue)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        }
                        launchActivityFromBackground(browserIntent, "Opening internal WebView")
                    }
                } else {
                    activeContext = "browser"
                    broadcastContext()
                    val browserIntent = Intent("com.playbridge.player.ACTION_BROWSER_INTERNAL").apply {
                        setPackage(packageName)
                        putExtra("extra_url", url)
                        putExtra("extra_desktop_mode", desktopMode)
                        putExtra(EXTRA_USER_AGENT_VALUE, userAgentValue)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    }
                    launchActivityFromBackground(browserIntent, "Opening internal WebView")
                }
            }
            is IncomingMessage.Control -> {
                FileLogger.i(TAG, "Control command: ${msg.payload.command}")
                val targetPlayerEngine = activePlayerEngine
                val lateSubtitle = msg.payload.subtitle_resource
                if (msg.payload.command == "add_subtitle" && lateSubtitle == null) {
                    FileLogger.w(TAG, "Ignoring subtitle add without a resource")
                    completeLateSubtitleCommand(command.connectionId, command.requestId, false, "invalid_command")
                    return
                }
                if (msg.payload.command == "add_subtitle" && activeContext != "player") {
                    completeLateSubtitleCommand(command.connectionId, command.requestId, false, "no_active_playback")
                    return
                }
                if (msg.payload.command == "stop") {
                    activeContext = "idle"
                    broadcastContext()
                }
                val intent = Intent(ACTION_CONTROL).apply {
                    putExtra(EXTRA_COMMAND, msg.payload.command)
                    putPhoneOrigin(command.connectionId)
                    if (msg.payload.command == "add_subtitle" && lateSubtitle != null) {
                        putExtra(EXTRA_SUBTITLE_RESOURCE, encodeSubtitleResourceJson(lateSubtitle))
                        putExtra(EXTRA_SUBTITLE_REQUEST_ID, command.requestId)
                        putExtra(EXTRA_SUBTITLE_CONNECTION_ID, command.connectionId)
                    }
                    putExtra(EXTRA_TARGET_PLAYER_ENGINE, targetPlayerEngine)
                    setPackage(packageName)
                }
                sendBroadcast(intent)
                if (msg.payload.command == "stop") activePlayerEngine = null
            }
            is IncomingMessage.Remote -> {
                FileLogger.i(TAG, "Remote command received")
                val remoteKey = msg.payload.key
                if (remoteKey == "volume_up" || remoteKey == "volume_down" || remoteKey == "mute") {
                    // System media volume — handle centrally so it works in every context.
                    val am = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                    val direction = when (remoteKey) {
                        "volume_up" -> android.media.AudioManager.ADJUST_RAISE
                        "volume_down" -> android.media.AudioManager.ADJUST_LOWER
                        else -> android.media.AudioManager.ADJUST_TOGGLE_MUTE
                    }
                    am.adjustStreamVolume(
                        android.media.AudioManager.STREAM_MUSIC,
                        direction,
                        android.media.AudioManager.FLAG_SHOW_UI
                    )
                    scheduleVolumeState()
                } else if (activeContext == "browser_external") {
                    val browserIntent = Intent(ACTION_REMOTE).apply {
                        putExtra(EXTRA_REMOTE_KEY, msg.payload.key)
                        setPackage("com.playbridge.geckoview.plugin")
                    }
                    sendPluginCommand(browserIntent)
                } else {
                    val intent = Intent(ACTION_REMOTE).apply {
                        putExtra(EXTRA_REMOTE_KEY, msg.payload.key)
                        putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
                        setPackage(packageName)
                    }
                    sendBroadcast(intent)
                }
            }
            is IncomingMessage.Mouse -> {
                val intent = Intent(ACTION_MOUSE).apply {
                    putExtra(EXTRA_MOUSE_EVENT, msg.payload.event)
                    putExtra(EXTRA_MOUSE_DX, msg.payload.dx)
                    putExtra(EXTRA_MOUSE_DY, msg.payload.dy)
                }

                when (activeContext) {
                    "browser_external" -> {
                        intent.setPackage("com.playbridge.geckoview.plugin")
                        sendPluginCommand(intent)
                    }
                    "browser", "player" -> {
                        intent.putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
                        intent.setPackage(packageName)
                        sendBroadcast(intent)
                    }
                    // "idle" or any unknown context: nothing on screen to receive mouse
                    // events; dropping rather than waking both packages.
                }
            }
            is IncomingMessage.BrowserControl -> {
                FileLogger.i(TAG, "Browser control received")
                if (activeContext == "browser_external") {
                    val browserIntent = Intent(ACTION_BROWSER_CONTROL).apply {
                        putExtra(EXTRA_BROWSER_ACTION, msg.payload.action)
                        setPackage("com.playbridge.geckoview.plugin")
                    }
                    sendPluginCommand(browserIntent)
                } else {
                    val intent = Intent(ACTION_BROWSER_CONTROL).apply {
                        putExtra(EXTRA_BROWSER_ACTION, msg.payload.action)
                        setPackage(packageName)
                    }
                    sendBroadcast(intent)
                }
            }
            is IncomingMessage.ScreenMirrorStart -> {
                if (activeContext != "screen_mirror") {
                    sendBroadcast(Intent(ACTION_CONTROL).apply {
                        putExtra(EXTRA_COMMAND, "stop")
                        setPackage(packageName)
                    })
                    dismissBrowsers()
                    activeContext = "screen_mirror"
                    activePlayerEngine = null
                    broadcastContext()
                }
                screenMirrorController.start(msg.sessionId)
                launchActivityFromBackground(
                    Intent(this, ScreenMirrorActivity::class.java).addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    ),
                    "Starting screen mirror",
                )
            }
            is IncomingMessage.ScreenMirrorOffer,
            is IncomingMessage.ScreenMirrorCandidate,
            is IncomingMessage.ScreenMirrorStop -> screenMirrorController.handle(msg)
            is IncomingMessage.ScreenMirrorReady,
            is IncomingMessage.ScreenMirrorAnswer,
            is IncomingMessage.ScreenMirrorEvent -> {
                // These are receiver-to-sender frames and must never arrive as commands.
            }
            is IncomingMessage.ReceiverCapabilitiesSubscribe -> Unit // Handled only by the authenticated socket owner.
            is IncomingMessage.ContextQuery -> {
                FileLogger.i(TAG, "Context query - responding with: $activeContext")
                scope.launch {
                    webSocketServer?.sendTo(command.connectionId, createContextJson(wireContext(activeContext), wireEngine(activeContext)))
                    volumePublication.sync(currentVolumeState())?.let { webSocketServer?.sendTo(command.connectionId, it) }
                }
                // Ask the running player to re-broadcast playlist/tracks/status so a
                // freshly (re)connected phone can repopulate its remote screen — these
                // are otherwise only sent on change events.
                sendBroadcast(Intent(ACTION_RESYNC).apply {
                    setPackage(packageName)
                    putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
                })
            }
            is IncomingMessage.Playlist -> {
                val payload = msg.payload
                FileLogger.i(TAG, "=== PLAYLIST COMMAND === (${payload.items.size} items, startIndex: ${payload.start_index})")
                payload.items.forEachIndexed { index, item ->
                    DebugNetworkLogger.urlAndHeaders(
                        TAG,
                        "Playlist item $index",
                        item.url,
                        item.headers,
                    )
                }

                if (payload.items.isEmpty() || payload.items.any { it.url.isBlank() } ||
                    payload.start_index !in payload.items.indices
                ) {
                    FileLogger.w(TAG, "Rejecting playlist without playable items")
                    completeCommand(command, ok = false, error = "invalid_command")
                    return
                }

                when (val error = launchPlaylist(payload, senderName = senderNameOf(command.connectionId))) {
                    null -> completeCommand(command, ok = true)
                    else -> completeCommand(command, ok = false, error = error)
                }
            }
            is IncomingMessage.QueueAdd -> {
                val requestedItems = buildList {
                    msg.payload.item?.let(::add)
                    addAll(msg.payload.items)
                }
                val item = requestedItems.firstOrNull()
                FileLogger.i(TAG, "=== QUEUE_ADD === count: ${requestedItems.size}")
                if (command.requestId != null || msg.payload.items.isNotEmpty() || msg.payload.if_playback_id != null) {
                    pendingQueueCommands.add(PendingQueueCommand(command.connectionId, command.requestId, msg))
                    sendBroadcast(Intent(ACTION_QUEUE_MUTATE).apply {
                        setPackage(packageName)
                        putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
                    })
                } else if (item != null) {
                    DebugNetworkLogger.urlAndHeaders(TAG, "Queue item", item.url, item.headers)
                    // Buffer the item so the player can drain it even if its receiver isn't registered yet.
                    // The broadcast acts only as a wake signal — the player always reads from pendingQueueItems.
                    pendingQueueItems.add(item)
                    sendBroadcast(Intent(ACTION_QUEUE_ADD).apply {
                        setPackage(packageName)
                        putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
                    })
                }
            }
            is IncomingMessage.PlaylistJump -> {
                if (command.requestId != null || msg.payload.item_id != null || msg.payload.if_playback_id != null) {
                    pendingQueueCommands.add(
                        PendingQueueCommand(command.connectionId, command.requestId, msg, senderNameOf(command.connectionId)),
                    )
                    sendBroadcast(Intent(ACTION_QUEUE_MUTATE).apply {
                        setPackage(packageName)
                        putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
                    })
                    return
                }
                FileLogger.i(TAG, "=== PLAYLIST_JUMP === index: ${msg.payload.index}")
                val intent = Intent(ACTION_PLAYLIST_JUMP).apply {
                    putExtra(EXTRA_PLAYLIST_JUMP_INDEX, msg.payload.index)
                    putPhoneOrigin(command.connectionId)
                    putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
                    setPackage(packageName)
                }
                sendBroadcast(intent)
            }
            is IncomingMessage.QueueQuery,
            is IncomingMessage.QueueRemove,
            is IncomingMessage.QueueMove,
            is IncomingMessage.QueueClear -> {
                pendingQueueCommands.add(PendingQueueCommand(command.connectionId, command.requestId, msg))
                sendBroadcast(Intent(ACTION_QUEUE_MUTATE).apply {
                    setPackage(packageName)
                    putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
                })
            }
            is IncomingMessage.Ping -> {
                // Handled by WebSocketServer
            }
            is IncomingMessage.PairingRequest,
            is IncomingMessage.PairingCommit,
            is IncomingMessage.PairingChallenge,
            is IncomingMessage.PairingReveal,
            is IncomingMessage.PairingConfirmation,
            is IncomingMessage.Auth -> {
                // Handled inside WebSocketServer's auth loop — should never reach here.
            }
            is IncomingMessage.UserScript -> {
                // Don't block the command collector on the TV prompt. Names, sizes and
                // hash prefixes are logged by UserScriptController; never the script body.
                val connectionId = command.connectionId
                scope.launch {
                    val sender = webSocketServer?.senderName(connectionId)
                    try {
                        userScripts.onPhoneMessage(sender, msg.name, msg.content)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        FileLogger.w(TAG, "User script handling failed: ${e.javaClass.simpleName}")
                    }
                    broadcastUserScripts()
                }
            }
            is IncomingMessage.UserScriptQuery -> broadcastUserScripts()
            // A change is announced by the observer in onCreate; an unchanged style still replies.
            is IncomingMessage.SubtitleStyle ->
                if (!subtitleStyles.set(msg.style)) broadcastSubtitleStyle(msg.style)
            is IncomingMessage.SubtitleStyleQuery -> broadcastSubtitleStyle(subtitleStyles.style.value)
            is IncomingMessage.WatchTogetherJoin -> {
                FileLogger.i(TAG, "Watch Together join from a paired phone")
                val connectionId = command.connectionId
                com.playbridge.player.together.TvTogether.joinFromPhone(this, msg.invite, msg.from) { joined, error ->
                    val reply = com.playbridge.shared.protocol.createWatchTogetherJoinedJson(
                        ok = joined != null,
                        member = joined?.member,
                        boxKey = joined?.boxKey,
                        signKey = joined?.signKey,
                        error = error,
                    )
                    scope.launch { webSocketServer?.sendTo(connectionId, reply) }
                }
            }
            // A phone sends its custom font in ordered pieces and waits for each reply.
            is IncomingMessage.SubtitleFontBegin ->
                replyToFont(command, msg.transferId, subtitleFonts.begin(msg.transferId, msg.size, msg.sha256))
            is IncomingMessage.SubtitleFontChunk ->
                replyToFont(command, msg.transferId, subtitleFonts.chunk(msg.transferId, msg.offset, msg.data))
            is IncomingMessage.SubtitleFontRemove -> scope.launch(kotlinx.coroutines.Dispatchers.IO) {
                subtitleStyles.removeFont(msg.family)
            }
            is IncomingMessage.SubtitleFontEnd -> scope.launch(kotlinx.coroutines.Dispatchers.IO) {
                val result = subtitleFonts.end(msg.transferId)
                if (result is com.playbridge.shared.player.SubtitleFontReceiver.Result.Installed) {
                    FileLogger.i(TAG, "Custom subtitle font installed")
                }
                replyToFont(command, msg.transferId, result)
            }
            is IncomingMessage.UserAgent -> {
                val prefs = getSharedPreferences("browser_prefs", Context.MODE_PRIVATE)
                when {
                    msg.name.isBlank() -> {
                        // "Default" selected on the phone — clear the active override only;
                        // saved entries are untouched so they're still pickable later.
                        prefs.edit().remove(KEY_ACTIVE_UA_NAME).remove(KEY_ACTIVE_UA_VALUE).apply()
                        FileLogger.i(TAG, "TV user agent reset to default")
                    }
                    msg.value.isBlank() -> {
                        // Remove a saved entry by name; fall back to default if it was active.
                        saveSavedUserAgents(prefs, loadSavedUserAgents(prefs).filterNot { it.first == msg.name })
                        if (prefs.getString(KEY_ACTIVE_UA_NAME, null) == msg.name) {
                            prefs.edit().remove(KEY_ACTIVE_UA_NAME).remove(KEY_ACTIVE_UA_VALUE).apply()
                        }
                        FileLogger.i(TAG, "TV user agent removed: ${msg.name}")
                    }
                    else -> {
                        if (msg.save) {
                            val updated = loadSavedUserAgents(prefs).filterNot { it.first == msg.name } + (msg.name to msg.value)
                            saveSavedUserAgents(prefs, updated)
                        }
                        prefs.edit()
                            .putString(KEY_ACTIVE_UA_NAME, msg.name)
                            .putString(KEY_ACTIVE_UA_VALUE, msg.value)
                            .apply()
                        FileLogger.i(TAG, "TV user agent set: ${msg.name} (save=${msg.save})")
                    }
                }
                applyUserAgentLive(prefs)
                broadcastUserAgents(prefs)
            }
            is IncomingMessage.LogsQuery -> sendLogs(command, msg.clear)
            is IncomingMessage.UserAgentQuery ->
                broadcastUserAgents(getSharedPreferences("browser_prefs", Context.MODE_PRIVATE))
            is IncomingMessage.Unknown -> {
                val level = parseTvVolumeCommand(msg.raw)
                val index = level?.let { tvVolumeIndex(it, audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)) }
                if (index != null && !audioManager.isVolumeFixed) {
                    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, index, AudioManager.FLAG_SHOW_UI)
                    scheduleVolumeState()
                } else {
                    FileLogger.w(TAG, "Ignoring unknown or unsupported command")
                    completeCommand(command, ok = false, error = msg.rejection())
                }
            }
        }
    }

    /**
     * The protocol's context enum is idle/player/browser/screen_mirror. "browser_external"
     * (the GeckoView plugin) is an internal routing value; senders must see "browser", or
     * they show "Nothing playing" and hide the browser remote.
     */
    private fun wireContext(context: String): String = Companion.wireContext(context)

    private fun wireEngine(context: String): String? = Companion.wireEngine(context, activePlayerEngine)

    private fun broadcastContext() {
        scope.launch {
            webSocketServer?.broadcastStatus(createContextJson(wireContext(activeContext), wireEngine(activeContext)))
        }
    }

    /**
     * Answers only the requesting paired connection. Clearing deletes the files first, so
     * the reply never carries lines from before the clear.
     */
    private fun sendLogs(command: WebSocketServer.RoutedCommand, clear: Boolean) {
        scope.launch(kotlinx.coroutines.Dispatchers.IO) {
            val enabled = FileLogger.isEnabled()
            if (clear && enabled) FileLogger.clearLogs()
            val (text, truncated) = if (enabled && !clear) FileLogger.readTail(MAX_LOGS_REPLY_CHARS) else "" to false
            webSocketServer?.sendTo(
                command.connectionId,
                com.playbridge.shared.protocol.createLogsJson(command.requestId, enabled, text, truncated),
            )
        }
    }

    /** Send the phone the names of installed user scripts (the *.js in external files dir). */
    private fun replyToFont(
        command: WebSocketServer.RoutedCommand,
        transferId: String,
        result: com.playbridge.shared.player.SubtitleFontReceiver.Result,
    ) {
        val json = when (result) {
            is com.playbridge.shared.player.SubtitleFontReceiver.Result.Ack ->
                com.playbridge.shared.protocol.createSubtitleFontAckJson(transferId, result.received)
            is com.playbridge.shared.player.SubtitleFontReceiver.Result.Installed ->
                com.playbridge.shared.protocol.createSubtitleFontResultJson(transferId, result.family, null)
            is com.playbridge.shared.player.SubtitleFontReceiver.Result.Failed ->
                com.playbridge.shared.protocol.createSubtitleFontResultJson(transferId, null, result.code)
        }
        scope.launch { webSocketServer?.sendTo(command.connectionId, json) }
    }

    private fun broadcastSubtitleStyle(style: com.playbridge.shared.player.SubtitleStyle) {
        scope.launch {
            webSocketServer?.broadcastStatus(
                com.playbridge.shared.protocol.createSubtitleStyleJson(style, subtitleStyles.installedFonts.value),
            )
        }
    }

    private fun broadcastUserScripts() {
        val names = try {
            getExternalFilesDir(null)?.listFiles { f -> f.isFile && f.name.endsWith(".js") }
                ?.map { it.name }?.sorted() ?: emptyList()
        } catch (e: Exception) {
            FileLogger.w(TAG, "Failed to list user scripts: ${e.message}")
            emptyList()
        }
        scope.launch {
            webSocketServer?.broadcastStatus(
                com.playbridge.shared.protocol.createUserScriptsJson(names)
            )
        }
    }

    private fun loadSavedUserAgents(prefs: android.content.SharedPreferences): List<Pair<String, String>> {
        return try {
            val arr = org.json.JSONArray(prefs.getString(KEY_SAVED_UAS, "[]") ?: "[]")
            (0 until arr.length()).map { i ->
                val o = arr.getJSONObject(i)
                o.getString("name") to o.getString("value")
            }
        } catch (e: Exception) {
            FileLogger.w(TAG, "Failed to load saved user agents: ${e.message}")
            emptyList()
        }
    }

    private fun saveSavedUserAgents(prefs: android.content.SharedPreferences, entries: List<Pair<String, String>>) {
        val arr = org.json.JSONArray()
        entries.forEach { (name, value) ->
            arr.put(org.json.JSONObject().apply { put("name", name); put("value", value) })
        }
        prefs.edit().putString(KEY_SAVED_UAS, arr.toString()).apply()
    }

    /** Push the active UA to whichever browser is currently on screen, if any. */
    private fun applyUserAgentLive(prefs: android.content.SharedPreferences) {
        val value = prefs.getString(KEY_ACTIVE_UA_VALUE, "") ?: ""
        val pkg = when (activeContext) {
            "browser_external" -> "com.playbridge.geckoview.plugin"
            "browser" -> packageName
            // "idle"/"player": nothing on screen to update live — the next browser launch
            // reads prefs fresh (see the Browser handler above).
            else -> return
        }
        val intent = Intent(ACTION_USER_AGENT_CHANGED).apply {
            putExtra(EXTRA_USER_AGENT_VALUE, value)
            setPackage(pkg)
        }
        if (pkg == "com.playbridge.geckoview.plugin") sendPluginCommand(intent) else sendBroadcast(intent)
    }

    /** Tell the phone's manager the TV's saved user agents + which one (if any) is active. */
    private fun broadcastUserAgents(prefs: android.content.SharedPreferences) {
        val active = prefs.getString(KEY_ACTIVE_UA_NAME, "") ?: ""
        val entries = loadSavedUserAgents(prefs)
        scope.launch {
            webSocketServer?.broadcastStatus(
                com.playbridge.shared.protocol.createUserAgentsJson(active, entries)
            )
        }
    }

    /**
     * Broadcast playlist status to connected phone clients.
     * Called by player activities via the static helper.
     */
    internal fun broadcastPlaylistStatusInternal(statusJson: String) {
        playbackWebhook.observe(statusJson)
        scope.launch {
            webSocketServer?.broadcastStatus(statusJson)
        }
    }

    /** Prefer the registered Binder endpoint, with signature-protected broadcast fallback. */
    private fun sendPluginCommand(intent: Intent) {
        PluginBridge.sendCommand(intent) {
            sendBroadcast(intent, "com.playbridge.permission.BROWSER_CONTROL")
        }
    }

    /** Remove browser activities from their tasks when another mode takes over. */
    private fun dismissBrowsers(exceptPackage: String? = null) {
        for (browserPackage in listOf(packageName, "com.playbridge.geckoview.plugin")) {
            if (browserPackage == exceptPackage) continue
            val intent = Intent(ACTION_BROWSER_CONTROL).apply {
                setPackage(browserPackage)
                putExtra(EXTRA_BROWSER_ACTION, "dismiss")
            }
            if (browserPackage == "com.playbridge.geckoview.plugin") sendPluginCommand(intent) else sendBroadcast(intent)
        }
    }

    private fun stopPlayerForBrowser() {
        sendBroadcast(Intent(ACTION_CONTROL).apply {
            setPackage(packageName)
            putExtra(EXTRA_COMMAND, "stop")
            putExtra(EXTRA_TARGET_PLAYER_ENGINE, activePlayerEngine)
        })
        activePlayerEngine = null
    }

    internal fun setContextPlayerInternal(engine: String? = null) {
        dismissBrowsers()
        activeContext = "player"
        if (engine != null) activePlayerEngine = engine
        broadcastContext()
        FileLogger.d(TAG, "activeContext set to player by activity lifecycle (engine=${activePlayerEngine ?: "unknown"})")
    }

    internal fun setContextBrowserInternal() {
        if (activeContext == "player") stopPlayerForBrowser()
        dismissBrowsers(exceptPackage = packageName)
        activeContext = "browser"
        broadcastContext()
        FileLogger.d(TAG, "activeContext set to browser by activity lifecycle")
    }

    /**
     * Reset to idle, but only if the current context is one the caller owns. This
     * prevents a torn-down activity from clobbering the context of whatever took its
     * place (e.g. browser->player handoff: the browser's onDestroy must not flip the
     * now-playing context back to idle). Pass null to force-reset unconditionally.
     */
    internal fun setContextIdleInternal(
        onlyIfOneOf: Set<String>? = null,
        onlyIfEngine: String? = null,
    ) {
        if (onlyIfOneOf != null && activeContext !in onlyIfOneOf) {
            FileLogger.d(TAG, "idle reset skipped; activeContext=$activeContext not owned by caller")
            return
        }
        if (onlyIfEngine != null && activePlayerEngine != onlyIfEngine) {
            FileLogger.d(
                TAG,
                "idle reset skipped; activePlayerEngine=${activePlayerEngine ?: "none"} not owned by $onlyIfEngine",
            )
            return
        }
        if (activeContext == "player") playbackWebhook.stop()
        activeContext = "idle"
        activePlayerEngine = null
        broadcastContext()
        FileLogger.d(TAG, "activeContext reset to idle by activity lifecycle")
    }

    /**
     * Launches an activity from the background (e.g. when the app is not in the foreground).
     *
     * Strategy:
     * 1. startActivity() — while a phone is connected, [OverlayWindowHelper] keeps a tiny
     *    application-overlay window visible so Android permits the background activity launch.
     * 2. fullScreenIntent notification — belt-and-suspenders fallback for strict OEMs that
     *    ignore the exemption. Android pops this as an overlay over whatever is on screen.
     */
    private fun showScriptPrompt(review: UserScriptReview, decision: CompletableDeferred<Boolean>) {
        publishUserScriptPrompt(review, decision)
        try {
            overlayWindow.show()
            val intent = Intent(applicationContext, MainActivity::class.java).apply {
                action = ACTION_OPEN_SCRIPT_APPROVAL
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT,
                )
            }
            launchActivityFromBackground(intent, getString(R.string.user_script_prompt_notification))
        } catch (e: Exception) {
            FileLogger.w(TAG, "Could not bring script approval forward: ${e.javaClass.simpleName}")
        }
    }

    /**
     * Starts [payload] in the player, as for a `playlist` command. Returns null once
     * launched, else the command error. [watchTogetherItem] marks a Watch Together load;
     * [senderName] is the casting phone's name, for the player's "From <phone>" line.
     */
    private fun launchPlaylist(
        payload: playbridge.PlaylistPayload,
        watchTogetherItem: String? = null,
        senderName: String? = null,
    ): String? {
        val prefs = getSharedPreferences("browser_prefs", Context.MODE_PRIVATE)
        val tvPref = prefs.getString("player_mode", "phone") ?: "phone"

        // Single source of truth for the launch intent (sets PlaylistStore, picks the
        // engine, maps every per-item extra). History replay builds the exact same
        // intent from the stored payload — see PlayerLauncher.
        val playerIntent = try {
            com.playbridge.player.player.PlayerLauncher
                .buildPlayerIntent(this, payload, tvPref)
                .apply {
                    watchTogetherItem?.let { putExtra(EXTRA_WATCH_TOGETHER_ITEM, it) }
                    senderName?.let { putExtra(EXTRA_SENDER_NAME, it) }
                }
        } catch (e: Exception) {
            FileLogger.e(TAG, "Couldn't build the player launch: ${e.javaClass.simpleName}")
            return "invalid_command"
        }
        val previousPlayerEngine = activePlayerEngine
        val targetPlayerEngine = playerIntent
            .getStringExtra(com.playbridge.player.player.PlayerHostActivity.EXTRA_RENDERER)
            ?.takeIf { it == "mpv" || it == "exo" }
            ?: "exo"
        activePlayerEngine = targetPlayerEngine
        activeContext = "player"
        broadcastContext()

        pendingQueueItems.clear() // discard any stale items from a previous session
        val launchReason = "Playing playlist (${payload.items.size} items)"
        return if (!com.playbridge.player.player.PlayerHostActivity.isActive() &&
            previousPlayerEngine == "mpv" &&
            MpvProcess.isRunning(this)
        ) {
            // One-time migration/rollback boundary: a legacy MPV Activity can still own
            // the private process when no permanent host exists yet. Once the host is
            // active, replacement intents go straight to it and it owns renderer swaps.
            launchAfterMpvProcessExit(playerIntent, launchReason)
            null
        } else if (launchActivityFromBackground(playerIntent, launchReason)) {
            null
        } else {
            "unsupported"
        }
    }

    /** Returns false when neither the direct launch nor the full-screen notification could be posted. */
    private fun launchActivityFromBackground(intent: Intent, description: String): Boolean {
        synchronized(contextLock) { activityLaunchesInFlight++ }
        try {
            // Attempt 1: direct startActivity using the visible-overlay BAL exemption.
            try {
                startActivity(intent)
                FileLogger.i(TAG, "startActivity succeeded for: $description")
                return true // startActivity worked — do not also fire the notification, which would
                       // deliver a second intent to the already-running activity via onNewIntent.
            } catch (e: Exception) {
                FileLogger.w(TAG, "startActivity failed, falling back to fullScreenIntent: ${e.message}")
            }

            // Attempt 2: fullScreenIntent notification — only reached if startActivity threw.
            val pendingIntent = PendingIntent.getActivity(
                this,
                intent.component.hashCode(), // unique request code per activity
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val notification = NotificationCompat.Builder(this, CHANNEL_ID_LAUNCH)
                .setContentTitle("PlayBridge")
                .setContentText(description)
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setFullScreenIntent(pendingIntent, true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setAutoCancel(true)
                .build()

            val manager = getSystemService(NotificationManager::class.java)
            return try {
                manager.notify(NOTIFICATION_ID_LAUNCH, notification)
                true
            } catch (e: Exception) {
                FileLogger.e(TAG, "Couldn't launch $description: ${e.javaClass.simpleName}")
                false
            }
        } finally {
            synchronized(contextLock) { activityLaunchesInFlight-- }
        }
    }

    /** Answers [command]'s requestId, if it has one; the result is cached so a retry gets the same answer. */
    private fun completeCommand(command: WebSocketServer.RoutedCommand, ok: Boolean, error: String? = null) {
        val requestId = command.requestId ?: return
        val result = createCommandResultJson(requestId, ok, error)
        pendingCommandIds.remove(requestId)
        synchronized(commandResultCache) { commandResultCache[requestId] = result }
        scope.launch { webSocketServer?.sendTo(command.connectionId, result) }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "PlayBridge Server",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Shows when PlayBridge server is running"
            }

            // High-priority channel used when launching activities from background
            val launchChannel = NotificationChannel(
                CHANNEL_ID_LAUNCH,
                "PlayBridge Commands",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Used to bring PlayBridge to foreground when a command is received"
            }

            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
            manager.createNotificationChannel(launchChannel)
        }
    }

    private fun createNotification(status: String = "Starting..."): Notification {
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("PlayBridge")
            .setContentText(status)
            .setSmallIcon(android.R.drawable.ic_menu_share)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .build()
    }

    private fun updateNotification(state: WebSocketServer.ConnectionState) {
        val status = when (state) {
            is WebSocketServer.ConnectionState.Stopped -> "Stopped"
            is WebSocketServer.ConnectionState.Starting -> "Starting..."
            is WebSocketServer.ConnectionState.Running -> "Waiting for connection on port ${state.port}"
            is WebSocketServer.ConnectionState.Connected -> "Phone connected"
            is WebSocketServer.ConnectionState.Error -> "Error: ${state.message}"
        }

        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, createNotification(status))
    }

    private fun getLocalIpAddress(context: android.content.Context): String? {
        val prefs = context.getSharedPreferences("browser_prefs", android.content.Context.MODE_PRIVATE)
        val preferredIp = prefs.getString("preferred_ip", "auto")
        val allIps = mutableListOf<String>()
        var backupIp: String? = null

        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces.hasMoreElements()) {
                val networkInterface = interfaces.nextElement()
                if (networkInterface.isLoopback || !networkInterface.isUp) continue

                val addresses = networkInterface.inetAddresses
                while (addresses.hasMoreElements()) {
                    val address = addresses.nextElement()
                    if (address is Inet4Address && !address.isLoopbackAddress) {
                        val hostAddress = address.hostAddress
                        if (hostAddress != null) {
                            allIps.add(hostAddress)
                            if (hostAddress.startsWith("192.168.")) {
                                backupIp = hostAddress // Prefer 192.168 if auto
                            } else if (backupIp == null) {
                                backupIp = hostAddress
                            }
                        }
                    }
                }
            }
        } catch (e: Exception) {
            FileLogger.e(TAG, "Failed to get IP address", e)
        }

        return if (preferredIp != null && preferredIp != "auto" && preferredIp.isNotEmpty()) {
            preferredIp
        } else {
            backupIp
        }
    }

    private fun isGeckoApkInstalled(): Boolean {
        return try {
            packageManager.getPackageInfo("com.playbridge.geckoview.plugin", 0)
            true
        } catch (e: android.content.pm.PackageManager.NameNotFoundException) {
            false
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        // Drop the static reference so the dead service (cancelled scope, stopped server)
        // stops receiving routed calls and doesn't leak as a retained Context. Identity
        // check: a replacement instance may already have registered itself in onCreate.
        if (_staticInstance === this) _staticInstance = null
        mainHandler.removeCallbacks(volumeChanged)
        contentResolver.unregisterContentObserver(volumeObserver)
        try { unregisterReceiver(volumeReceiver) } catch (_: Exception) {}
        try { unregisterReceiver(capabilityPackageReceiver) } catch (_: Exception) {}
        try { unregisterReceiver(externalBrowserContextReceiver) } catch (_: Exception) {}
        try { unregisterReceiver(browserVideoStatusReceiver) } catch (_: Exception) {}
        try { unregisterReceiver(contextIdleReceiver) } catch (_: Exception) {}
        try { unregisterReceiver(playerProcessEventReceiver) } catch (_: Exception) {}
        pendingPlayerLaunchAfterMpvExit?.let(mainHandler::removeCallbacks)
        pendingPlayerLaunchAfterMpvExit = null
        if (registrationListener != null) {
            try {
                nsdManager.unregisterService(registrationListener)
            } catch (e: IllegalArgumentException) {
                // Ignore if service is not registered
            }
            registrationListener = null
        }
        playbackWebhook.stop()
        synchronized(pendingWebhooks) { pendingWebhooks.clear() }
        webhookTransport.close()
        denyPendingUserScript()
        clearUserScriptPrompt()
        webSocketServer?.stop()
        if (::screenMirrorController.isInitialized) screenMirrorController.destroy()
        if (_screenMirrorController === screenMirrorController) _screenMirrorController = null
        webSocketServer = null
        // Remove overlay window if still visible
        overlayWindow.hide()
        // Cancel scope after stopping server
        scope.cancel()
        super.onDestroy()
    }

    private fun logDebugLong(tag: String, message: String) {
        val maxLogSize = 2000
        var i = 0
        while (i < message.length) {
            val end = minOf(i + maxLogSize, message.length)
            Log.d(tag, message.substring(i, end))
            i += maxLogSize
        }
    }

    companion object {
        @Volatile private var _screenMirrorController: ScreenMirrorReceiverController? = null

        /**
         * The protocol's context enum is idle/player/browser/screen_mirror. "browser_external"
         * (the GeckoView plugin) is an internal routing value; senders must see "browser", or
         * they show "Nothing playing" and hide the browser remote.
         */
        internal fun wireContext(context: String): String =
            if (context == "browser_external") "browser" else context

        /**
         * The active engine reported on context frames. Matches descriptor IDs in TvCapabilities:
         * player "exo"/"mpv", browser "webview"/"gecko". Omitted (null) for idle/screen_mirror
         * or when genuinely unknown (never guess).
         */
        internal fun wireEngine(context: String, playerEngine: String? = null): String? = when (context) {
            "player" -> playerEngine?.takeIf { it == "exo" || it == "mpv" }
            "browser" -> "webview"
            "browser_external" -> "gecko"
            else -> null
        }

        const val ACTION_PLAY = "com.playbridge.player.ACTION_PLAY"
        const val ACTION_BROWSER = "com.playbridge.player.ACTION_BROWSER"
        const val ACTION_CONTROL = "com.playbridge.player.ACTION_CONTROL"
        const val ACTION_REMOTE = "com.playbridge.player.ACTION_REMOTE"
        const val ACTION_MOUSE = "com.playbridge.player.ACTION_MOUSE"
        const val EXTRA_URL = "url"
        const val EXTRA_TITLE = "title"
        const val EXTRA_CONTENT_TYPE = "content_type"
        const val EXTRA_DETECTED_BY = "detected_by"
        const val EXTRA_SUBTITLES = "subtitles"
        const val EXTRA_HEADERS = "headers"
        const val EXTRA_COMMAND = "command"
        const val EXTRA_SUBTITLE_RESOURCE = "subtitle_resource"
        const val EXTRA_SUBTITLE_REQUEST_ID = "subtitle_request_id"
        const val EXTRA_SUBTITLE_CONNECTION_ID = "subtitle_connection_id"
        /** In-process only: this command came from a paired phone, so the player confirms it on screen. */
        const val EXTRA_FROM_PHONE = "from_phone"
        /** The phone's name for [EXTRA_FROM_PHONE] commands and for the cast that started playback; absent when unknown. */
        const val EXTRA_SENDER_NAME = "sender_name"

        fun screenMirrorController(): ScreenMirrorReceiverController? = _screenMirrorController
        const val EXTRA_REMOTE_KEY = "remote_key"
        const val EXTRA_MOUSE_EVENT = "mouse_event"
        const val EXTRA_MOUSE_DX = "mouse_dx"
        const val EXTRA_MOUSE_DY = "mouse_dy"
        const val ACTION_BROWSER_CONTROL = "com.playbridge.player.ACTION_BROWSER_CONTROL"
        const val EXTRA_BROWSER_ACTION = "browser_action"
        // Live UA update to whichever browser (internal WebView or GeckoView plugin) is open.
        const val ACTION_USER_AGENT_CHANGED = "com.playbridge.player.ACTION_USER_AGENT_CHANGED"
        const val EXTRA_USER_AGENT_VALUE = "extra_user_agent_value"
        const val EXTRA_PLAYLIST = "playlist"
        const val EXTRA_IS_PLAYLIST = "is_playlist"
        const val EXTRA_PLAYLIST_INDEX = "playlist_index"
        const val EXTRA_PREFERRED_AUDIO_LANG = "preferred_audio_lang"
        const val EXTRA_PREFERRED_SUBTITLE_LANG = "preferred_subtitle_lang"
        const val EXTRA_EXTERNAL_SUBTITLE_URL = "external_subtitle_url"
        const val EXTRA_MAX_BITRATE_CAP_MBPS = "max_bitrate_cap_mbps" // Double: max ABR bitrate cap for ExoPlayer
        const val EXTRA_PREPLAY = "preplay"
        const val EXTRA_SKIP_PREPLAY = "skip_preplay"
        const val ACTION_QUEUE_ADD = "com.playbridge.player.ACTION_QUEUE_ADD"
        const val ACTION_PLAYLIST_JUMP = "com.playbridge.player.ACTION_PLAYLIST_JUMP"
        const val ACTION_QUEUE_MUTATE = "com.playbridge.player.ACTION_QUEUE_MUTATE"
        // Asks the running player to re-broadcast its now-playing snapshot
        // (playlist/tracks/status) — used to re-sync a freshly (re)connected phone.
        const val ACTION_RESYNC = "com.playbridge.player.ACTION_RESYNC"
        // Sent to MainActivity (via startActivity) to navigate to the PairingScreen.
        // Fired whenever a new device starts a connection attempt while the app is backgrounded.
        const val ACTION_OPEN_PAIRING = "com.playbridge.player.ACTION_OPEN_PAIRING"
        // Brings MainActivity forward so the TV owner can approve a phone-pushed script.
        const val ACTION_OPEN_SCRIPT_APPROVAL = "com.playbridge.player.ACTION_OPEN_SCRIPT_APPROVAL"
        const val ACTION_CONTEXT_BROWSER_EXTERNAL = "com.playbridge.player.ACTION_CONTEXT_BROWSER_EXTERNAL"

        // Signature-protected periodic video feedback from the Gecko plugin.
        const val ACTION_BROWSER_VIDEO_STATUS = "com.playbridge.player.ACTION_BROWSER_VIDEO_STATUS"
        const val EXTRA_BROWSER_VIDEO_STATUS_JSON = "status_json"
        private const val MAX_BROWSER_VIDEO_STATUS_BYTES = 4 * 1024

        // Sent by the Gecko plugin on close, so ServerService can reset its context to idle.
        const val ACTION_CONTEXT_IDLE = "com.playbridge.player.ACTION_CONTEXT_IDLE"
        const val ACTION_PLAYER_PROCESS_EVENT = "com.playbridge.player.ACTION_PLAYER_PROCESS_EVENT"
        const val EXTRA_PLAYER_PROCESS_EVENT = "player_process_event"
        const val EXTRA_PLAYER_STATUS_JSON = "player_status_json"
        const val EXTRA_PLAYER_LAUNCH_INTENT = "player_launch_intent"
        const val EXTRA_TARGET_PLAYER_ENGINE = "target_player_engine"
        private const val PLAYER_PROCESS_EVENT_STATUS = "status"
        private const val PLAYER_PROCESS_EVENT_CONTEXT_PLAYER = "context_player"
        private const val PLAYER_PROCESS_EVENT_CONTEXT_BROWSER = "context_browser"
        private const val PLAYER_PROCESS_EVENT_CONTEXT_IDLE = "context_idle"
        private const val PLAYER_PROCESS_EVENT_LAUNCH_PLAYER = "launch_player"
        const val EXTRA_QUEUE_ITEM_URL = "queue_item_url"
        const val EXTRA_QUEUE_ITEM_TITLE = "queue_item_title"
        const val EXTRA_QUEUE_ITEM_CONTENT_TYPE = "queue_item_content_type"
        const val EXTRA_QUEUE_ITEM_DETECTED_BY = "queue_item_detected_by"
        const val EXTRA_PLAYLIST_JUMP_INDEX = "playlist_jump_index"
        const val EXTRA_CONTENT_PAYLOAD = "content_payload"
        const val EXTRA_VISUAL_METADATA = "visual_metadata"
        const val EXTRA_START_POSITION = "extra_start_position"

        // Static flow for UI to observe connection state
        private val _connectionState = MutableStateFlow<WebSocketServer.ConnectionState>(WebSocketServer.ConnectionState.Stopped)
        val connectionState: StateFlow<WebSocketServer.ConnectionState> = _connectionState.asStateFlow()

        // Static flow for UI to observe connected client count
        private val _connectedClientCount = MutableStateFlow(0)
        val connectedClientCount: StateFlow<Int> = _connectedClientCount.asStateFlow()

        // Static flow exposing a pending pairing request so MainActivity can show Allow/Deny UI.
        private val _pendingPairingRequest = MutableStateFlow<WebSocketServer.PairingRequest?>(null)
        val pendingPairingRequest: StateFlow<WebSocketServer.PairingRequest?> = _pendingPairingRequest.asStateFlow()

        data class PairingCompletion(val deviceUUID: String, val approved: Boolean)

        private val _pairingCompletions = MutableSharedFlow<PairingCompletion>(extraBufferCapacity = 1)
        val pairingCompletions: SharedFlow<PairingCompletion> = _pairingCompletions.asSharedFlow()

        fun denyPairing() { _staticInstance?.webSocketServer?.denyPairing() }

        private val _pendingUserScriptReview = MutableStateFlow<UserScriptReview?>(null)
        val pendingUserScriptReview: StateFlow<UserScriptReview?> = _pendingUserScriptReview.asStateFlow()
        private var pendingUserScriptDecision: CompletableDeferred<Boolean>? = null

        fun approvePendingUserScript() {
            pendingUserScriptDecision?.complete(true)
        }

        fun denyPendingUserScript() {
            pendingUserScriptDecision?.complete(false)
        }

        internal fun publishUserScriptPrompt(review: UserScriptReview, decision: CompletableDeferred<Boolean>) {
            pendingUserScriptDecision = decision
            _pendingUserScriptReview.value = review
        }

        internal fun clearUserScriptPrompt() {
            _pendingUserScriptReview.value = null
            pendingUserScriptDecision = null
        }

        fun start(context: Context) {
            val intent = Intent(context, ServerService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ServerService::class.java))
        }

        /** Strip credentials before the playlist can enter an Intent or history. */
        fun preparePlaybackWebhook(payload: playbridge.PlaylistPayload, requestId: Long): playbridge.PlaylistPayload {
            if (payload.items.isNotEmpty()) {
                _staticInstance?.let { service ->
                    synchronized(service.pendingWebhooks) {
                        service.pendingWebhooks[requestId] = payload.progress_webhook
                    }
                }
            }
            return payload.copy(progress_webhook = null)
        }

        /** Activate only once the host accepts a nonempty, current playback request. */
        fun activatePlaybackWebhook(requestId: Long?) {
            _staticInstance?.let { service ->
                val webhook = synchronized(service.pendingWebhooks) {
                    val value = service.pendingWebhooks.remove(requestId)
                    service.pendingWebhooks.keys.removeAll { requestId == null || it < requestId }
                    value
                }
                if (!service.playbackWebhook.configure(webhook)) {
                    service.scope.launch {
                        service.webSocketServer?.broadcastStatus("{\"type\":\"error\",\"message\":\"Invalid progress webhook configuration\"}")
                    }
                }
            }
        }

        internal fun isRunning(): Boolean = _staticInstance != null

        internal fun recoverExternalBrowserContextFromPlugin() {
            _staticInstance?.recoverExternalBrowserContextInternal()
        }

        internal fun receiveExternalBrowserVideoStatus(json: String) {
            _staticInstance?.receiveExternalBrowserVideoStatusInternal(json)
        }

        internal fun receiveExternalBrowserClosed() {
            _staticInstance?.setContextIdleInternal(setOf("browser", "browser_external"))
        }

        fun broadcastPlaylistStatus(statusJson: String) {
            _staticInstance?.broadcastPlaylistStatusInternal(statusJson)
        }

        fun broadcastPlaylistStatus(context: Context, statusJson: String) {
            val instance = _staticInstance
            if (instance != null) {
                instance.broadcastPlaylistStatusInternal(statusJson)
            } else {
                sendPlayerProcessEvent(context, PLAYER_PROCESS_EVENT_STATUS, statusJson = statusJson)
            }
        }

        /**
         * Broadcast playback status (state/position/duration/title) to the phone
         * from a player activity. Reuses the generic JSON forwarder.
         */
        const val EXTRA_WATCH_TOGETHER_ITEM = "extra_watch_together_item"

        /** Plays a Watch Together video; false when the server isn't running or refused it. */
        fun playForWatchTogether(payload: playbridge.PlaylistPayload, item: String): Boolean {
            val instance = _staticInstance ?: return false
            return instance.launchPlaylist(payload, watchTogetherItem = item) == null
        }

        fun broadcastStatus(statusJson: String) {
            _staticInstance?.broadcastPlaylistStatusInternal(statusJson)
        }

        fun broadcastStatus(context: Context, statusJson: String) {
            val instance = _staticInstance
            if (instance != null) {
                instance.broadcastPlaylistStatusInternal(statusJson)
            } else {
                sendPlayerProcessEvent(context, PLAYER_PROCESS_EVENT_STATUS, statusJson = statusJson)
            }
        }

        /**
         * Mark activeContext as "player" when the player starts.
         * Called from PlayerHostActivity so that videos launched directly from the TV
         * (history/favourites screen) are treated the same as phone-cast videos — the
         * request_pairing context guard will block the PairingScreen while they're playing.
         */
        fun notifyContextPlayer() {
            _staticInstance?.setContextPlayerInternal()
        }

        fun notifyContextPlayer(context: Context, engine: String) {
            val instance = _staticInstance
            if (instance != null) {
                instance.setContextPlayerInternal(engine)
            } else {
                sendPlayerProcessEvent(
                    context,
                    PLAYER_PROCESS_EVENT_CONTEXT_PLAYER,
                    engine = engine,
                )
            }
        }

        /** Mark activeContext as "browser" — called from the internal WebView's onResume. */
        fun notifyContextBrowser() {
            _staticInstance?.setContextBrowserInternal()
        }

        fun notifyContextBrowser(context: Context) {
            val instance = _staticInstance
            if (instance != null) {
                instance.setContextBrowserInternal()
            } else {
                sendPlayerProcessEvent(context, PLAYER_PROCESS_EVENT_CONTEXT_BROWSER)
            }
        }

        /**
         * Reset activeContext to "idle" from a player or browser activity when it finishes.
         * Called from PlayerHostActivity and (via broadcast) from the TV browser app.
         * Without this, the context guard in the request_pairing handler would permanently block
         * the PairingScreen after the first playback session ends.
         */
        fun notifyContextIdle() {
            // Player-side callers (PlayerHostActivity/PrePlay teardown): only clear if a
            // player still owns the context, so a browser opened afterwards survives.
            _staticInstance?.setContextIdleInternal(setOf("player"))
        }

        fun notifyContextIdle(context: Context, engine: String) {
            val instance = _staticInstance
            if (instance != null) {
                instance.setContextIdleInternal(setOf("player"), onlyIfEngine = engine)
            } else {
                sendPlayerProcessEvent(
                    context,
                    PLAYER_PROCESS_EVENT_CONTEXT_IDLE,
                    engine = engine,
                )
            }
        }

        fun launchPlayerFromPrivateProcess(context: Context, intent: Intent) {
            val instance = _staticInstance
            if (instance != null) {
                instance.setContextPlayerInternal(intent.getStringExtra(
                    com.playbridge.player.player.PlayerHostActivity.EXTRA_RENDERER,
                ))
                instance.launchActivityFromBackground(intent, "Launching replacement player")
            } else {
                sendPlayerProcessEvent(
                    context,
                    PLAYER_PROCESS_EVENT_LAUNCH_PLAYER,
                    playerLaunchIntent = intent,
                )
            }
        }

        private fun sendPlayerProcessEvent(
            context: Context,
            event: String,
            statusJson: String? = null,
            engine: String? = null,
            playerLaunchIntent: Intent? = null,
        ) {
            context.applicationContext.sendBroadcast(
                Intent(ACTION_PLAYER_PROCESS_EVENT).apply {
                    setPackage(context.packageName)
                    putExtra(EXTRA_PLAYER_PROCESS_EVENT, event)
                    statusJson?.let { putExtra(EXTRA_PLAYER_STATUS_JSON, it) }
                    engine?.let { putExtra(EXTRA_TARGET_PLAYER_ENGINE, it) }
                    playerLaunchIntent?.let { putExtra(EXTRA_PLAYER_LAUNCH_INTENT, it) }
                },
            )
        }

        @Volatile
        private var _staticInstance: ServerService? = null

        /**
         * Items buffered here when queue_add arrives before the player's receiver is registered.
         * The player drains this after registering, and on each ACTION_QUEUE_ADD broadcast.
         */
        val pendingQueueItems = java.util.concurrent.ConcurrentLinkedQueue<playbridge.PlayPayload>()

        data class PendingQueueCommand(
            val connectionId: Long,
            val requestId: String?,
            val message: IncomingMessage,
            /** The phone's name when known, for the player's confirmation of a queue change. */
            val senderName: String? = null,
        )

        val pendingQueueCommands = java.util.concurrent.ConcurrentLinkedQueue<PendingQueueCommand>()

        /** Complete a late subtitle request after the TV has actually loaded the sidecar. */
        fun completeLateSubtitleCommand(
            connectionId: Long,
            requestId: String?,
            ok: Boolean,
            error: String? = null,
        ) {
            if (requestId.isNullOrBlank()) return
            val result = org.json.JSONObject().apply {
                put("type", "command_result")
                put("requestId", requestId)
                put("ok", ok)
                error?.let { put("error", it) }
            }.toString()
            _staticInstance?.let { service ->
                service.pendingCommandIds.remove(requestId)
                synchronized(service.commandResultCache) {
                    service.commandResultCache[requestId] = result
                }
                service.scope.launch { service.webSocketServer?.sendTo(connectionId, result) }
            }
        }

        fun drainPendingQueueCommands(): List<PendingQueueCommand> {
            val commands = mutableListOf<PendingQueueCommand>()
            while (true) commands.add(pendingQueueCommands.poll() ?: break)
            return commands
        }

        fun completeQueueCommand(
            command: PendingQueueCommand,
            ok: Boolean,
            error: String?,
            playbackId: String?,
            queueRevision: Long,
            playlistStatusJson: String? = null,
        ) {
            val requestId = command.requestId
            if (requestId == null) {
                playlistStatusJson?.let { status ->
                    _staticInstance?.let { service ->
                        service.broadcastPlaylistStatusInternal(status)
                    }
                }
                return
            }
            val result = org.json.JSONObject().apply {
                put("type", "command_result")
                put("requestId", requestId)
                put("ok", ok)
                error?.let { put("error", it) }
                playbackId?.let { put("playbackId", it) }
                put("queueRevision", queueRevision)
            }.toString()
            _staticInstance?.let { service ->
                service.pendingCommandIds.remove(requestId)
                synchronized(service.commandResultCache) {
                    service.commandResultCache[requestId] = result
                }
                service.scope.launch {
                    service.webSocketServer?.sendTo(command.connectionId, result)
                    playlistStatusJson?.let { service.broadcastPlaylistStatusInternal(it) }
                }
            }
        }

        /**
         * Atomically drain and return all pending queue items.
         */
        fun drainPendingQueueItems(): List<playbridge.PlayPayload> {
            val items = mutableListOf<playbridge.PlayPayload>()
            while (true) items.add(pendingQueueItems.poll() ?: break)
            return items
        }

        fun drainPendingQueueItems(context: Context): List<playbridge.PlayPayload> {
            if (_staticInstance != null) return drainPendingQueueItems()
            return PlayerProcessBridgeProvider.drainPendingQueue(context)
        }
    }
}
