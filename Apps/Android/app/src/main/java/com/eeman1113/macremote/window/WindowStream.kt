package com.eeman1113.macremote.window

import android.content.Context
import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.view.Surface
import com.eeman1113.macremote.diagnostics.AppLog
import com.eeman1113.macremote.protocol.WindowClientMessage
import com.eeman1113.macremote.protocol.WindowDisplay
import com.eeman1113.macremote.protocol.WindowError
import com.eeman1113.macremote.protocol.WindowFrameAck
import com.eeman1113.macremote.protocol.WindowHostEvent
import com.eeman1113.macremote.protocol.WindowStartRequest
import com.eeman1113.macremote.protocol.WindowStopReason
import com.eeman1113.macremote.protocol.WindowStreamInfo
import com.eeman1113.macremote.protocol.WindowStreamStats
import com.eeman1113.macremote.protocol.WindowVideoReassembler
import com.eeman1113.macremote.protocol.WindowViewport
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

/** Where the Window stream is in its lifecycle. */
sealed class WindowPhase {
    /** Viewer not open, or the user paused. */
    data object Idle : WindowPhase()
    data object Starting : WindowPhase()
    data object Streaming : WindowPhase()
    /** The Mac paused the stream (asleep, display change); it resumes on its own. */
    data class Paused(val reason: String) : WindowPhase()
    data class Failed(val error: WindowError) : WindowPhase()
}

enum class WindowQuality { GOOD, FAIR, POOR }

/** Rolling per-second samples of real stream numbers, for the sparklines. Newest last. */
data class WindowStatsHistory(
    val captureFps: List<Float> = emptyList(),
    val encodeFps: List<Float> = emptyList(),
    val decodeFps: List<Float> = emptyList(),
    val bitrate: List<Float> = emptyList(),
    val latency: List<Float> = emptyList(),
) {
    companion object {
        const val CAPACITY = 30

        fun List<Float>.appending(value: Float): List<Float> =
            if (size >= CAPACITY) drop(size - CAPACITY + 1) + value else this + value
    }
}

data class WindowUiState(
    val phase: WindowPhase = WindowPhase.Idle,
    val displays: List<WindowDisplay> = emptyList(),
    val info: WindowStreamInfo? = null,
    val hostStats: WindowStreamStats? = null,
    val decodeFps: Double = 0.0,
    val droppedFrames: Int = 0,
    val hasFrame: Boolean = false,
    /** The user tapped pause (or the Mac stopped sharing); the last frame stays on screen. */
    val isPausedByUser: Boolean = false,
    /** Sharing was stopped from the Mac's menu bar. */
    val stoppedOnMac: Boolean = false,
    /** The last frame as a bitmap, shown by a viewer that appears before its own first frame arrives. */
    val snapshot: Bitmap? = null,
    val history: WindowStatsHistory = WindowStatsHistory(),
    /** The viewer's latest zoom, as last reported to the Mac. */
    val viewport: WindowViewport? = null,
) {
    /** The display currently shown (or about to be). */
    val currentDisplay: WindowDisplay? get() = info?.display

    val isStreaming: Boolean get() = phase == WindowPhase.Streaming

    /** "Sharp 30 fps"-style summary for the quality badge, judged against what the phone shows. */
    val qualityLabel: String?
        get() {
            val info = info ?: return null
            if (phase != WindowPhase.Streaming) return null
            val tier = qualityTier(
                streamLongEdge = maxOf(info.width, info.height),
                displayLongEdge = maxOf(info.display.pixelWidth, info.display.pixelHeight),
                viewport = viewport,
            )
            return "$tier ${info.framesPerSecond} fps"
        }

    companion object {
        /**
         * Native: the stream carries every display pixel. Sharp: it has (almost) every pixel the viewer can
         * show at the current zoom. Reduced: less than that. Mirror of iOS `WindowStreamModel.qualityTier`.
         */
        fun qualityTier(streamLongEdge: Int, displayLongEdge: Int, viewport: WindowViewport?): String {
            if (streamLongEdge >= displayLongEdge) return "Native"
            val needed = (viewport?.viewerLongEdgePixels ?: 1200).toDouble() * maxOf(1.0, viewport?.zoom ?: 1.0)
            return if (streamLongEdge.toDouble() >= minOf(needed, displayLongEdge.toDouble()) * 0.95) "Sharp" else "Reduced"
        }
    }

    val quality: WindowQuality
        get() {
            val stats = hostStats ?: return WindowQuality.FAIR
            if (stats.latencyMilliseconds > 400 || (decodeFps < stats.framesPerSecond * 0.4 && stats.captureFps > 5)) return WindowQuality.POOR
            if (stats.latencyMilliseconds > 150) return WindowQuality.FAIR
            return WindowQuality.GOOD
        }
}

