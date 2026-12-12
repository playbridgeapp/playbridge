package com.playbridge.sender.browser

import android.content.Context
import android.content.Intent
import com.playbridge.sender.cast.CastSessionManager
import com.playbridge.sender.cast.MediaItem
import com.playbridge.sender.cast.PlaybackState
import com.playbridge.sender.cast.SubtitleRef
import com.playbridge.sender.cast.proxy.StreamRouteMode
import com.playbridge.sender.cast.proxy.StreamRouteService
import com.playbridge.sender.connection.ConnectionViewModel
import com.playbridge.sender.connection.WebSocketClient
import com.playbridge.sender.player.PagePlayerSession
import com.playbridge.sender.player.PlayerActivity
import com.playbridge.sender.player.PlayerLaunchOrigin
import com.playbridge.sender.together.PartyMediaSupport
import com.playbridge.sender.together.PhoneTogether
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.first
import org.json.JSONArray
import org.json.JSONObject

/** Destination selection and phone playback use the same native destination state. */
class PagePlaybackCoordinator(
    private val context: Context,
    private val connection: ConnectionViewModel,
    private val linked: LinkedPageCastCoordinator,
    private val scope: CoroutineScope,
) {
    var onWebsiteConsent: (suspend (JSONObject, String) -> Boolean)? = null

    private var active: LinkedPageCastOpenRequest? = null
    private var externalProgress: Job? = null
    /** Proxy leases for the active session's media; released when the session ends. */
    private var pageMediaLeases: PageMediaLeases? = null
    private var createdAtMillis = 0L
    private var lastActivityAtMillis = 0L

    private fun activePartyRawId(): String? =
        (PhoneTogether.state.value as? PhoneTogether.State.InParty)
            ?.party
            ?.takeIf { PhoneTogether.isPartySelected() }
            ?.let { "watch_party:${it.roomId}" }

    suspend fun destination(origin: String? = null): JSONObject {
        val partyRawId = activePartyRawId()
        if (partyRawId != null) {
            val normalized = origin?.let(PageCastConsentStore::normalizeOrigin)
            return pagePlaybackDestination(
                rawId = partyRawId,
                rawName = "Watch party",
                kind = "external",
                connected = true,
                origin = normalized,
                consented = normalized != null && PageCastConsentStore.isApproved(context, normalized),
                installSecret = PageDestinationPrivacy.installSecret(context),
            )
        }
        val route = connection.route.value
        val device = if (route is CastSessionManager.Route.External) connection.activeExternalDevice.value
            else connection.tvDevice.first()
        val local = route is CastSessionManager.Route.ThisDevice
        val connected = when (route) {
            is CastSessionManager.Route.ThisDevice -> true
            is CastSessionManager.Route.NativeTv -> connection.connectionState.value is WebSocketClient.ConnectionState.Connected
            is CastSessionManager.Route.External -> connection.castSessionState.value.isReadyForPlayback
        }
        val rawId = if (local) PageDestinationPrivacy.THIS_DEVICE else device?.endpointKey?.toString() ?: PageDestinationPrivacy.UNAVAILABLE
        val rawName = if (local) "This device" else device?.name ?: "TV"
        val kind = if (local) "local" else if (route is CastSessionManager.Route.NativeTv) "native" else "external"
        val normalized = origin?.let(PageCastConsentStore::normalizeOrigin)
        return pagePlaybackDestination(
            rawId = rawId,
            rawName = rawName,
            kind = kind,
            connected = connected,
            origin = normalized,
            consented = normalized != null && PageCastConsentStore.isApproved(context, normalized),
            installSecret = PageDestinationPrivacy.installSecret(context),
        )
    }

    /** A selected non-local route with a live transport. Websites must not disconnect it. */
    private fun liveReceiverConnected(): Boolean {
        if (PhoneTogether.isPartySelected()) return true
        return when (connection.route.value) {
            is CastSessionManager.Route.ThisDevice -> false
            is CastSessionManager.Route.NativeTv ->
                connection.connectionState.value is WebSocketClient.ConnectionState.Connected
            is CastSessionManager.Route.External -> connection.castSessionState.value.isReadyForPlayback
        }
    }

    fun handle(message: JSONObject): Boolean {
        val type = message.optString("type")
        if (type in setOf("linked_destination", "linked_choose_destination")) {
            scope.launch {
                val tab = message.optInt("tabId", -1)
                val generation = message.optLong("navigationGeneration", -1)
                if (!Components.isCurrentPageNavigation(tab, generation)) { reply(message, "session_ended"); return@launch }
                val origin = PageCastConsentStore.normalizeOrigin(message.optString("origin"))
                if (type == "linked_choose_destination") {
                    val payload = message.optJSONObject("payload") ?: JSONObject()
                    val hasDestinationId = payload.has("destinationId") && !payload.isNull("destinationId")
                    val destinationId = payload.opt("destinationId") as? String
                    val gesture = pageDestinationGesture(
                        hasDestinationId,
                        destinationId,
                        jsonBooleanOrNull(if (message.has("userActivation")) message.opt("userActivation") else null),
                        liveReceiverConnected(),
                    )
                    when (gesture) {
                        PageDestinationGesture.REJECT_GESTURE -> {
                            reply(message, "user_gesture_required"); return@launch
                        }
                        PageDestinationGesture.REJECT_INVALID -> {
                            reply(message, "invalid_request"); return@launch
                        }
                        else -> Unit
                    }
                    if (origin == null) { reply(message, "not_allowed"); return@launch }
                    val requestId = message.optString("bridgeRequestId")
                    if (linked.isOpenCancelled(requestId)) { reply(message, "session_ended"); return@launch }
                    if (pageDestinationNeedsConsent(gesture, PageCastConsentStore.isApproved(context, origin))) {
                        val allowed = onWebsiteConsent?.invoke(message, origin) == true
                        if (!Components.isCurrentPageNavigation(tab, generation) || linked.isOpenCancelled(requestId)) {
                            reply(message, "session_ended"); return@launch
                        }
                        if (!allowed) { reply(message, "not_allowed"); return@launch }
                        PageCastConsentStore.approve(context, origin)
                    }
                    // Re-read the live route after consent; a receiver may have connected while prompting.
                    if (hasDestinationId && !liveReceiverConnected()) connection.selectThisDevice()
                    else Components.playbackDevicePicker.request()
                }
                val value = destination(origin)
                if (Components.isCurrentPageNavigation(tab, generation) &&
                    !linked.isOpenCancelled(message.optString("bridgeRequestId"))) reply(message, destination = value)
                else reply(message, "session_ended")
            }
            return true
        }
        val session = active ?: return false
        if (message.optString("sessionId") != session.sessionId) return false
        if (message.optString("origin") != session.origin || message.optInt("tabId", -1) != session.tabId ||
            message.optLong("navigationGeneration", -1) != session.navigationGeneration) {
            reply(message, "session_ended"); return true
        }
        if (!PageCastConsentStore.isApproved(context, session.origin)) {
            reply(message, "not_allowed")
            end("permission_reset")
            return true
        }
        lastActivityAtMillis = System.currentTimeMillis()
        when (type) {
            "linked_ping" -> { PagePlayerSession.ready(session.sessionId); reply(message) }
            "linked_unlink" -> { reply(message); end("unlinked") }
            "linked_supply" -> scope.launch {
                if (externalProgress != null) { reply(message, "unsupported_operation"); return@launch }
                val payload = message.optJSONObject("payload") ?: JSONObject()
                val origins = approvedItemOrigins(message, session) ?: return@launch
                if (active !== session) { reply(message, "session_ended"); return@launch }
                val array = payload.optJSONArray("items") ?: JSONArray()
                val parsed = if (array.length() == 0 && payload.optBoolean("endOfList")) emptyList()
                    else LinkedPageCastCoordinator.parseItems(array, origins)
                val leases = pageMediaLeases
                val items = if (parsed == null || leases == null) null else routeOrNull {
                    parsed.map { PageMediaProxy.route(it, PageMediaProxy.LOCAL_HOST, leases) }
                }
                if (active !== session) { reply(message, "session_ended"); return@launch }
                if (parsed == null) {
                    reply(message, "invalid_request", detail = LinkedPageCastCoordinator.itemsRejectionReason(array))
                } else if (items == null || !PagePlayerSession.supply(session.sessionId, payload.optString("requestId"), items,
                        payload.optBoolean("endOfList"))) reply(message, "stale_request") else reply(message)
            }
            "linked_replace", "linked_append" -> scope.launch {
                // External receivers play one item; only This device keeps a queue here.
                if (externalProgress != null) { reply(message, "unsupported_operation"); return@launch }
                val payload = message.optJSONObject("payload") ?: JSONObject()
                val replacing = type == "linked_replace"
                val origins = approvedItemOrigins(message, session) ?: return@launch
                if (active !== session) { reply(message, "session_ended"); return@launch }
                val array = payload.optJSONArray("items")
                val parsed = LinkedPageCastCoordinator.parseItems(array, origins)
                if (parsed == null) {
                    reply(message, "invalid_request", detail = LinkedPageCastCoordinator.itemsRejectionReason(array))
                    return@launch
                }
                val startIndex = if (replacing) payload.optInt("startIndex", 0) else 0
                if (replacing && startIndex !in parsed.indices) {
                    reply(message, "invalid_request", detail = "startIndex is outside items"); return@launch
                }
                // A replace gets its own leases so the old queue's proxy routes can be released after the swap.
                val leases = if (replacing) PageMediaLeases() else pageMediaLeases
                val routed = if (leases == null) null else routeOrNull {
                    parsed.map { PageMediaProxy.route(it, PageMediaProxy.LOCAL_HOST, leases) }
                }
                if (active !== session) { if (replacing) leases?.close(); reply(message, "session_ended"); return@launch }
                if (routed == null) {
                    if (replacing) leases?.close()
                    reply(message, "playback_failed"); return@launch
                }
                val result = if (replacing) PagePlayerSession.replace(session.sessionId, routed, startIndex)
                    else PagePlayerSession.append(session.sessionId, routed)
                if (replacing) {
                    if (result == PagePlayerSession.EditResult.OK) {
                        val old = pageMediaLeases; pageMediaLeases = leases; old?.close()
                    } else leases?.close()
                }
                replyEdit(message, result, if (replacing) "startIndex is outside items" else "item id is already in the session")
            }
            "linked_jump" -> {
                val index = message.optJSONObject("payload")?.optInt("index", -1) ?: -1
                if (externalProgress != null) reply(message, "unsupported_operation")
                else replyEdit(message, PagePlayerSession.jump(session.sessionId, index), "index is outside items")
            }
            else -> reply(message, "unsupported_operation")
        }
        return true
    }

    /**
     * The private origins an edit's items need, or null after replying with why the edit cannot
     * go ahead. Edits cannot ask the user, so every origin must already be approved.
     */
    private suspend fun approvedItemOrigins(message: JSONObject, session: LinkedPageCastOpenRequest): Set<String>? {
        val origins = linked.messageRequestedPrivateOrigins(message)
        if (origins == null) {
            reply(message, "invalid_request", detail = LinkedPageCastCoordinator.PRIVATE_ORIGINS_RULE); return null
        }
        if (!PageCastConsentStore.isApproved(context, session.origin)) { reply(message, "not_allowed"); return null }
        val unapproved = PageCastConsentStore.unapprovedPrivateOrigins(context, session.origin, origins)
        if (unapproved.isNotEmpty()) {
            val declared = message.optJSONObject("payload")
                ?.let(LinkedPageCastCoordinator::parseRequestedPrivateOrigins).orEmpty()
            val (error, detail) = LinkedPageCastCoordinator.unapprovedPrivateOriginRejection(declared, unapproved)
            reply(message, error, detail = detail)
            return null
        }
        return origins
    }

    private fun replyEdit(message: JSONObject, result: PagePlayerSession.EditResult, invalidDetail: String) = when (result) {
        PagePlayerSession.EditResult.OK -> reply(message)
        PagePlayerSession.EditResult.NO_SESSION -> reply(message, "session_ended")
        PagePlayerSession.EditResult.INVALID -> reply(message, "invalid_request", detail = invalidDetail)
        PagePlayerSession.EditResult.LIMIT -> reply(message, "resource_limit", detail = "session exceeds 200 items")
    }

    suspend fun open(request: LinkedPageCastOpenRequest) {
        val destination = destination(request.origin)
        if (!Components.isCurrentPageNavigation(request.tabId, request.navigationGeneration) ||
            linked.isOpenCancelled(request.bridgeRequestId)) { reject(request, "session_ended"); return }
        if (!PageCastConsentStore.isApproved(context, request.origin)) { reject(request, "not_allowed"); return }
        if (!pageDestinationMatches(request)) { reject(request, "receiver_changed"); return }
        if (!destination.optBoolean("connected")) { reject(request, "connect_failed"); return }
        if (PhoneTogether.isPartySelected()) {
            end("superseded")
            linked.openParty(request)
            return
        }
        end("superseded")
        linked.supersedeIfActive()
        active = request
        createdAtMillis = System.currentTimeMillis(); lastActivityAtMillis = createdAtMillis
        val leases = PageMediaLeases()
        if (destination.optString("kind") == "local") {
            val items = routeOrNull {
                request.items.map { PageMediaProxy.route(it, PageMediaProxy.LOCAL_HOST, leases) }
            }
            if (!adoptLeases(request, leases, items != null)) return
            val item = items!![request.startIndex]
            PagePlayerSession.open(request.copy(items = items)) { name, detail -> if (active === request) event(name, detail) }
            val intent = Intent(context, PlayerActivity.activityClass(request.initialOrientation))
                .putExtra(PlayerActivity.EXTRA_URL, item.payload.url)
                .putExtra(PlayerActivity.EXTRA_TITLE, item.payload.title)
                .putExtra(PlayerActivity.EXTRA_CONTENT_TYPE, item.payload.content_type)
                .putExtra(PlayerActivity.EXTRA_HEADERS, JSONObject(item.payload.headers).toString())
                .putExtra(PlayerActivity.EXTRA_PAGE_SESSION_ID, request.sessionId)
                .putExtra(PlayerActivity.EXTRA_INITIAL_ORIENTATION, request.initialOrientation?.wireValue)
                .putExtra(PlayerActivity.EXTRA_POSTER_URL, item.payload.visual_metadata?.let { it.backdrop_url ?: it.poster_url })
            try { context.startActivity(intent, PlayerLaunchOrigin.openOptions(context, null)); replyRequest(request) }
            catch (_: Exception) { reject(request, "playback_failed"); end("playback_failed") }
        } else {
            if (request.items.size > 1) { reject(request, "unsupported_queue"); end("unsupported_queue"); return }
            // Credentialed sidecars require the native PlayBridge/local path.
            if (request.items[request.startIndex].payload.subtitle_resources.any { it.headers.isNotEmpty() }) {
                reject(request, "unsupported_subtitles"); end("unsupported_subtitles"); return
            }
            // The device fetches from the phone's proxy on the LAN, never from the website's URL.
            val host = StreamRouteService.lanIpv4()
            val routed = if (host == null) null else routeOrNull {
                PageMediaProxy.route(request.items[request.startIndex], host, leases)
            }
            if (!adoptLeases(request, leases, routed != null)) return
            val value = routed!!.payload
            val subtitles = value.subtitles.map { SubtitleRef(it) } + value.subtitle_resources.map {
                SubtitleRef(it.url, it.label, it.language)
            }
            val previousEpoch = connection.externalStatus.value?.loadEpoch
            // A website asked for this cast; the history leaves it out when bridged apps are excluded.
            runCatching {
                org.koin.core.context.GlobalContext.get()
                    .get<com.playbridge.sender.history.CastHistoryRepository>()
                    .noteOrigin(request.origin, pageInitiated = true)
            }
            if (!connection.castToSelectedExternal(MediaItem(url = value.url, headers = value.headers,
                    title = value.title, mimeType = value.content_type, subtitles = subtitles,
                    visualMetadata = value.visual_metadata, startPositionMs = value.start_position_ms ?: 0,
                    effectiveRoute = StreamRouteMode.VIA_PHONE, routeReason = "page_media_policy"))) {
                reject(request, "playback_failed"); end("playback_failed"); return
            }
            val loadedEpoch = connection.externalStatus.value?.loadEpoch
            replyRequest(request)
            externalProgress = scope.launch {
                var epoch: Long? = loadedEpoch
                while (active === request) {
                    delay(1000)
                    val current = destination(request.origin)
                    if (current.optString("id") != request.destinationId || !current.optBoolean("connected")) {
                        end("receiver_changed"); break
                    }
                    if (!PageCastConsentStore.isApproved(context, request.origin) ||
                        linkedSessionExpired(System.currentTimeMillis(), lastActivityAtMillis, createdAtMillis)) {
                        end("session_ended"); break
                    }
                    val status = connection.externalStatus.value ?: continue
                    if (epoch == null) {
                        if (status.loadEpoch == null || status.loadEpoch == previousEpoch) continue
                        epoch = status.loadEpoch
                    }
                    if (status.loadEpoch != epoch) { end("superseded"); break }
                    event("statechange", JSONObject().put("currentIndex", request.startIndex)
                        .put("items", JSONArray(request.items.map { JSONObject().put("id", it.id) }))
                        .put("positionMs", status.positionMs).put("durationMs", status.durationMs)
                        .put("state", status.state.name.lowercase()))
                    if (status.state in setOf(PlaybackState.STOPPED, PlaybackState.ERROR)) { end("receiver_stopped"); break }
                }
            }
        }
    }

    fun cancelOpen(requestId: String) {
        if (active?.bridgeRequestId == requestId) end("user_cancelled")
    }

    fun navigation(tabId: Int, generation: Long) {
        active?.takeIf { pageRequestSuperseded(it.tabId, it.navigationGeneration, tabId, generation) }?.let { end("navigation") }
    }

    fun end(reason: String) {
        val session = active ?: return
        PagePlayerSession.flush(session.sessionId)
        event("ended", JSONObject().put("reason", reason))
        active = null
        externalProgress?.cancel(); externalProgress = null
        PagePlayerSession.unlink(session.sessionId)
        releasePageMedia()
    }

    /** Registration failure fails closed: website media never falls back to a direct fetch. */
    private suspend fun <T> routeOrNull(block: suspend () -> T): T? = try {
        block()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        null
    }

    /** Keeps [leases] only while [request] is still the active session and routing succeeded. */
    private fun adoptLeases(request: LinkedPageCastOpenRequest, leases: PageMediaLeases, routed: Boolean): Boolean {
        if (active !== request || !routed) {
            leases.close()
            if (active === request) { reject(request, "playback_failed"); end("playback_failed") }
            return false
        }
        pageMediaLeases = leases
        return true
    }

    private fun releasePageMedia() {
        pageMediaLeases?.close(); pageMediaLeases = null
    }

    private fun event(name: String, detail: JSONObject) {
        val session = active ?: return
        Components.postLinkedMessage(JSONObject().put("type", "linked_event").put("sessionId", session.sessionId)
            .put("event", name).put("detail", detail))
        if (name == "ended") { active = null; externalProgress?.cancel(); externalProgress = null; releasePageMedia() }
    }

    private suspend fun pageDestinationMatches(request: LinkedPageCastOpenRequest): Boolean {
        val id = request.destinationId ?: return false
        val rawId = activePartyRawId() ?: run {
            val route = connection.route.value
            val device = if (route is CastSessionManager.Route.External) connection.activeExternalDevice.value
                else connection.tvDevice.first()
            if (route is CastSessionManager.Route.ThisDevice) PageDestinationPrivacy.THIS_DEVICE
            else device?.endpointKey?.toString() ?: PageDestinationPrivacy.UNAVAILABLE
        }
        return pageDestinationIdMatches(id, rawId, request.origin, PageDestinationPrivacy.installSecret(context))
    }

    private fun reply(
        message: JSONObject,
        error: String? = null,
        destination: JSONObject? = null,
        detail: String? = null,
    ) {
        Components.postLinkedMessage(JSONObject().put("type", "linked_result")
            .put("bridgeRequestId", message.optString("bridgeRequestId")).put("ok", error == null)
            .apply {
                if (error != null) put("error", error)
                if (detail != null) put("message", detail)
                if (destination != null) put("destination", destination)
            })
    }
    private fun replyRequest(request: LinkedPageCastOpenRequest) = reply(JSONObject().put("bridgeRequestId", request.bridgeRequestId))
    private fun reject(request: LinkedPageCastOpenRequest, error: String) = reply(JSONObject().put("bridgeRequestId", request.bridgeRequestId), error)
}
