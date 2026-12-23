package com.eeman1113.macremote

import com.eeman1113.macremote.protocol.CommandEnvelope
import com.eeman1113.macremote.protocol.HostFeature
import com.eeman1113.macremote.protocol.RemoteCommand
import com.eeman1113.macremote.protocol.WindowClientMessage
import com.eeman1113.macremote.protocol.WindowDisplay
import com.eeman1113.macremote.protocol.WindowError
import com.eeman1113.macremote.protocol.WindowErrorCode
import com.eeman1113.macremote.protocol.WindowFrameAck
import com.eeman1113.macremote.protocol.WindowHostEvent
import com.eeman1113.macremote.protocol.WindowStartRequest
import com.eeman1113.macremote.protocol.WindowStopReason
import com.eeman1113.macremote.protocol.WindowStreamInfo
import com.eeman1113.macremote.protocol.WindowStreamStats
import com.eeman1113.macremote.protocol.WindowViewport
import com.eeman1113.macremote.protocol.WireCoding
import com.eeman1113.macremote.protocol.WireMessage
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Window JSON, checked against what MacRemoteKit's Swift `Codable` (sorted keys) writes and reads. */
class WindowProtocolTest {
    private val display = WindowDisplay(id = 4_294_967_295L, name = "Studio Display", pointWidth = 2560, pointHeight = 1440,
        pixelWidth = 5120, pixelHeight = 2880, isMain = false)
    private val displayJson =
        """{"id":4294967295,"isMain":false,"name":"Studio Display","pixelHeight":2880,"pixelWidth":5120,"pointHeight":1440,"pointWidth":2560}"""

    private fun assertJson(expected: String, actual: JSONObject) {
        assertTrue("Expected $expected, got $actual", sameJson(JSONObject(expected), JSONObject(actual.toString())))
    }

    /** Structural JSON equality: same keys, same values, numbers compared by value (Swift writes 1.0 as 1). */
    private fun sameJson(a: Any?, b: Any?): Boolean = when {
        a is JSONObject && b is JSONObject -> {
            val keysA = a.keys().asSequence().toSet()
            val keysB = b.keys().asSequence().toSet()
            keysA == keysB && keysA.all { sameJson(a.get(it), b.get(it)) }
        }
        a is JSONArray && b is JSONArray -> a.length() == b.length() && (0 until a.length()).all { sameJson(a.get(it), b.get(it)) }
        a is Number && b is Number -> java.math.BigDecimal(a.toString()).compareTo(java.math.BigDecimal(b.toString())) == 0
        else -> a == b
    }

    private fun roundTrip(message: WindowClientMessage): WindowClientMessage =
        WireCoding.decodeWindowClientMessage(JSONObject(WireCoding.encodeWindowClientMessage(message).toString()))

    private fun roundTrip(event: WindowHostEvent): WindowHostEvent =
        WireCoding.decodeWindowHostEvent(JSONObject(WireCoding.encodeWindowHostEvent(event).toString()))

    // region Phone to Mac

    @Test
    fun startMatchesSwift() {
        val start = WindowClientMessage.Start(WindowStartRequest(displayId = 69_733_382L, maxLongEdge = 4096, maxShortEdge = 2304))
        assertJson(
            """{"type":"start","body":{"displayID":69733382,"maxLongEdge":4096,"maxShortEdge":2304,"protocolVersion":1}}""",
            WireCoding.encodeWindowClientMessage(start),
        )
        assertEquals(start, roundTrip(start))
    }

    @Test
    fun startWithoutDisplayOmitsTheKey() {
        val start = WindowClientMessage.Start(WindowStartRequest(maxLongEdge = 1920, maxShortEdge = 1080))
        val json = WireCoding.encodeWindowClientMessage(start)
        assertFalse(json.getJSONObject("body").has("displayID"))
        assertJson("""{"type":"start","body":{"maxLongEdge":1920,"maxShortEdge":1080,"protocolVersion":1}}""", json)
        assertEquals(start, roundTrip(start))
        // Swift also accepts an explicit null.
        val decoded = WireCoding.decodeWindowClientMessage(
            JSONObject("""{"type":"start","body":{"displayID":null,"maxLongEdge":1920,"maxShortEdge":1080,"protocolVersion":1}}"""))
        assertEquals(start, decoded)
    }