/**
 * Window on the phone: stream lifecycle, decoding and viewer state. Mirror of the iOS `WindowStreamModel`.
 *
 * Owned by `RemoteClient`, so the viewer shares the one authenticated session with Trackpad, Keyboard and
 * Controls. Every public method runs on the main thread except [receive], which the connection calls on its
 * reader thread. Reassembly and decoding run on a dedicated thread; only finished frames touch the main thread.
 */
class WindowStream(context: Context) {
    private val appContext = context.applicationContext
    private val scope: CoroutineScope = MainScope()
    private val main = Handler(Looper.getMainLooper())

    private val _state = MutableStateFlow(WindowUiState())
    val state: StateFlow<WindowUiState> = _state.asStateFlow()
    private val phase: WindowPhase get() = _state.value.phase

    var send: ((WindowClientMessage) -> Unit)? = null
    var canSend: (() -> Boolean)? = null

    /** Screens currently showing the stream (the Window tab, the Trackpad tab's preview). */
    private val visibleViewers = HashSet<String>()
    private val isViewerVisible: Boolean get() = visibleViewers.isNotEmpty()
    private var stopJob: Job? = null
    private var selectedDisplayId: Long? = null
    private var lastViewport: WindowViewport? = null
    private var viewportJob: Job? = null
    private var statsJob: Job? = null
    private var decodedThisSecond = 0

    // Decode thread: reassembler, decoder and codec callbacks live here.
    private val decodeThread = HandlerThread("MacRemote-window", Process.THREAD_PRIORITY_DISPLAY).apply { start() }
    private val decodeHandler = Handler(decodeThread.looper)
    private val reassembler = WindowVideoReassembler()
    private val decoder = WindowVideoDecoder(decodeHandler)
    @Volatile private var abandonedFrames = 0
    /** Read on the reader thread: whether video packets are wanted right now. */
    @Volatile private var accepting = false
    @Volatile private var currentStreamId: Long? = null

    /** Offscreen target while no viewer is attached, so the codec always has a valid surface. */
    private val placeholderTexture = SurfaceTexture(false).apply { setDefaultBufferSize(16, 16) }
    private val placeholderSurface = Surface(placeholderTexture)

    private class Viewer(val id: String, val surface: Surface, val snapshot: () -> Bitmap?)
    /** Attached viewer surfaces in attach order; the last one receives frames. */
    private val viewers = ArrayList<Viewer>()

    private val powerManager = appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
    private var thermalListener: Any? = null

    init {
        decoder.onDecoded = { decoded -> main.post { decoded(decoded) } }
        decoder.onNeedsKeyframe = { streamId -> main.post { send?.invoke(WindowClientMessage.RequestKeyframe(streamId)) } }
        decodeHandler.post { decoder.setOutputSurface(placeholderSurface, render = false) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && powerManager != null) {
            val listener = PowerManager.OnThermalStatusChangedListener { thermalStateChanged() }
            powerManager.addThermalStatusListener(appContext.mainExecutor, listener)
            thermalListener = listener
        }
    }

    // MARK: Viewer lifecycle

    /**
     * A screen showing the stream became visible or hidden. Streams while any is visible, with a short
     * grace period so a quick tab switch doesn't restart the stream.
     */
    fun setViewerVisible(visible: Boolean, viewer: String) {
        if (visible) visibleViewers.add(viewer) else visibleViewers.remove(viewer)
        stopJob?.cancel()
        if (isViewerVisible) {
            if (!_state.value.isPausedByUser) startIfPossible()
        } else {
            stopJob = scope.launch {
                delay(STOP_GRACE_MS)
                if (!isViewerVisible) stopStreaming()
            }
        }
    }

    /**
     * A viewer's surface is ready. The newest attached viewer receives frames; it shows the last decoded
     * frame right away ([WindowUiState.snapshot]) and a fresh keyframe is requested for it.
     */
    fun attachSurface(viewer: String, surface: Surface, snapshot: () -> Bitmap?) {
        val previous = viewers.lastOrNull()
        viewers.removeAll { it.id == viewer }
        if (previous != null && previous.id != viewer) captureSnapshot(previous)
        viewers.add(Viewer(viewer, surface, snapshot))
        decodeHandler.post { decoder.setOutputSurface(surface, render = true) }
        val streamId = currentStreamId
        if (streamId != null && _state.value.hasFrame && (phase == WindowPhase.Streaming || phase == WindowPhase.Starting)) {
            // A static Mac screen sends no new frames; ask for one so the new viewer has a live picture.
            send?.invoke(WindowClientMessage.RequestKeyframe(streamId))
        }
    }

