package com.eeman1113.macremote

import com.eeman1113.macremote.protocol.KeyModifier
import com.eeman1113.macremote.protocol.MacKeyCode
import com.eeman1113.macremote.protocol.RemoteCommand
import com.eeman1113.macremote.protocol.WindowDisplay
import com.eeman1113.macremote.protocol.WindowStreamInfo
import com.eeman1113.macremote.protocol.WindowStreamStats
import com.eeman1113.macremote.protocol.WindowViewport
import com.eeman1113.macremote.ui.RemoteTyping
import com.eeman1113.macremote.ui.ViewerGeometry
import com.eeman1113.macremote.ui.ViewerTransform
import com.eeman1113.macremote.window.WindowPhase
import com.eeman1113.macremote.window.WindowQuality
import com.eeman1113.macremote.window.WindowStatsHistory
import com.eeman1113.macremote.window.WindowStatsHistory.Companion.appending
import com.eeman1113.macremote.window.WindowUiState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WindowUiLogicTest {
    private val eps = 0.001f

    // region Keyboard preview

    @Test
    fun previewAppendsAndShowsReturns() {
        assertEquals("hi", RemoteTyping.appending("i", "h"))
        assertEquals("hi⏎ ", RemoteTyping.appending("\n", "hi"))
        assertEquals("hi ", RemoteTyping.appending(" ", "hi"))
    }

    @Test
    fun longPreviewClearsAtTheNextWordBoundary() {
        val long = "x".repeat(RemoteTyping.AUTO_CLEAR_LENGTH)
        // Still typing a word: keep going.
        assertEquals(long + "y", RemoteTyping.appending("y", long))
        // Space or newline once past the limit: start over.
        assertEquals("", RemoteTyping.appending(" ", long))
        assertEquals("", RemoteTyping.appending("\n", long))
        // Below the limit a space is just a space.
        val short = "x".repeat(RemoteTyping.AUTO_CLEAR_LENGTH - 1)
        assertEquals("$short ", RemoteTyping.appending(" ", short))
    }

    @Test
    fun aHugePasteKeepsOnlyItsTail() {
        val paste = (0 until 400).joinToString("") { ('a' + it % 26).toString() }
        val result = RemoteTyping.appending(paste, "abc")
        assertEquals(RemoteTyping.AUTO_CLEAR_LENGTH, result.length)
        assertEquals(paste.takeLast(160), result)
        // Exactly at twice the limit is still appended.
        val half = "y".repeat(160)
        assertEquals(320, RemoteTyping.appending(half, "z".repeat(160)).length)
        assertEquals(160, RemoteTyping.appending(half + "w", "z".repeat(160)).length)
    }

    @Test
    fun typingSendsShortcutsReturnsAndText() {
        val sent = mutableListOf<RemoteCommand>()
        val echoed = mutableListOf<String>()
        var mods = RemoteTyping.send("c", setOf(KeyModifier.COMMAND), sent::add, echoed::add)
        assertEquals(emptySet<KeyModifier>(), mods)
        assertEquals(RemoteCommand.Key(MacKeyCode.code('c')!!, setOf(KeyModifier.COMMAND)), sent.single())

        sent.clear()
        mods = RemoteTyping.send("ab\ncd", emptySet(), sent::add, echoed::add)
        assertEquals(emptySet<KeyModifier>(), mods)
        assertEquals(
            listOf(RemoteCommand.TypeText("ab"), RemoteCommand.Key(MacKeyCode.RETURN), RemoteCommand.TypeText("cd")),
            sent,
        )
        assertEquals(listOf("c", "ab", "\n", "cd"), echoed)

        sent.clear()
        RemoteTyping.send("\n", emptySet(), sent::add) {}
        assertEquals(listOf(RemoteCommand.Key(MacKeyCode.RETURN)), sent)
    }

    // endregion

    // region Viewer geometry

    @Test
    fun fitIsAspectCorrectAndCentered() {
        // A 16:10 display in a 1000 x 1000 view: full width, letterboxed vertically.
        val g = ViewerGeometry(1000f, 1000f, 1440f, 900f)
        assertEquals(1000f, g.fittedWidth, eps)
        assertEquals(625f, g.fittedHeight, eps)
        val fit = g.fit()
        assertEquals(1f, fit.zoom, eps)
        assertEquals(0f, fit.left, eps)
        assertEquals(187.5f, fit.top, eps)
        assertEquals(1000, g.viewerLongEdgePixels)
        // A tall view: limited by width; a wide view: limited by height.
        val wide = ViewerGeometry(2000f, 500f, 1440f, 900f)
        assertEquals(500f, wide.fittedHeight, eps)
        assertEquals(800f, wide.fittedWidth, eps)
        assertEquals(600f, wide.fit().left, eps)
    }

    @Test
    fun pinchKeepsTheFocalPointStill() {
        val g = ViewerGeometry(1000f, 625f, 1440f, 900f)
        val focusX = 300f
        val focusY = 200f
        val before = g.contentPoint(g.fit(), focusX, focusY)
        val zoomed = g.zoomed(g.fit(), 2f, focusX, focusY, maxZoom = 8f)
        assertEquals(2f, zoomed.zoom, eps)
        val after = g.contentPoint(zoomed, focusX, focusY)
        assertEquals(before.first, after.first, eps)
        assertEquals(before.second, after.second, eps)
        // Zooming is limited to 1...max.
        assertEquals(8f, g.zoomed(zoomed, 100f, 0f, 0f, 8f).zoom, eps)
        assertEquals(1f, g.zoomed(zoomed, 0.01f, 0f, 0f, 8f).zoom, eps)
    }

    @Test
    fun panningIsClampedToTheContent() {
        val g = ViewerGeometry(1000f, 625f, 1440f, 900f)
        val zoomed = g.zoomed(g.fit(), 2f, 500f, 312.5f, 8f)
        val far = g.panned(zoomed, 10_000f, 10_000f, 8f)
        assertEquals(0f, far.left, eps)
        assertEquals(0f, far.top, eps)
        val other = g.panned(zoomed, -10_000f, -10_000f, 8f)
        assertEquals(1000f - 2000f, other.left, eps)
        assertEquals(625f - 1250f, other.top, eps)
        // At zoom 1 there's nothing to pan.
        assertEquals(g.fit(), g.panned(g.fit(), 50f, 50f, 8f))
    }

    @Test
    fun touchesMapToNormalisedDisplayPointsIncludingZoomAndPan() {
        val g = ViewerGeometry(1000f, 1000f, 1440f, 900f)
        val fit = g.fit()
        val center = g.normalized(fit, 500f, 500f)!!
        assertEquals(0.5, center.first, 1e-4)
        assertEquals(0.5, center.second, 1e-4)
        val corner = g.normalized(fit, 0f, 187.5f)!!
        assertEquals(0.0, corner.first, 1e-4)
        assertEquals(0.0, corner.second, 1e-4)
        // In the letterbox: outside the picture.
        assertNull(g.normalized(fit, 500f, 100f))
        // Zoomed 4x centered on (0.75, 0.25): the view's middle is that point.
        val zoomed = g.centered(0.75f, 0.25f, 4f, 8f)
        val mid = g.normalized(zoomed, 500f, 500f)!!
        assertEquals(0.75, mid.first, 1e-4)
        assertEquals(0.25, mid.second, 1e-4)
        // One view pixel right is 1/(1000 * 4) of the display.
        val next = g.normalized(zoomed, 501f, 500f)!!
        assertEquals(0.75 + 1.0 / 4000.0, next.first, 1e-5)
    }

    @Test
    fun maxZoomFollowsNativePixels() {
        val g = ViewerGeometry(1080f, 2000f, 1512f, 982f) // a phone in portrait, MacBook display
        // 3024 native pixels shown across 1080: 2.8 source px per screen px, x4 = 11.2.
        assertEquals(3024f / 1080f * 4f, g.maxZoom(3024), eps)
        // Capped at 12, and at least 3.
        assertEquals(12f, g.maxZoom(6144), eps)
        assertEquals(3f, ViewerGeometry(3000f, 3000f, 1512f, 982f).maxZoom(1512), eps)
    }

    @Test
    fun refitKeepsZoomAndTheLookedAtPoint() {
        val portrait = ViewerGeometry(1080f, 2000f, 1440f, 900f)
        val zoomed = portrait.centered(0.3f, 0.5f, 3f, 8f)
        val landscape = ViewerGeometry(2000f, 1080f, 1440f, 900f)
        val refit = landscape.refit(portrait, zoomed, 2880)
        assertEquals(3f, refit.zoom, eps)
        val center = landscape.visibleCenter(refit)
        assertEquals(0.3f, center.first, 0.01f)
        assertEquals(0.5f, center.second, 0.01f)
        // Not zoomed: simply fit.
        assertEquals(landscape.fit(), landscape.refit(portrait, portrait.fit(), 2880))
    }

    @Test
    fun textureMatrixMapsTheBufferOntoTheContentRect() {
        val g = ViewerGeometry(1000f, 1000f, 1440f, 900f)
        val m = g.textureMatrix(ViewerTransform(2f, -100f, 50f))
        assertEquals(2f, m[0], eps) // 1000 * 2 / 1000
        assertEquals(1.25f, m[1], eps) // 625 * 2 / 1000
        assertEquals(-100f, m[2], eps)
        assertEquals(50f, m[3], eps)
    }

    // endregion

    // region Stream presentation

    private val display = WindowDisplay(1, "Built-in", 1512, 982, 3024, 1964, true)

    private fun info(width: Int, height: Int, fps: Int = 30) = WindowStreamInfo(1, display, width, height, fps, 1, "overview")

    @Test
    fun qualityLabelTiers() {
        // display is 3024 x 1964 native pixels.
        fun label(w: Int, h: Int, viewport: WindowViewport? = null) =
            WindowUiState(phase = WindowPhase.Streaming, info = info(w, h), viewport = viewport).qualityLabel
        assertEquals("Native 30 fps", label(3024, 1964))
        // No viewport yet: the viewer is assumed to need 1200 pixels.
        assertEquals("Sharp 30 fps", label(1280, 832))
        assertEquals("Reduced 30 fps", label(1024, 665))
        // 1140 is exactly 95% of 1200.
        assertEquals("Sharp 30 fps", label(1140, 740))
        // Zoomed in 2x on a 1500 px viewer needs 3000 px (capped at the display's 3024).
        assertEquals("Reduced 30 fps", label(1920, 1247, WindowViewport(2.0, 1500)))
        assertEquals("Sharp 30 fps", label(2880, 1870, WindowViewport(2.0, 1500)))
        // Zoom below 1 counts as 1.
        assertEquals("Sharp 30 fps", label(1500, 974, WindowViewport(0.5, 1500)))
        // Needs more than the display has: capped at the display, so 95% of it is Sharp.
        assertEquals("Sharp 30 fps", label(2900, 1883, WindowViewport(8.0, 2000)))
        assertEquals("Native", WindowUiState.qualityTier(3024, 3024, null))
        assertNull(WindowUiState(phase = WindowPhase.Starting, info = info(1920, 1080)).qualityLabel)
    }

    @Test
    fun qualityLevelFromLatencyAndFrameRate() {
        fun stats(latency: Double, capture: Double = 30.0) = WindowStreamStats(capture, 30.0, 1, 1, latency, 0, 1, 1, 30)
        assertEquals(WindowQuality.FAIR, WindowUiState().quality)
        assertEquals(WindowQuality.GOOD, WindowUiState(hostStats = stats(40.0), decodeFps = 30.0).quality)
        assertEquals(WindowQuality.FAIR, WindowUiState(hostStats = stats(200.0), decodeFps = 30.0).quality)
        assertEquals(WindowQuality.POOR, WindowUiState(hostStats = stats(500.0), decodeFps = 30.0).quality)
        assertEquals(WindowQuality.POOR, WindowUiState(hostStats = stats(40.0), decodeFps = 5.0).quality)
        // A static screen (little capture) isn't a slow decoder.
        assertEquals(WindowQuality.GOOD, WindowUiState(hostStats = stats(40.0, capture = 2.0), decodeFps = 1.0).quality)
    }

    @Test
    fun statsHistoryIsBounded() {
        var samples = emptyList<Float>()
        repeat(45) { samples = samples.appending(it.toFloat()) }
        assertEquals(WindowStatsHistory.CAPACITY, samples.size)
        assertEquals(15f, samples.first(), eps)
        assertEquals(44f, samples.last(), eps)
        assertTrue(WindowStatsHistory().latency.isEmpty())
        assertNotNull(WindowUiState().history)
        assertFalse(WindowUiState().isStreaming)
    }

    // endregion
}
