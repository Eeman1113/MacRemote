package com.eeman1113.macremote

import com.eeman1113.macremote.protocol.HandshakeMessage
import com.eeman1113.macremote.protocol.SecureConnection
import com.eeman1113.macremote.protocol.SessionCipher
import com.eeman1113.macremote.protocol.WindowHostEvent
import com.eeman1113.macremote.protocol.WindowStopReason
import com.eeman1113.macremote.protocol.WindowVideoFrame
import com.eeman1113.macremote.protocol.WindowVideoPacket
import com.eeman1113.macremote.protocol.WindowVideoReassembler
import com.eeman1113.macremote.protocol.WireCoding
import com.eeman1113.macremote.protocol.WireMessage
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class WindowVideoTest {
    private val sps = byteArrayOf(0x67, 0x42, 0x00, 0x1F, 0x11)
    private val pps = byteArrayOf(0x68, 0xCE.toByte(), 0x3C, 0x80.toByte())

    /** AVCC with NALs of the given sizes, each filled with a recognisable byte. */
    private fun avcc(vararg sizes: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        sizes.forEachIndexed { i, size ->
            out.write(byteArrayOf((size ushr 24).toByte(), (size ushr 16).toByte(), (size ushr 8).toByte(), size.toByte()))
            out.write(ByteArray(size) { (i + 0x20).toByte() })
        }
        return out.toByteArray()
    }

    private fun frame(sequence: Long = 1, keyframe: Boolean = true, data: ByteArray = avcc(10, 3), streamId: Long = 7) =
        WindowVideoFrame(streamId, sequence, 1_234_567_890_123L, 2560, 1600, keyframe,
            if (keyframe) listOf(sps, pps) else emptyList(), data)

    private fun assertSame(expected: WindowVideoFrame, actual: WindowVideoFrame?) {
        assertNotNull(actual)
        actual!!
        assertEquals(expected.streamId, actual.streamId)
        assertEquals(expected.sequence, actual.sequence)
        assertEquals(expected.captureTime, actual.captureTime)
        assertEquals(expected.width, actual.width)
        assertEquals(expected.height, actual.height)
        assertEquals(expected.isKeyframe, actual.isKeyframe)
        assertEquals(expected.parameterSets.size, actual.parameterSets.size)
        expected.parameterSets.zip(actual.parameterSets).forEach { (a, b) -> assertArrayEquals(a, b) }
        assertArrayEquals(expected.avcc, actual.avcc)
    }

    private fun expectError(error: WindowVideoPacket.Error, block: () -> Unit) {
        try {
            block()
            fail("expected $error")
        } catch (e: WindowVideoPacket.PacketException) {
            assertEquals(error, e.error)
        }
    }

    // region Header

    @Test
    fun headerLayoutIsBigEndianAndMatchesSwift() {
        val packet = WindowVideoPacket.fragments(frame(sequence = 0x01020304)).single()
        assertEquals(0x01, packet[0].toInt())
        assertEquals(1, packet[1].toInt())
        assertEquals(1, packet[2].toInt()) // keyframe flag
        assertEquals(0, packet[3].toInt())
        assertArrayEquals(byteArrayOf(0, 0, 0, 7), packet.copyOfRange(4, 8))
        assertArrayEquals(byteArrayOf(1, 2, 3, 4), packet.copyOfRange(8, 12))
        assertArrayEquals(byteArrayOf(0, 0, 0x01, 0x1F, 0x71, 0xFB.toByte(), 0x04, 0xCB.toByte()), packet.copyOfRange(12, 20))
        assertArrayEquals(byteArrayOf(0x0A, 0x00), packet.copyOfRange(20, 22)) // 2560
        assertArrayEquals(byteArrayOf(0x06, 0x40), packet.copyOfRange(22, 24)) // 1600
        assertArrayEquals(byteArrayOf(0, 0, 0, 1), packet.copyOfRange(24, 28)) // fragment 0 of 1
        // Payload: count, then u16 length + bytes per set, then AVCC.
        val payloadLength = 1 + 2 + sps.size + 2 + pps.size + avcc(10, 3).size
        assertEquals(payloadLength, WindowVideoPacket.header(packet).totalLength)
        assertEquals(2, packet[32].toInt())
        assertArrayEquals(byteArrayOf(0, sps.size.toByte()), packet.copyOfRange(33, 35))

        val header = WindowVideoPacket.header(packet)
        assertTrue(header.isKeyframe)
        assertEquals(7L, header.streamId)
        assertEquals(0x01020304L, header.sequence)
        assertEquals(1_234_567_890_123L, header.captureTime)
        assertEquals(2560, header.width)
        assertEquals(1600, header.height)
    }

    @Test
    fun unsignedFieldsKeepTheirFullRange() {
        val big = WindowVideoFrame(0xFFFF_FFFFL, 0xFFFF_FFFEL, 1L, 65535, 65535, false, emptyList(), avcc(1))
        val header = WindowVideoPacket.header(WindowVideoPacket.fragments(big).single())
        assertEquals(0xFFFF_FFFFL, header.streamId)
        assertEquals(0xFFFF_FFFEL, header.sequence)
        assertEquals(65535, header.width)
        assertFalse(header.isKeyframe)
    }

    @Test
    fun rejectsBadHeaders() {
        val good = WindowVideoPacket.fragments(frame()).single()
        expectError(WindowVideoPacket.Error.TOO_SHORT) { WindowVideoPacket.header(good.copyOf(31)) }
        expectError(WindowVideoPacket.Error.BAD_MARKER) { WindowVideoPacket.header(good.copyOf().also { it[0] = '{'.code.toByte() }) }
        expectError(WindowVideoPacket.Error.UNSUPPORTED_VERSION) { WindowVideoPacket.header(good.copyOf().also { it[1] = 2 }) }
        // fragment index >= count
        expectError(WindowVideoPacket.Error.BAD_FRAGMENT) { WindowVideoPacket.header(good.copyOf().also { it[25] = 1 }) }
        // zero fragments
        expectError(WindowVideoPacket.Error.BAD_FRAGMENT) { WindowVideoPacket.header(good.copyOf().also { it[27] = 0 }) }
        // total length above 16 MiB
        val huge = good.copyOf().also { it[28] = 0x01; it[29] = 0x00; it[30] = 0x00; it[31] = 0x01 }
        expectError(WindowVideoPacket.Error.TOO_LARGE) { WindowVideoPacket.header(huge) }
        val maxed = good.copyOf().also { it[28] = 0xFF.toByte(); it[29] = 0xFF.toByte(); it[30] = 0xFF.toByte(); it[31] = 0xFF.toByte() }
        expectError(WindowVideoPacket.Error.TOO_LARGE) { WindowVideoPacket.header(maxed) }
        assertEquals(16 * 1024 * 1024, WindowVideoPacket.MAX_FRAME_PAYLOAD)
    }

    @Test
    fun videoIsNeverConfusedWithJson() {
        assertTrue(WindowVideoPacket.isVideo(WindowVideoPacket.fragments(frame()).first()))
        assertFalse(WindowVideoPacket.isVideo(WireCoding.encodeMessage(WireMessage.Ping(1))))
        assertFalse(WindowVideoPacket.isVideo(ByteArray(0)))
    }

    // endregion

    // region Reassembly

    @Test
    fun singleFragmentFrame() {
        val f = frame()
        assertSame(f, WindowVideoReassembler().append(WindowVideoPacket.fragments(f).single()))
    }

    @Test
    fun multiFragmentFrame() {
        val f = frame(data = avcc(300, 5, 120))
        val fragments = WindowVideoPacket.fragments(f, maxFragmentPayload = 64)
        assertTrue(fragments.size > 3)
        val reassembler = WindowVideoReassembler()
        fragments.dropLast(1).forEach { assertNull(reassembler.append(it)) }
        assertSame(f, reassembler.append(fragments.last()))
        assertEquals(0, reassembler.abandonedFrames)
    }

    @Test
    fun aNewFrameAbandonsAnIncompleteOne() {
        val reassembler = WindowVideoReassembler()
        val first = WindowVideoPacket.fragments(frame(sequence = 1, data = avcc(200)), maxFragmentPayload = 64)
        assertNull(reassembler.append(first[0]))
        assertNull(reassembler.append(first[1]))
        val second = frame(sequence = 2, keyframe = false, data = avcc(150))
        val fragments = WindowVideoPacket.fragments(second, maxFragmentPayload = 64)
        var result: WindowVideoFrame? = null
        fragments.forEach { result = reassembler.append(it) ?: result }
        assertSame(second, result)
        assertEquals(1, reassembler.abandonedFrames)

        // A single-fragment frame also abandons a partial one.
        assertNull(reassembler.append(first[0]))
        assertSame(frame(sequence = 3), reassembler.append(WindowVideoPacket.fragments(frame(sequence = 3)).single()))
        assertEquals(2, reassembler.abandonedFrames)
    }

    @Test
    fun aFrameCanOnlyBeJoinedFromItsFirstFragment() {
        val reassembler = WindowVideoReassembler()
        val fragments = WindowVideoPacket.fragments(frame(data = avcc(200)), maxFragmentPayload = 64)
        assertNull(reassembler.append(fragments[1]))
        assertNull(reassembler.append(fragments[2]))
        assertEquals(0, reassembler.abandonedFrames)
    }

    @Test
    fun outOfOrderOrInconsistentFragmentsAreRejected() {
        val reassembler = WindowVideoReassembler()
        val fragments = WindowVideoPacket.fragments(frame(data = avcc(300)), maxFragmentPayload = 64)
        reassembler.append(fragments[0])
        expectError(WindowVideoPacket.Error.BAD_FRAGMENT) { reassembler.append(fragments[2]) }
        // The partial frame is gone; the stream recovers at the next frame.
        assertSame(frame(sequence = 9), reassembler.append(WindowVideoPacket.fragments(frame(sequence = 9)).single()))

        // A single fragment whose body doesn't match its declared length.
        val single = WindowVideoPacket.fragments(frame()).single()
        expectError(WindowVideoPacket.Error.BAD_FRAGMENT) { reassembler.append(single.copyOf(single.size - 1)) }
    }

    @Test
    fun malformedAvccIsRejected() {
        val reassembler = WindowVideoReassembler()
        // NAL length larger than the data that follows.
        val overrun = byteArrayOf(0, 0, 0, 9, 1, 2, 3)
        expectError(WindowVideoPacket.Error.MALFORMED_PAYLOAD) {
            reassembler.append(WindowVideoPacket.fragments(frame(data = overrun)).single())
        }
        // Zero-length NAL, trailing partial length, empty sample.
        assertFalse(WindowVideoPacket.isValidAvcc(byteArrayOf(0, 0, 0, 0)))
        assertFalse(WindowVideoPacket.isValidAvcc(avcc(3) + byteArrayOf(0, 0)))
        assertFalse(WindowVideoPacket.isValidAvcc(ByteArray(0)))
        assertTrue(WindowVideoPacket.isValidAvcc(avcc(1, 2, 3)))
        // Truncated parameter sets.
        val truncated = WindowVideoPacket.fragments(frame()).single().copyOf(32 + 4)
        truncated[28] = 0; truncated[29] = 0; truncated[30] = 0; truncated[31] = 4
        expectError(WindowVideoPacket.Error.TOO_SHORT) { reassembler.append(truncated) }
    }

    @Test
    fun avccBecomesAnnexB() {
        val data = avcc(5, 2, 300)
        val annexB = WindowVideoPacket.avccToAnnexB(data)
        assertEquals(data.size, annexB.size)
        assertArrayEquals(byteArrayOf(0, 0, 0, 1), annexB.copyOfRange(0, 4))
        assertArrayEquals(data.copyOfRange(4, 9), annexB.copyOfRange(4, 9))
        assertArrayEquals(byteArrayOf(0, 0, 0, 1), annexB.copyOfRange(9, 13))
        assertArrayEquals(byteArrayOf(0, 0, 0, 1), annexB.copyOfRange(15, 19))
        assertArrayEquals(data.copyOfRange(19, data.size), annexB.copyOfRange(19, annexB.size))
        expectError(WindowVideoPacket.Error.MALFORMED_PAYLOAD) { WindowVideoPacket.avccToAnnexB(byteArrayOf(0, 0, 0, 5, 1)) }

        val csd = WindowVideoPacket.withStartCode(sps)
        assertArrayEquals(byteArrayOf(0, 0, 0, 1) + sps, csd)
        assertEquals(7, WindowVideoPacket.nalType(sps))
        assertEquals(8, WindowVideoPacket.nalType(pps))
    }

    // endregion

    // region SecureConnection

    /** A fake Mac: plaintext `authenticated`, then sealed JSON and sealed video on the same counters. */
    @Test
    fun secureConnectionRoutesVideoToOnBinaryAndJsonToOnMessage() {
        val c2s = ByteArray(32) { 1 }
        val s2c = ByteArray(32) { 2 }
        val macCipher = SessionCipher(s2c, c2s)
        val video = WindowVideoPacket.fragments(frame()).single()
        val server = ServerSocket(0)
        val serverThread = Thread {
            server.accept().use { socket ->
                val out = DataOutputStream(socket.getOutputStream())
                fun frameOut(bytes: ByteArray) {
                    out.writeInt(bytes.size)
                    out.write(bytes)
                }
                frameOut(WireCoding.encodeHandshake(HandshakeMessage.Authenticated))
                frameOut(macCipher.seal("""{"type":"windowEvent","body":{"type":"stopped","body":"requested"}}""".toByteArray()))
                frameOut(macCipher.seal(video))
                frameOut(macCipher.seal(WireCoding.encodeMessage(WireMessage.Pong(5))))
                out.flush()
                Thread.sleep(500)
            }
        }.apply { start() }

        val executor = Executors.newSingleThreadExecutor()
        val messages = LinkedBlockingQueue<Any>()
        val connection = SecureConnection(InetSocketAddress("127.0.0.1", server.localPort), executor)
        connection.onHandshake = { message ->
            assertEquals(HandshakeMessage.Authenticated, message)
            connection.upgrade(SessionCipher(c2s, s2c))
            messages.add(message)
        }
        connection.onMessage = { messages.add(it) }
        connection.onBinary = { messages.add(it) }
        connection.start()

        assertEquals(HandshakeMessage.Authenticated, messages.poll(5, TimeUnit.SECONDS))
        // Video goes straight to onBinary on the reader thread, so it may overtake JSON still queued on the
        // callback executor; JSON keeps its own order.
        val rest = List(3) { messages.poll(5, TimeUnit.SECONDS) ?: throw AssertionError("Timed out") }
        assertArrayEquals(video, rest.filterIsInstance<ByteArray>().single())
        assertEquals(
            listOf(WireMessage.WindowEvent(WindowHostEvent.Stopped(WindowStopReason.REQUESTED)), WireMessage.Pong(5)),
            rest.filterIsInstance<WireMessage>(),
        )
        executor.submit { connection.close() }.get()
        serverThread.join(2_000)
        server.close()
        executor.shutdown()
    }

    // endregion
}
