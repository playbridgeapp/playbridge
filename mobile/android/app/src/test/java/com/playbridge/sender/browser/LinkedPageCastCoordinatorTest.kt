package com.playbridge.sender.browser

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class LinkedPageCastCoordinatorTest {
    private fun validItem() = JSONObject()
        .put("id", "episode-1")
        .put("url", "https://media.example/one.mp4")

    private fun validOpenMessage() = JSONObject()
        .put("bridgeRequestId", "request-1")
        .put("sessionId", "session-1")
        .put("origin", "https://website.example")
        .put("tabId", 1)
        .put("navigationGeneration", 1L)
        .put("payload", JSONObject().put("items", JSONArray().put(validItem())))

    @Test
    fun `valid website requests pass native validation`() {
        val request = LinkedPageCastCoordinator.parseOpenMessage(validOpenMessage())
        assertNotNull(request)
        assertEquals("episode-1", request!!.items.single().id)
        assertNotNull(LinkedPageCastCoordinator.parseItems(JSONArray().put(validItem()), emptySet()))
    }

    @Test
    fun `names the rule a rejected item broke`() {
        fun reason(change: JSONObject.() -> Unit) = LinkedPageCastCoordinator.itemsRejectionReason(
            JSONArray().put(validItem().apply(change)),
        )
        assertEquals("item id is required", reason { put("id", "") })
        assertEquals("item id exceeds 128 characters", reason { put("id", "x".repeat(129)) })
        assertEquals("item url must be an http or https URL", reason { put("url", "file:///a") })
        assertEquals("title exceeds 4096 characters", reason { put("title", "x".repeat(4_097)) })
        assertEquals("contentType exceeds 256 characters", reason { put("contentType", "x".repeat(257)) })
        assertEquals(
            "startPositionMs must be a whole number from 0 to 604800000",
            reason { put("startPositionMs", -1) },
        )
        assertEquals("header name not allowed: x-foo", reason { put("headers", JSONObject().put("X-Foo", "secret")) })
        assertEquals(
            "header cookie contains control characters",
            reason { put("headers", JSONObject().put("Cookie", "a\nb")) },
        )
        assertEquals(
            "header origin must be an http or https URL",
            reason { put("headers", JSONObject().put("Origin", "nope")) },
        )
        assertEquals("subtitle url must be an http or https URL", reason { put("subtitles", JSONArray().put("nope")) })
        assertEquals(
            "subtitles exceed 16 per item",
            reason { put("subtitles", JSONArray(List(17) { "https://example.com/$it.vtt" })) },
        )
        assertEquals("progressWebhook is not available to websites", reason { put("progressWebhook", false) })
        assertEquals("items must hold 1 to 50 items", LinkedPageCastCoordinator.itemsRejectionReason(JSONArray()))
        assertEquals(
            "item ids must be unique",
            LinkedPageCastCoordinator.itemsRejectionReason(JSONArray().put(validItem()).put(validItem())),
        )
    }

    @Test
    fun `names the rule a rejected open message broke`() {
        fun reason(change: JSONObject.() -> Unit): String? {
            val message = validOpenMessage()
            message.getJSONObject("payload").change()
            return LinkedPageCastCoordinator.openRejectionReason(message)
        }
        assertEquals("startIndex is outside items", reason { put("startIndex", 5) })
        assertEquals("preplay must be a boolean", reason { put("preplay", "yes") })
        assertEquals(
            LinkedPageCastCoordinator.PRIVATE_ORIGINS_RULE,
            reason { put("privateNetworkOrigins", JSONArray().put(1)) },
        )
        assertNull(LinkedPageCastCoordinator.openRejectionReason(validOpenMessage()))
    }

    @Test
    fun `rejects sender webhook fields at request and payload boundaries`() {
        for (value in listOf(JSONObject.NULL, false, JSONObject().put("url", "https://callback.example"))) {
            val envelope = validOpenMessage().put("progressWebhook", value)
            assertNull(LinkedPageCastCoordinator.parseOpenMessage(envelope))

            val message = validOpenMessage()
            message.getJSONObject("payload").put("progressWebhook", value)
            assertNull(LinkedPageCastCoordinator.parseOpenMessage(message))
        }
    }

    @Test
    fun `rejects sender webhook fields in native linked items`() {
        for (value in listOf(JSONObject.NULL, false, JSONObject().put("url", "https://callback.example"))) {
            val items = JSONArray().put(validItem().put("progressWebhook", value))
            assertNull(LinkedPageCastCoordinator.parseItems(items, emptySet()))

            val message = validOpenMessage()
            message.getJSONObject("payload").put("items", items)
            assertNull(LinkedPageCastCoordinator.parseOpenMessage(message))
        }
    }

    @Test
    fun `webhook metadata keys are not structural protocol fields`() {
        val message = validOpenMessage()
        val payload = message.getJSONObject("payload")
        payload.put("metadata", JSONObject().put("progressWebhook", false))
        payload.getJSONArray("items").getJSONObject(0)
            .put("metadata", JSONObject().put("progressWebhook", JSONObject.NULL))
        assertNotNull(LinkedPageCastCoordinator.parseOpenMessage(message))
    }

    @Test
    fun `requests only the missing prefetch window`() {
        assertEquals(2, linkedQueueDemand(3, currentIndex = 1, totalCount = 3, false, false, false))
        assertEquals(0, linkedQueueDemand(3, currentIndex = 1, totalCount = 5, false, false, false))
    }

    @Test
    fun `does not overlap pending requests or continue past end`() {
        assertEquals(0, linkedQueueDemand(3, 1, 2, requestPending = true, endOfList = false, awaitingPlaylistEcho = false))
        assertEquals(0, linkedQueueDemand(3, 1, 2, requestPending = false, endOfList = true, awaitingPlaylistEcho = false))
        assertEquals(0, linkedQueueDemand(3, 1, 2, requestPending = false, endOfList = false, awaitingPlaylistEcho = true))
    }

    @Test
    fun `clamps the user prefetch setting`() {
        assertEquals(1, linkedQueueDemand(0, 0, 1, false, false, false))
        assertEquals(10, linkedQueueDemand(99, 0, 1, false, false, false))
    }

    @Test
    fun `accepts a repeated response idempotently`() {
        assertEquals(
            LinkedSupplyDisposition.ACCEPT,
            linkedSupplyDisposition("need-1", "need-1", null),
        )
        assertEquals(
            LinkedSupplyDisposition.ALREADY_ACCEPTED,
            linkedSupplyDisposition("need-1", null, "need-1"),
        )
        assertEquals(
            LinkedSupplyDisposition.STALE,
            linkedSupplyDisposition("need-old", "need-new", null),
        )
    }

    @Test
    fun `open rejects a missing or negative tab and navigation generation`() {
        assertNull(LinkedPageCastCoordinator.parseOpenMessage(JSONObject(validOpenMessage().toString()).apply {
            remove("tabId")
        }))
        assertNull(LinkedPageCastCoordinator.parseOpenMessage(JSONObject(validOpenMessage().toString()).put("tabId", -1)))
        assertNull(LinkedPageCastCoordinator.parseOpenMessage(JSONObject(validOpenMessage().toString()).apply {
            remove("navigationGeneration")
        }))
        assertNull(
            LinkedPageCastCoordinator.parseOpenMessage(
                JSONObject(validOpenMessage().toString()).put("navigationGeneration", -1),
            ),
        )
    }

    @Test
    fun `play uses the current destination when it names none, and rejects a malformed id`() {
        val missing = JSONObject(validOpenMessage().toString()).put("type", "linked_play")
        val current = LinkedPageCastCoordinator.parseOpenMessage(missing)!!
        assertNull(current.destinationId)
        assertEquals(true, current.usesCurrentDestination)
        val nullId = JSONObject(validOpenMessage().toString()).put("type", "linked_play")
        nullId.getJSONObject("payload").put("destinationId", JSONObject.NULL)
        assertEquals(true, LinkedPageCastCoordinator.parseOpenMessage(nullId)!!.usesCurrentDestination)
        val blank = JSONObject(validOpenMessage().toString()).put("type", "linked_play")
        blank.getJSONObject("payload").put("destinationId", "")
        assertNull(LinkedPageCastCoordinator.parseOpenMessage(blank))
        assertEquals("destinationId must be 1 to 256 characters", LinkedPageCastCoordinator.openRejectionReason(blank))
        val number = JSONObject(validOpenMessage().toString()).put("type", "linked_play")
        number.getJSONObject("payload").put("destinationId", 5)
        assertNull(LinkedPageCastCoordinator.parseOpenMessage(number))
        val play = JSONObject(validOpenMessage().toString()).put("type", "linked_play")
        play.getJSONObject("payload").put("destinationId", "this-device")
        val explicit = LinkedPageCastCoordinator.parseOpenMessage(play)!!
        assertEquals("this-device", explicit.destinationId)
        assertEquals(false, explicit.usesCurrentDestination)
        val open = LinkedPageCastCoordinator.parseOpenMessage(validOpenMessage())!!
        assertNull(open.destinationId)
        assertEquals(false, open.usesCurrentDestination)
    }

    @Test
    fun `an operation that cannot prompt names the rule only for undeclared private origins`() {
        val lan = "http://10.8.0.7:8889"
        val other = "http://10.8.0.7:9000"
        // Not declared: the page can fix it, so say how.
        assertEquals(
            "invalid_request" to LinkedPageCastCoordinator.UNDECLARED_PRIVATE_ORIGIN_RULE,
            LinkedPageCastCoordinator.unapprovedPrivateOriginRejection(emptySet(), setOf(lan)),
        )
        // One declared, one not: still the page's mistake.
        assertEquals(
            "invalid_request",
            LinkedPageCastCoordinator.unapprovedPrivateOriginRejection(setOf(lan), setOf(lan, other)).first,
        )
        // Declared but the user has not approved it: only the user can fix that.
        assertEquals(
            "not_allowed" to null,
            LinkedPageCastCoordinator.unapprovedPrivateOriginRejection(setOf(lan), setOf(lan)),
        )
        assertEquals(false, LinkedPageCastCoordinator.UNDECLARED_PRIVATE_ORIGIN_RULE.contains("10."))
    }

    @Test
    fun `active session identity includes tab and navigation generation`() {
        val request = LinkedPageCastCoordinator.parseOpenMessage(validOpenMessage())
        val binding = request!!.linkedSessionBinding()
        assertEquals(1, binding.tabId)
        assertEquals(1L, binding.navigationGeneration)
        val message = validOpenMessage()
        assertEquals(true, linkedMessageMatchesSession(binding, message, "https://website.example"))
        assertEquals(false, linkedMessageMatchesSession(binding, message, "https://other.example"))
        assertEquals(
            false,
            linkedMessageMatchesSession(binding, JSONObject(message.toString()).put("tabId", 2), binding.origin),
        )
        assertEquals(
            false,
            linkedMessageMatchesSession(
                binding,
                JSONObject(message.toString()).put("navigationGeneration", 2L),
                binding.origin,
            ),
        )
        assertEquals(
            false,
            linkedMessageMatchesSession(
                binding,
                JSONObject(message.toString()).put("sessionId", "other-session"),
                binding.origin,
            ),
        )
    }

    @Test
    fun `linked operations require current website consent`() {
        assertEquals(null, linkedSessionOperationError(sessionMatches = true, websiteApproved = true))
        assertEquals("not_allowed", linkedSessionOperationError(sessionMatches = true, websiteApproved = false))
        assertEquals("session_ended", linkedSessionOperationError(sessionMatches = false, websiteApproved = false))
        assertEquals("session_ended", linkedSessionOperationError(sessionMatches = false, websiteApproved = true))
    }

    @Test
    fun `new document navigation supersedes only requests from that tab`() {
        assertEquals(true, pageRequestSuperseded(7, 3, 7, 4))
        assertEquals(false, pageRequestSuperseded(7, 3, 8, 4))
        assertEquals(false, pageRequestSuperseded(7, 3, 7, 3))
    }

    @Test
    fun `recent binding heartbeat keeps linked session alive`() {
        val now = 70 * 60 * 1_000L

        assertEquals(
            false,
            linkedSessionExpired(
                nowMillis = now,
                lastActivityAtMillis = now - 60_000L,
                createdAtMillis = 0L,
            ),
        )
    }

    @Test
    fun `linked session expires when binding is idle`() {
        val now = 20 * 60 * 1_000L

        assertEquals(
            true,
            linkedSessionExpired(
                nowMillis = now,
                lastActivityAtMillis = now - 10 * 60 * 1_000L - 1L,
                createdAtMillis = now - 20 * 60 * 1_000L,
            ),
        )
    }

    @Test
    fun `heartbeat cannot extend linked session past absolute lifetime`() {
        val now = 2 * 60 * 60 * 1_000L + 1L

        assertEquals(
            true,
            linkedSessionExpired(
                nowMillis = now,
                lastActivityAtMillis = now,
                createdAtMillis = 0L,
            ),
        )
    }

    @Test
    fun `linked resync is fast until the queue echo, then a slow safety net`() {
        val now = 10 * 60 * 1_000L

        // A new queue re-queries on every tick until the receiver confirms it.
        assertEquals(true, linkedResyncDue(awaitingPlaylistEcho = true, nowMillis = now, lastResyncAtMillis = now))
        // Confirmed: no full-snapshot query on the old 2 s cadence.
        assertEquals(false, linkedResyncDue(awaitingPlaylistEcho = false, nowMillis = now, lastResyncAtMillis = now - 2_000L))
        assertEquals(false, linkedResyncDue(awaitingPlaylistEcho = false, nowMillis = now, lastResyncAtMillis = now - LINKED_SAFETY_RESYNC_MILLIS + 1L))
        assertEquals(true, linkedResyncDue(awaitingPlaylistEcho = false, nowMillis = now, lastResyncAtMillis = now - LINKED_SAFETY_RESYNC_MILLIS))
    }
}