    /**
     * A viewer's surface is about to be destroyed. Blocks briefly until the decoder has moved off it, so
     * the codec never renders into a dead surface.
     */
    fun detachSurface(viewer: String) {
        val index = viewers.indexOfFirst { it.id == viewer }
        if (index < 0) return
        val wasActive = index == viewers.lastIndex
        val removed = viewers.removeAt(index)
        if (!wasActive) return
        captureSnapshot(removed)
        val next = viewers.lastOrNull()
        val done = CountDownLatch(1)
        decodeHandler.post {
            if (next != null) decoder.setOutputSurface(next.surface, render = true)
            else decoder.setOutputSurface(placeholderSurface, render = false)
            done.countDown()
        }
        runCatching { done.await(SURFACE_SWITCH_TIMEOUT_MS, TimeUnit.MILLISECONDS) }
    }

    /** Whether [viewer] is the one currently receiving frames (only that one drives stream quality). */
    fun isActiveViewer(viewer: String): Boolean = viewers.lastOrNull()?.id == viewer

    private fun captureSnapshot(viewer: Viewer) {
        if (!_state.value.hasFrame) return
        val bitmap = runCatching { viewer.snapshot() }.getOrNull() ?: return
        _state.update { it.copy(snapshot = bitmap) }
    }

    fun togglePause() {
        _state.update { it.copy(stoppedOnMac = false, isPausedByUser = !it.isPausedByUser) }
        if (_state.value.isPausedByUser) stopStreaming() else startIfPossible()
    }

    fun select(display: WindowDisplay) {
        selectedDisplayId = display.id
        when (phase) {
            WindowPhase.Streaming, WindowPhase.Starting, is WindowPhase.Paused -> {
                send?.invoke(WindowClientMessage.SelectDisplay(display.id))
                setPhase(WindowPhase.Starting)
            }
            WindowPhase.Idle, is WindowPhase.Failed -> {
                // Nothing is running on the Mac; start fresh on the chosen display.
                setPhase(WindowPhase.Idle)
                startIfPossible()
            }
        }
    }

    fun retry() {
        if (phase is WindowPhase.Failed) setPhase(WindowPhase.Idle)
        startIfPossible()
    }

    /** The session (re)authenticated and the host supports Window: resume if a viewer is open. */
    fun connectionEstablished() {
        if (isViewerVisible && !_state.value.isPausedByUser) startIfPossible()
    }

    /** The session dropped. Keep the last frame visible; the client reconnects on its own. */
    fun connectionLost() {
        if (phase != WindowPhase.Idle && phase !is WindowPhase.Failed) setPhase(WindowPhase.Idle)
        resetDecoding(releaseCodec = true)
        statsJob?.cancel()
        viewportJob?.cancel()
    }

    private fun setPhase(newPhase: WindowPhase) {
        _state.update { it.copy(phase = newPhase) }
        accepting = newPhase == WindowPhase.Streaming || newPhase == WindowPhase.Starting
    }

    private fun startIfPossible() {
        if (canSend?.invoke() != true) return
        if (phase == WindowPhase.Starting || phase == WindowPhase.Streaming) return
        resetDecoding(releaseCodec = false)
        setPhase(WindowPhase.Starting)
        val (long, short) = decoderLimits()
        send?.invoke(WindowClientMessage.Start(WindowStartRequest(displayId = selectedDisplayId, maxLongEdge = long, maxShortEdge = short)))
        lastViewport?.let { send?.invoke(WindowClientMessage.Viewport(it)) }
        startStats()
    }

    private fun stopStreaming() {
        if (canSend?.invoke() == true && phase != WindowPhase.Idle) send?.invoke(WindowClientMessage.Stop)
        setPhase(WindowPhase.Idle)
        statsJob?.cancel()
        resetDecoding(releaseCodec = true)
    }

    private fun resetDecoding(releaseCodec: Boolean) {
        decodeHandler.post {
            reassembler.reset()
            decoder.reset()
        }
        if (releaseCodec) currentStreamId = null
    }

    /** The device decodes up to its AVC decoder's limit (at most 4096x2304); under thermal pressure, ask for less. */
    private fun decoderLimits(): Pair<Int, Int> {
        val (long, short) = WindowVideoDecoder.maxSupportedSize()
        val hot = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            (powerManager?.currentThermalStatus ?: PowerManager.THERMAL_STATUS_NONE) >= PowerManager.THERMAL_STATUS_SEVERE
        return if (hot) minOf(long, 1920) to minOf(short, 1080) else long to short
    }

    private fun thermalStateChanged() {
        if (phase != WindowPhase.Streaming) return
        AppLog.i(TAG, "Thermal status changed; renegotiating stream limits")
        val (long, short) = decoderLimits()
        send?.invoke(WindowClientMessage.Start(WindowStartRequest(
            displayId = _state.value.currentDisplay?.id, maxLongEdge = long, maxShortEdge = short)))
    }

    // MARK: Viewport (zoom-aware quality)