    @Test
    fun stopHasNoBody() {
        val json = WireCoding.encodeWindowClientMessage(WindowClientMessage.Stop)
        assertJson("""{"type":"stop"}""", json)
        assertFalse(json.has("body"))
        assertEquals(WindowClientMessage.Stop, roundTrip(WindowClientMessage.Stop))
    }

    @Test
    fun selectDisplayRequestKeyframeAndViewport() {
        val select = WindowClientMessage.SelectDisplay(4_294_967_295L)
        assertJson("""{"type":"selectDisplay","body":4294967295}""", WireCoding.encodeWindowClientMessage(select))
        assertEquals(select, roundTrip(select))

        val keyframe = WindowClientMessage.RequestKeyframe(7)
        assertJson("""{"type":"requestKeyframe","body":7}""", WireCoding.encodeWindowClientMessage(keyframe))
        assertEquals(keyframe, roundTrip(keyframe))

        val viewport = WindowClientMessage.Viewport(WindowViewport(zoom = 2.5, viewerLongEdgePixels = 2340))
        assertJson("""{"type":"viewport","body":{"viewerLongEdgePixels":2340,"zoom":2.5}}""", WireCoding.encodeWindowClientMessage(viewport))
        assertEquals(viewport, roundTrip(viewport))
        // Integers stay integers: Swift's Int fields reject 2340.0.
        val body = WireCoding.encodeWindowClientMessage(viewport).getJSONObject("body").toString()
        assertTrue(body, body.contains("\"viewerLongEdgePixels\":2340") && !body.contains("2340.0"))
    }

    @Test
    fun ackMatchesSwift() {
        val ack = WindowClientMessage.Ack(WindowFrameAck(streamId = 3, sequence = 4_294_967_295L,
            captureTime = 123_456_789_012_345L, decodeMilliseconds = 4.25))
        assertJson(
            """{"type":"ack","body":{"captureTime":123456789012345,"decodeMilliseconds":4.25,"sequence":4294967295,"streamID":3}}""",
            WireCoding.encodeWindowClientMessage(ack),
        )
        assertEquals(ack, roundTrip(ack))
    }

    @Test
    fun windowWireMessageWrapsTheClientMessage() {
        val bytes = WireCoding.encodeMessage(WireMessage.Window(WindowClientMessage.RequestKeyframe(9)))
        assertJson("""{"type":"window","body":{"type":"requestKeyframe","body":9}}""", JSONObject(String(bytes)))
    }

    @Test
    fun unknownWindowMessageIsRejected() {
        try {
            WireCoding.decodeWindowClientMessage(JSONObject("""{"type":"record"}"""))
            fail("accepted an unknown message")
        } catch (e: WireCoding.DecodingException) { }
    }

    @Test
    fun movePointerToMatchesSwift() {
        val command = RemoteCommand.MovePointerTo(display = 69_733_382L, x = 0.25, y = 1.0)
        assertJson("""{"display":69733382,"type":"pointer.moveTo","x":0.25,"y":1}""", WireCoding.encodeCommand(command))
        assertEquals("pointer.moveTo", command.type)
        // Not high-frequency on the Swift side either, so it asks for a response.
        assertTrue(CommandEnvelope(command = command).wantsResponse)
        val wire = JSONObject(String(WireCoding.encodeMessage(WireMessage.Command(CommandEnvelope(command = command)))))
        assertEquals("pointer.moveTo", wire.getJSONObject("body").getJSONObject("command").getString("type"))
    }

    // endregion

    // region Mac to phone

    @Test
    fun displaysEvent() {
        val event = WireCoding.decodeWindowHostEvent(JSONObject("""{"type":"displays","body":[$displayJson]}"""))
        assertEquals(WindowHostEvent.Displays(listOf(display)), event)
        assertEquals(event, roundTrip(event))
    }

