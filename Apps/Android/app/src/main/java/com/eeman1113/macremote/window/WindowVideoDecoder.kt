package com.eeman1113.macremote.window

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import android.view.Surface
import com.eeman1113.macremote.diagnostics.AppLog
import com.eeman1113.macremote.protocol.WindowVideoFrame
import com.eeman1113.macremote.protocol.WindowVideoPacket
import java.nio.ByteBuffer

/**
 * Hardware H.264 decoding with MediaCodec in asynchronous mode, rendering straight to a Surface.
 * Mirror of MacRemoteKit `WindowVideoDecoder` (VideoToolbox on iOS).
 *
 * Confined to the thread of [handler]: call every method there, and codec callbacks arrive there too.
 * Frames must be fed in order. When the stream can't be decoded (lost frames, a bad sample, a codec
 * error), frames are dropped until the next keyframe and [onNeedsKeyframe] asks the Mac for one.
 */
class WindowVideoDecoder(private val handler: Handler) {
    /** A frame the codec finished decoding. */
    class Decoded(val streamId: Long, val sequence: Long, val captureTime: Long, val decodeMilliseconds: Double)

    private class InFlight(val streamId: Long, val sequence: Long, val captureTime: Long, val queuedAtNanos: Long)

    /** On the decode thread. */
    var onDecoded: ((Decoded) -> Unit)? = null
    /** On the decode thread. */
    var onNeedsKeyframe: ((Long) -> Unit)? = null

    private var codec: MediaCodec? = null
    private var parameterSets: List<ByteArray> = emptyList()
    private var configuredWidth = 0
    private var configuredHeight = 0
    private var streamId: Long? = null
    private var lastSequence: Long? = null
    private var waitingForKeyframe = true
    private var lastKeyframeRequest = 0L
    private val freeInputs = ArrayDeque<Int>()
    private val pending = ArrayDeque<WindowVideoFrame>()
    private val inFlight = LinkedHashMap<Long, InFlight>()
    private var lastPts = -1L
    /** Raised when a keyframe didn't fit the codec's input buffers; applied at the next configure. */
    private var requiredInputSize = 0
    private var scratch = ByteArray(0)

    private var surface: Surface? = null
    /** False while the output is the offscreen placeholder surface: decode, but don't render. */
    private var rendering = false

    @Volatile var decodedFrames = 0
        private set
    @Volatile var droppedFrames = 0
        private set

    /** Where decoded frames go. Switching viewers keeps the codec (and its reference frames) when possible. */
    fun setOutputSurface(target: Surface, render: Boolean) {
        rendering = render
        if (surface === target) return
        surface = target
        val codec = codec ?: return
        try {
            codec.setOutputSurface(target)
        } catch (e: Exception) {
            // Some decoders can't switch surfaces: start over from the next keyframe on the new one.
            AppLog.w(TAG, "setOutputSurface failed; recreating the decoder", e)
            releaseCodec()
            waitingForKeyframe = true
            streamId?.let { requestKeyframe(it) }
        }
    }

    /** Tears down the decoder; the next frame must be a keyframe. */
    fun reset() {
        releaseCodec()
        parameterSets = emptyList()
        configuredWidth = 0
        configuredHeight = 0
        lastSequence = null
        waitingForKeyframe = true
    }

    /** Releases everything, including the codec. The decoder can be used again afterwards. */
    fun release() {
        reset()
        surface = null
        rendering = false
    }

    fun decode(frame: WindowVideoFrame) {
        if (frame.streamId != streamId) {
            // New encoder on the Mac: start over from its first keyframe.
            reset()
            streamId = frame.streamId
        }
        val last = lastSequence
        if (last != null && frame.sequence != ((last + 1) and 0xFFFF_FFFFL) && !frame.isKeyframe) {
            waitingForKeyframe = true
        }
        lastSequence = frame.sequence

        if (frame.isKeyframe) {
            if (frame.parameterSets.isEmpty()) return needKeyframe(frame)
            val changed = !sameSets(frame.parameterSets, parameterSets) ||
                frame.width != configuredWidth || frame.height != configuredHeight
            if (changed || codec == null) {
                if (!configure(frame.parameterSets, frame.width, frame.height)) return needKeyframe(frame)
            }
            waitingForKeyframe = false
        } else if (waitingForKeyframe || codec == null) {
            return needKeyframe(frame)
        }

        if (frame.isKeyframe) {
            // Anything still queued belongs to the old picture; the keyframe replaces it.
            pending.clear()
        } else if (pending.size >= MAX_PENDING) {
            // The codec has stopped taking input: drop the backlog and resynchronise on a keyframe.
            AppLog.w(TAG, "Decoder backlog of ${pending.size} frames; waiting for a keyframe")
            droppedFrames += pending.size
            pending.clear()
            return needKeyframe(frame)
        }
        pending.addLast(frame)
        drain()
    }

