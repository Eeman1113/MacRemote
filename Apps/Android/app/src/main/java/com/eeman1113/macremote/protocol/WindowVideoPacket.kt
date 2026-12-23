package com.eeman1113.macremote.protocol

/** One encoded H.264 frame, as produced by the Mac's encoder. Mirror of MacRemoteKit `WindowVideoFrame`. */
class WindowVideoFrame(
    /** UInt32. */
    val streamId: Long,
    /** UInt32. */
    val sequence: Long,
    /** Host monotonic clock, microseconds (UInt64). Echoed back in acks to measure latency. */
    val captureTime: Long,
    val width: Int,
    val height: Int,
    val isKeyframe: Boolean,
    /** SPS and PPS NAL units (without start codes). Present on keyframes. */
    val parameterSets: List<ByteArray>,
    /** AVCC sample data: NAL units each prefixed with a 4-byte big-endian length. */
    val avcc: ByteArray,
)

/**
 * Binary wire format for video, carried inside the encrypted session (never as JSON).
 * Byte-for-byte the same as MacRemoteKit `WindowVideoPacket`.
 *
 * A decrypted session payload whose first byte is [MARKER] is a video fragment; JSON messages always
 * start with `{`. All integers are big-endian.
 *
 * ```
 * off size field
 *  0   1   marker (0x01)
 *  1   1   packet version (1)
 *  2   1   flags: bit 0 = keyframe
 *  3   1   reserved (0)
 *  4   4   stream ID
 *  8   4   sequence
 * 12   8   capture time (microseconds)
 * 20   2   width
 * 22   2   height
 * 24   2   fragment index
 * 26   2   fragment count
 * 28   4   total payload length
 * 32   ... fragment bytes
 * ```
 * The reassembled payload is: u8 parameter-set count, then each set as u16 length + bytes, then AVCC data.
 */
object WindowVideoPacket {
    const val MARKER: Byte = 0x01
    const val VERSION: Int = 1
    const val HEADER_LENGTH = 32
    const val MAX_FRAGMENT_PAYLOAD = 256 * 1024
    /** Upper bound for one reassembled frame. */
    const val MAX_FRAME_PAYLOAD = 16 * 1024 * 1024

    enum class Error { TOO_SHORT, BAD_MARKER, UNSUPPORTED_VERSION, BAD_FRAGMENT, TOO_LARGE, MALFORMED_PAYLOAD }

    class PacketException(val error: Error, message: String = error.name) : Exception(message)

    /** Whether a decrypted session payload is a video fragment rather than a JSON message. */
    fun isVideo(payload: ByteArray): Boolean = payload.isNotEmpty() && payload[0] == MARKER

    class Header(
        val isKeyframe: Boolean,
        val streamId: Long,
        val sequence: Long,
        val captureTime: Long,
        val width: Int,
        val height: Int,
        val fragmentIndex: Int,
        val fragmentCount: Int,
        val totalLength: Int,
    )

    // MARK: Encoding (used by tests; the phone never sends video)

    fun fragments(frame: WindowVideoFrame, maxFragmentPayload: Int = MAX_FRAGMENT_PAYLOAD): List<ByteArray> {
        if (frame.parameterSets.size > 255) throw PacketException(Error.MALFORMED_PAYLOAD)
        val payload = java.io.ByteArrayOutputStream()
        payload.write(frame.parameterSets.size)
        for (set in frame.parameterSets) {
            if (set.size > 0xFFFF) throw PacketException(Error.MALFORMED_PAYLOAD)
            payload.write(set.size ushr 8)
            payload.write(set.size and 0xFF)
            payload.write(set)
        }
        payload.write(frame.avcc)
        val bytes = payload.toByteArray()
        if (bytes.size > MAX_FRAME_PAYLOAD || frame.width > 0xFFFF || frame.height > 0xFFFF) throw PacketException(Error.TOO_LARGE)
        val count = maxOf(1, (bytes.size + maxFragmentPayload - 1) / maxFragmentPayload)
        if (count > 0xFFFF) throw PacketException(Error.TOO_LARGE)
        return (0 until count).map { index ->
            val start = index * maxFragmentPayload
            val end = minOf(start + maxFragmentPayload, bytes.size)
            val packet = ByteArray(HEADER_LENGTH + end - start)
            packet[0] = MARKER
            packet[1] = VERSION.toByte()
            packet[2] = if (frame.isKeyframe) 1 else 0
            packet[3] = 0
            putBE(packet, 4, frame.streamId, 4)
            putBE(packet, 8, frame.sequence, 4)
            putBE(packet, 12, frame.captureTime, 8)
            putBE(packet, 20, frame.width.toLong(), 2)
            putBE(packet, 22, frame.height.toLong(), 2)
            putBE(packet, 24, index.toLong(), 2)
            putBE(packet, 26, count.toLong(), 2)
            putBE(packet, 28, bytes.size.toLong(), 4)
            System.arraycopy(bytes, start, packet, HEADER_LENGTH, end - start)
            packet
        }
    }