    @Test
    fun configuredEvent() {
        val swift = """{"type":"configured","body":{"bitrate":12000000,"display":$displayJson,"framesPerSecond":60,"height":1440,"mode":"detail","streamID":12,"width":2560}}"""
        val event = WireCoding.decodeWindowHostEvent(JSONObject(swift))
        assertEquals(WindowHostEvent.Configured(WindowStreamInfo(12, display, 2560, 1440, 60, 12_000_000, "detail")), event)
        assertJson(swift, WireCoding.encodeWindowHostEvent(event))
    }

    @Test
    fun statsEvent() {
        val swift = """{"type":"stats","body":{"bitrate":8000000,"captureFPS":59.5,"encodeFPS":58,"estimatedBandwidth":3100000,"framesPerSecond":60,"height":1080,"latencyMilliseconds":42.75,"skippedFrames":3,"width":1920}}"""
        val event = WireCoding.decodeWindowHostEvent(JSONObject(swift))
        assertEquals(WindowHostEvent.Stats(WindowStreamStats(59.5, 58.0, 8_000_000, 3_100_000, 42.75, 3, 1920, 1080, 60)), event)
        assertJson(swift, WireCoding.encodeWindowHostEvent(event))
    }

    @Test
    fun pausedStoppedAndErrorEvents() {
        assertEquals(WindowHostEvent.Paused("Your Mac is asleep."),
            WireCoding.decodeWindowHostEvent(JSONObject("""{"type":"paused","body":"Your Mac is asleep."}""")))
        for (reason in WindowStopReason.entries) {
            val event = WireCoding.decodeWindowHostEvent(JSONObject("""{"type":"stopped","body":"${reason.wire}"}"""))
            assertEquals(WindowHostEvent.Stopped(reason), event)
            assertEquals(event, roundTrip(event))
        }
        assertEquals(listOf("requested", "stoppedOnMac", "macAsleep", "error", "hostQuit"), WindowStopReason.entries.map { it.wire })
        for (code in WindowErrorCode.entries) {
            val event = WireCoding.decodeWindowHostEvent(JSONObject("""{"type":"error","body":{"code":"${code.wire}","message":"m"}}"""))
            assertEquals(WindowHostEvent.Error(WindowError(code, "m")), event)
            assertEquals(event, roundTrip(event))
        }
        assertEquals(listOf("permissionDenied", "displayUnavailable", "encoderFailed", "captureFailed", "unsupportedVersion", "busy"),
            WindowErrorCode.entries.map { it.wire })
    }

    @Test
    fun windowEventArrivesAsWireMessage() {
        val message = WireCoding.decodeMessage("""{"type":"windowEvent","body":{"type":"stopped","body":"stoppedOnMac"}}""".toByteArray())
        assertEquals(WireMessage.WindowEvent(WindowHostEvent.Stopped(WindowStopReason.STOPPED_ON_MAC)), message)
    }

    @Test
    fun unknownWindowEventIsRejected() {
        try {
            WireCoding.decodeWindowHostEvent(JSONObject("""{"type":"hologram","body":1}"""))
            fail("accepted an unknown event")
        } catch (e: WireCoding.DecodingException) { }
    }

    // endregion

    // region HostState

    @Test
    fun legacyHostStateHasNoFeatures() {
        val state = WireCoding.decodeHostState(JSONObject("""{"hostName":"Mac","permissions":{"canPostEvents":true}}"""))
        assertNull(state.features)
        assertNull(state.canCaptureScreen)
        assertFalse(state.supports(HostFeature.WINDOW))
        assertTrue(state.canPostEvents)
    }

    @Test
    fun modernHostStateAdvertisesWindow() {
        val state = WireCoding.decodeHostState(JSONObject(
            """{"features":["window"],"hostName":"Mac","permissions":{"canCaptureScreen":false,"canPostEvents":true}}"""))
        assertEquals(listOf("window"), state.features)
        assertEquals(false, state.canCaptureScreen)
        assertTrue(state.supports(HostFeature.WINDOW))
        assertEquals("window", HostFeature.WINDOW)

        val other = WireCoding.decodeHostState(JSONObject("""{"features":[],"hostName":"Mac","permissions":{"canPostEvents":false,"canCaptureScreen":true}}"""))
        assertFalse(other.supports(HostFeature.WINDOW))
        assertEquals(true, other.canCaptureScreen)
        assertFalse(other.canPostEvents)
    }

    // endregion
}