    private fun drain() {
        while (freeInputs.isNotEmpty() && pending.isNotEmpty()) {
            val codec = codec ?: return
            val index = freeInputs.removeFirst()
            val frame = pending.removeFirst()
            if (!queue(codec, index, frame)) return
        }
    }

    /** Returns false if the codec was torn down. */
    private fun queue(codec: MediaCodec, index: Int, frame: WindowVideoFrame): Boolean {
        try {
            val buffer: ByteBuffer = codec.getInputBuffer(index) ?: run {
                needKeyframe(frame)
                return true
            }
            val size = frame.avcc.size
            if (size > buffer.capacity()) {
                requiredInputSize = size + size / 4
                AppLog.w(TAG, "Frame of $size bytes exceeds the input buffer (${buffer.capacity()}); reconfiguring")
                // Rebuild with room for frames this large (releasing the old codec returns the buffer).
                if (frame.isKeyframe && configure(parameterSets, frame.width, frame.height)) {
                    pending.addFirst(frame)
                } else {
                    releaseCodec()
                    needKeyframe(frame)
                }
                return false
            }
            if (scratch.size < size) scratch = ByteArray(size + size / 2)
            WindowVideoPacket.writeAnnexB(frame.avcc, scratch, 0)
            buffer.clear()
            buffer.put(scratch, 0, size)
            val pts = nextPts(frame.captureTime)
            inFlight[pts] = InFlight(frame.streamId, frame.sequence, frame.captureTime, System.nanoTime())
            while (inFlight.size > MAX_IN_FLIGHT) inFlight.remove(inFlight.keys.first())
            codec.queueInputBuffer(index, 0, size, pts, if (frame.isKeyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
            decodedFrames++
            return true
        } catch (e: WindowVideoPacket.PacketException) {
            needKeyframe(frame)
            return true
        } catch (e: Exception) {
            AppLog.w(TAG, "queueInputBuffer failed", e)
            codecFailed()
            return false
        }
    }

    /** Presentation times must increase; the capture time (microseconds) already does, almost always. */
    private fun nextPts(captureTime: Long): Long {
        val pts = maxOf(captureTime, lastPts + 1)
        lastPts = pts
        return pts
    }

    private fun needKeyframe(frame: WindowVideoFrame) {
        droppedFrames++
        waitingForKeyframe = true
        requestKeyframe(frame.streamId)
    }

    /** Don't spam the Mac while a keyframe is already on its way. */
    private fun requestKeyframe(streamId: Long) {
        val now = SystemClock.elapsedRealtime()
        if (lastKeyframeRequest != 0L && now - lastKeyframeRequest <= KEYFRAME_REQUEST_INTERVAL_MS) return
        lastKeyframeRequest = now
        onNeedsKeyframe?.invoke(streamId)
    }

    private fun codecFailed() {
        releaseCodec()
        waitingForKeyframe = true
        streamId?.let { requestKeyframe(it) }
    }

    private fun configure(sets: List<ByteArray>, width: Int, height: Int): Boolean {
        releaseCodec()
        val target = surface ?: return false
        val sps = sets.filter { WindowVideoPacket.nalType(it) == NAL_SPS }
        val pps = sets.filter { WindowVideoPacket.nalType(it) == NAL_PPS }
        // Fall back to position (SPS first, then PPS) if the NAL headers are unusual.
        val csd0 = if (sps.isNotEmpty()) sps else sets.take(1)
        val csd1 = if (pps.isNotEmpty()) pps else sets.drop(1)
        if (csd0.isEmpty() || csd1.isEmpty() || width <= 0 || height <= 0) return false

        val inputSize = maxOf(requiredInputSize, width * height, MIN_INPUT_SIZE)
        for (tuned in listOf(true, false)) {
            val format = MediaFormat.createVideoFormat(MIME, width, height).apply {
                setByteBuffer("csd-0", ByteBuffer.wrap(WindowVideoPacket.withStartCode(*csd0.toTypedArray())))
                setByteBuffer("csd-1", ByteBuffer.wrap(WindowVideoPacket.withStartCode(*csd1.toTypedArray())))
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, inputSize)
                if (tuned) {
                    // Real-time priority, and output as soon as a frame is decoded (no reorder buffering).
                    setInteger(MediaFormat.KEY_PRIORITY, 0)
                    setInteger(MediaFormat.KEY_OPERATING_RATE, OPERATING_RATE)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                }
            }
            var created: MediaCodec? = null
            try {
                created = MediaCodec.createDecoderByType(MIME)
                created.setCallback(Callback(created), handler)
                created.configure(format, target, null, 0)
                created.start()
                codec = created
                parameterSets = sets
                configuredWidth = width
                configuredHeight = height
                lastPts = -1L
                AppLog.i(TAG, "Decoder ${created.name} configured for ${width}x$height (input $inputSize, tuned=$tuned)")
                return true
            } catch (e: Exception) {
                AppLog.w(TAG, "Decoder configure failed (tuned=$tuned)", e)
                runCatching { created?.release() }
            }
        }
        return false
    }

    private fun releaseCodec() {
        val old = codec ?: return
        codec = null
        runCatching { old.stop() }
        runCatching { old.release() }
        freeInputs.clear()
        pending.clear()
        inFlight.clear()
    }

    private inner class Callback(private val owner: MediaCodec) : MediaCodec.Callback() {
        override fun onInputBufferAvailable(codec: MediaCodec, index: Int) {
            if (owner !== this@WindowVideoDecoder.codec) return
            freeInputs.addLast(index)
            drain()
        }

        override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
            if (owner !== this@WindowVideoDecoder.codec) return
            try {
                if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) {
                    codec.releaseOutputBuffer(index, false)
                    return
                }
                val meta = inFlight.remove(info.presentationTimeUs)
                // Entries older than this one were dropped inside the codec; forget them.
                val iterator = inFlight.keys.iterator()
                while (iterator.hasNext()) if (iterator.next() < info.presentationTimeUs) iterator.remove()
                codec.releaseOutputBuffer(index, rendering)
                if (meta != null) {
                    val ms = (System.nanoTime() - meta.queuedAtNanos) / 1_000_000.0
                    onDecoded?.invoke(Decoded(meta.streamId, meta.sequence, meta.captureTime, ms))
                }
            } catch (e: Exception) {
                AppLog.w(TAG, "releaseOutputBuffer failed", e)
                codecFailed()
            }
        }