    /** Called as the user zooms. Sent at most every 300 ms. */
    fun updateViewport(zoom: Double, viewerLongEdgePixels: Int) {
        val viewport = WindowViewport((zoom * 100).roundToInt() / 100.0, viewerLongEdgePixels)
        if (viewport == lastViewport) return
        lastViewport = viewport
        _state.update { it.copy(viewport = viewport) }
        viewportJob?.cancel()
        viewportJob = scope.launch {
            delay(VIEWPORT_THROTTLE_MS)
            if (phase == WindowPhase.Streaming || phase == WindowPhase.Starting) send?.invoke(WindowClientMessage.Viewport(viewport))
        }
    }

    // MARK: Incoming

    fun handle(event: WindowHostEvent) {
        when (event) {
            is WindowHostEvent.Displays -> _state.update { it.copy(displays = event.displays) }
            is WindowHostEvent.Configured -> {
                currentStreamId = event.info.streamId
                _state.update { it.copy(info = event.info) }
                if (phase != WindowPhase.Idle) setPhase(WindowPhase.Streaming)
            }
            is WindowHostEvent.Stats -> {
                val stats = event.stats
                _state.update {
                    with(WindowStatsHistory) {
                        it.copy(hostStats = stats, history = it.history.copy(
                            captureFps = it.history.captureFps.appending(stats.captureFps.toFloat()),
                            encodeFps = it.history.encodeFps.appending(stats.encodeFps.toFloat()),
                            decodeFps = it.history.decodeFps.appending(it.decodeFps.toFloat()),
                            bitrate = it.history.bitrate.appending(stats.bitrate.toFloat()),
                            latency = it.history.latency.appending(stats.latencyMilliseconds.toFloat()),
                        ))
                    }
                }
            }
            is WindowHostEvent.Paused -> if (phase != WindowPhase.Idle) setPhase(WindowPhase.Paused(event.reason))
            is WindowHostEvent.Stopped -> when (event.reason) {
                WindowStopReason.HOST_QUIT -> setPhase(WindowPhase.Paused("MacRemote Host quit on the Mac."))
                WindowStopReason.STOPPED_ON_MAC -> {
                    // The Mac user stopped it: stay stopped until someone resumes on the phone.
                    _state.update { it.copy(isPausedByUser = true, stoppedOnMac = true) }
                    setPhase(WindowPhase.Idle)
                    statsJob?.cancel()
                    resetDecoding(releaseCodec = true)
                }
                // The echo of an earlier stop arriving after a new start; the new stream is on its way.
                WindowStopReason.REQUESTED -> if (phase != WindowPhase.Starting) setPhase(WindowPhase.Idle)
                else -> setPhase(WindowPhase.Idle)
            }
            is WindowHostEvent.Error -> {
                AppLog.w(TAG, "Window error ${event.error.code}: ${event.error.message}")
                setPhase(WindowPhase.Failed(event.error))
            }
        }
    }

    /** One decrypted binary payload from the session. Called on the connection's reader thread. */
    fun receive(packet: ByteArray) {
        if (!accepting) return
        decodeHandler.post {
            if (!accepting) return@post
            try {
                val frame = reassembler.append(packet) ?: return@post
                decoder.decode(frame)
            } catch (e: Exception) {
                AppLog.w(TAG, "Bad video packet: ${e.message}")
                reassembler.reset()
                val streamId = currentStreamId
                if (streamId != null) main.post { send?.invoke(WindowClientMessage.RequestKeyframe(streamId)) }
            } finally {
                abandonedFrames = reassembler.abandonedFrames
            }
        }
    }

    private fun decoded(frame: WindowVideoDecoder.Decoded) {
        if (phase != WindowPhase.Streaming && phase != WindowPhase.Starting) return
        // Every decoded frame is acknowledged: it drives backpressure and bitrate on the Mac.
        send?.invoke(WindowClientMessage.Ack(WindowFrameAck(frame.streamId, frame.sequence, frame.captureTime, frame.decodeMilliseconds)))
        decodedThisSecond++
        if (!_state.value.hasFrame) _state.update { it.copy(hasFrame = true) }
    }

    private fun startStats() {
        statsJob?.cancel()
        decodedThisSecond = 0
        statsJob = scope.launch {
            while (isActive) {
                delay(1_000)
                val fps = decodedThisSecond.toDouble()
                decodedThisSecond = 0
                val dropped = decoder.droppedFrames + abandonedFrames
                _state.update { if (it.decodeFps != fps || it.droppedFrames != dropped) it.copy(decodeFps = fps, droppedFrames = dropped) else it }
            }
        }
    }

    private companion object {
        const val TAG = "Window"
        const val STOP_GRACE_MS = 4_000L
        const val VIEWPORT_THROTTLE_MS = 300L
        const val SURFACE_SWITCH_TIMEOUT_MS = 500L
    }
}