    private fun putBE(target: ByteArray, offset: Int, value: Long, size: Int) {
        for (i in 0 until size) target[offset + i] = (value ushr (8 * (size - 1 - i))).toByte()
    }

    private fun readBE(source: ByteArray, offset: Int, size: Int): Long {
        var value = 0L
        for (i in 0 until size) value = (value shl 8) or (source[offset + i].toLong() and 0xFF)
        return value
    }

    // MARK: Decoding

    fun header(packet: ByteArray): Header {
        if (packet.size < HEADER_LENGTH) throw PacketException(Error.TOO_SHORT)
        if (packet[0] != MARKER) throw PacketException(Error.BAD_MARKER)
        val version = packet[1].toInt() and 0xFF
        if (version != VERSION) throw PacketException(Error.UNSUPPORTED_VERSION, "Unsupported packet version $version")
        val flags = packet[2].toInt() and 0xFF
        val header = Header(
            isKeyframe = flags and 1 != 0,
            streamId = readBE(packet, 4, 4),
            sequence = readBE(packet, 8, 4),
            captureTime = readBE(packet, 12, 8),
            width = readBE(packet, 20, 2).toInt(),
            height = readBE(packet, 22, 2).toInt(),
            fragmentIndex = readBE(packet, 24, 2).toInt(),
            fragmentCount = readBE(packet, 26, 2).toInt(),
            totalLength = readBE(packet, 28, 4).let { if (it > Int.MAX_VALUE) Int.MAX_VALUE else it.toInt() },
        )
        if (header.fragmentCount <= 0 || header.fragmentIndex >= header.fragmentCount) throw PacketException(Error.BAD_FRAGMENT)
        if (header.totalLength > MAX_FRAME_PAYLOAD) throw PacketException(Error.TOO_LARGE)
        return header
    }

    fun decodePayload(payload: ByteArray, length: Int, header: Header): WindowVideoFrame {
        var index = 0
        if (length < 1) throw PacketException(Error.TOO_SHORT)
        val setCount = payload[index++].toInt() and 0xFF
        val sets = ArrayList<ByteArray>(setCount)
        repeat(setCount) {
            if (length - index < 2) throw PacketException(Error.TOO_SHORT)
            val setLength = readBE(payload, index, 2).toInt()
            index += 2
            if (length - index < setLength) throw PacketException(Error.TOO_SHORT)
            sets.add(payload.copyOfRange(index, index + setLength))
            index += setLength
        }
        val avcc = payload.copyOfRange(index, length)
        if (!isValidAvcc(avcc)) throw PacketException(Error.MALFORMED_PAYLOAD)
        return WindowVideoFrame(header.streamId, header.sequence, header.captureTime, header.width, header.height,
            header.isKeyframe, sets, avcc)
    }

    /** Every NAL length must fit exactly inside the sample; a corrupt sample never reaches the decoder. */
    fun isValidAvcc(data: ByteArray): Boolean {
        if (data.isEmpty()) return false
        var index = 0
        while (index < data.size) {
            if (data.size - index < 4) return false
            val length = readBE(data, index, 4)
            index += 4
            if (length <= 0 || data.size - index < length) return false
            index += length.toInt()
        }
        return true
    }