        override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) {
            if (owner !== this@WindowVideoDecoder.codec) return
            AppLog.w(TAG, "Decoder error (recoverable=${e.isRecoverable}, transient=${e.isTransient})", e)
            codecFailed()
        }

        override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) = Unit
    }

    private fun sameSets(a: List<ByteArray>, b: List<ByteArray>): Boolean =
        a.size == b.size && a.indices.all { a[it].contentEquals(b[it]) }

    companion object {
        private const val TAG = "WindowDecoder"
        const val MIME = MediaFormat.MIMETYPE_VIDEO_AVC
        private const val NAL_SPS = 7
        private const val NAL_PPS = 8
        private const val MAX_PENDING = 8
        private const val MAX_IN_FLIGHT = 32
        private const val MIN_INPUT_SIZE = 512 * 1024
        private const val OPERATING_RATE = 120
        private const val KEYFRAME_REQUEST_INTERVAL_MS = 500L

        @Volatile private var cachedLimits: Pair<Int, Int>? = null

        /**
         * The largest frame (long edge, short edge) the device's AVC decoder accepts, capped at 4096x2304.
         * Prefers hardware decoders; falls back to 1920x1080 if nothing can be queried.
         */
        fun maxSupportedSize(): Pair<Int, Int> {
            cachedLimits?.let { return it }
            val result = runCatching { querySize() }.getOrNull() ?: (1920 to 1080)
            cachedLimits = result
            return result
        }

        private fun querySize(): Pair<Int, Int>? {
            val candidates = listOf(4096 to 2304, 3840 to 2160, 2560 to 1600, 2560 to 1440, 1920 to 1200, 1920 to 1080, 1280 to 720)
            val decoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { !it.isEncoder && it.supportedTypes.any { type -> type.equals(MIME, ignoreCase = true) } }
                .sortedBy { if (isHardware(it)) 0 else 1 }
            var best: Pair<Int, Int>? = null
            for (info in decoders) {
                val video = runCatching { info.getCapabilitiesForType(MIME).videoCapabilities }.getOrNull() ?: continue
                val fit = candidates.firstOrNull { (long, short) ->
                    video.isSizeSupported(long, short) || video.isSizeSupported(short, long)
                } ?: continue
                if (best == null || fit.first * fit.second > best.first * best.second) best = fit
                if (isHardware(info)) break
            }
            return best
        }

        private fun isHardware(info: MediaCodecInfo): Boolean =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) info.isHardwareAccelerated
            else !info.name.startsWith("OMX.google.") && !info.name.startsWith("c2.android.")
    }
}
