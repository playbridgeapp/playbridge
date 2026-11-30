package com.playbridge.player.player

import com.playbridge.shared.protocol.decodePlaylistPayloadJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import playbridge.PlayPayload
import playbridge.PlaylistPayload

class PlayerLauncherHistoryIdTest {
    @Test
    fun `binge group keeps history identity stable as lazy queue grows`() {
        val first = PlayPayload(url = "https://example.invalid/1", binge_group = "series-release")
        val second = PlayPayload(url = "https://example.invalid/2", binge_group = "series-release")

        assertEquals(PlayerLauncher.historyId(listOf(first)), PlayerLauncher.historyId(listOf(first, second)))
    }

    @Test
    fun `history payload preserves the pre-play preference`() {
        val item = PlayPayload(url = "https://example.invalid/song.mp3")

        val payload = decodePlaylistPayloadJson(
            PlayerLauncher.historyPayloadJson(listOf(item), 0, skipPreplay = true, preplay = true),
        )

        assertTrue(payload?.skip_preplay == true)
        assertTrue(payload?.preplay == true)
    }

    @Test
    fun `unrelated single videos retain distinct identities`() {
        val first = PlayPayload(url = "https://example.invalid/1")
        val second = PlayPayload(url = "https://example.invalid/2")

        assertNotEquals(PlayerLauncher.historyId(listOf(first)), PlayerLauncher.historyId(listOf(second)))
    }

    @Test
    fun `playlist artwork reaches items that carry none`() {
        val own = playbridge.VisualMetadata(title = "Own", backdrop_url = "https://example.invalid/own.jpg")
        val series = playbridge.VisualMetadata(title = "Series", backdrop_url = "https://example.invalid/series.jpg")
        val payload = PlaylistPayload(
            items = listOf(
                PlayPayload(url = "https://example.invalid/1"),
                PlayPayload(url = "https://example.invalid/2", visual_metadata = own),
            ),
            visual_metadata = series,
        )

        val merged = PlayerLauncher.withPlaylistArtwork(payload)

        assertEquals(series, merged.items[0].visual_metadata)
        assertEquals(own, merged.items[1].visual_metadata)
    }
}