    /**
     * AVCC to Annex-B: each 4-byte NAL length becomes a 00 00 00 01 start code. The output has the same
     * size as the input. Throws on malformed AVCC.
     */
    fun avccToAnnexB(avcc: ByteArray): ByteArray {
        val out = avcc.copyOf()
        writeAnnexB(avcc, out, 0)
        return out
    }

    /** Writes the Annex-B form of [avcc] into [target] at [offset]; returns the bytes written. */
    fun writeAnnexB(avcc: ByteArray, target: ByteArray, offset: Int): Int {
        if (!isValidAvcc(avcc)) throw PacketException(Error.MALFORMED_PAYLOAD)
        System.arraycopy(avcc, 0, target, offset, avcc.size)
        var index = 0
        while (index < avcc.size) {
            val length = readBE(avcc, index, 4).toInt()
            target[offset + index] = 0
            target[offset + index + 1] = 0
            target[offset + index + 2] = 0
            target[offset + index + 3] = 1
            index += 4 + length
        }
        return avcc.size
    }

    /** A parameter set with an Annex-B start code in front, for MediaCodec's csd-0 / csd-1. */
    fun withStartCode(vararg nals: ByteArray): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        for (nal in nals) {
            out.write(byteArrayOf(0, 0, 0, 1))
            out.write(nal)
        }
        return out.toByteArray()
    }

    /** H.264 NAL unit type (lower five bits of the first byte). */
    fun nalType(nal: ByteArray): Int = if (nal.isEmpty()) -1 else nal[0].toInt() and 0x1F
}

/**
 * Reassembles fragments into frames. Keeps at most one partial frame, so memory stays bounded.
 * Mirror of MacRemoteKit `WindowVideoReassembler`. Not thread-safe: use from one thread.
 */
class WindowVideoReassembler {
    private class Partial(val header: WindowVideoPacket.Header) {
        val buffer = ByteArray(header.totalLength)
        var filled = 0
        var received = 0
    }

    private var current: Partial? = null

    /** Frames abandoned because a newer frame started before they completed. */
    var abandonedFrames = 0
        private set

    /** Feeds one fragment; returns the frame once all of its fragments have arrived. */
    fun append(packet: ByteArray): WindowVideoFrame? {
        val header = WindowVideoPacket.header(packet)
        val bodyLength = packet.size - WindowVideoPacket.HEADER_LENGTH

        if (header.fragmentCount == 1) {
            if (bodyLength != header.totalLength) throw WindowVideoPacket.PacketException(WindowVideoPacket.Error.BAD_FRAGMENT)
            if (current != null) {
                abandonedFrames++
                current = null
            }
            val body = packet.copyOfRange(WindowVideoPacket.HEADER_LENGTH, packet.size)
            return WindowVideoPacket.decodePayload(body, body.size, header)
        }

        val existing = current
        if (existing != null && (existing.header.streamId != header.streamId || existing.header.sequence != header.sequence)) {
            abandonedFrames++
            current = null
        }
        if (current == null) {
            // A frame can only be joined from its first fragment.
            if (header.fragmentIndex != 0) return null
            current = Partial(header)
        }
        val state = current!!
        if (header.fragmentIndex != state.received || header.fragmentCount != state.header.fragmentCount ||
            header.totalLength != state.header.totalLength || state.filled + bodyLength > header.totalLength
        ) {
            current = null
            throw WindowVideoPacket.PacketException(WindowVideoPacket.Error.BAD_FRAGMENT)
        }
        System.arraycopy(packet, WindowVideoPacket.HEADER_LENGTH, state.buffer, state.filled, bodyLength)
        state.filled += bodyLength
        state.received++
        if (state.received == state.header.fragmentCount) {
            current = null
            if (state.filled != state.header.totalLength) throw WindowVideoPacket.PacketException(WindowVideoPacket.Error.BAD_FRAGMENT)
            return WindowVideoPacket.decodePayload(state.buffer, state.filled, state.header)
        }
        return null
    }

    fun reset() {
        current = null
    }
}
