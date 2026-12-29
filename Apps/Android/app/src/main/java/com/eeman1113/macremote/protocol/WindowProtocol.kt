package com.eeman1113.macremote.protocol

// Window: a live, encrypted view of the Mac's screen. Mirror of MacRemoteKit `WindowProtocol.swift`.
//
// Control messages travel as ordinary JSON `WireMessage`s (`window` phone to Mac, `windowEvent` Mac to phone).
// Encoded video travels as binary `WindowVideoPacket`s inside the same encrypted session (see `SecureConnection`).
// A host advertises support with `HostFeature.WINDOW` in `HostState.features`; the phone must not send any
// Window message (or `pointer.moveTo`) to a host that doesn't list it, because older hosts close the session
// on unknown messages.

/** Optional capabilities a host advertises in `HostState.features`. */
object HostFeature {
    const val WINDOW = "window"
    /** Send to Mac (see `FileTransferProtocol.kt`). */
    const val FILES = "files"
    /** Long-press menus for apps (see `AppActionsProtocol.kt`). */
    const val APP_ACTIONS = "appActions"
}

/** Window protocol version, independent of the handshake version. */
object WindowProtocol {
    const val VERSION = 1
}

/** One display the Mac can stream. [id] is a `CGDirectDisplayID` (UInt32). */
data class WindowDisplay(
    val id: Long,
    val name: String,
    /** Size in points: the coordinate space for pointer commands. */
    val pointWidth: Int,
    val pointHeight: Int,
    /** Native size in pixels: the most detail the capture can deliver. */
    val pixelWidth: Int,
    val pixelHeight: Int,
    val isMain: Boolean,
)

/** What the phone can decode and how it wants the stream to start. */
data class WindowStartRequest(
    val protocolVersion: Int = WindowProtocol.VERSION,
    /** null = the Mac's main display. */
    val displayId: Long? = null,
    /** Largest frame the phone's decoder accepts (long and short edge, in pixels). */
    val maxLongEdge: Int,
    val maxShortEdge: Int,
)

/** The phone's current view of the stream, used for zoom-aware quality. */
data class WindowViewport(
    /** 1 = the whole display fits the viewer; larger = zoomed in. */
    val zoom: Double,
    /** Physical pixels the viewer uses to show the whole display at zoom 1 (its long edge). */
    val viewerLongEdgePixels: Int,
)

/** Receipt for one decoded frame. Drives backpressure and bitrate adaptation on the Mac. */
data class WindowFrameAck(
    val streamId: Long,
    val sequence: Long,
    /** Echo of the packet's capture timestamp (microseconds, host clock). */
    val captureTime: Long,
    /** Time the phone spent decoding, in milliseconds. */
    val decodeMilliseconds: Double,
)

/** Phone to Mac Window control messages. */
sealed class WindowClientMessage {
    data class Start(val request: WindowStartRequest) : WindowClientMessage()
    data object Stop : WindowClientMessage()
    data class SelectDisplay(val displayId: Long) : WindowClientMessage()
    data class Viewport(val viewport: WindowViewport) : WindowClientMessage()
    data class RequestKeyframe(val streamId: Long) : WindowClientMessage()
    data class Ack(val ack: WindowFrameAck) : WindowClientMessage()
}

/** The encoding currently in use. */
data class WindowStreamInfo(
    /** Changes whenever the decoder must be reset (new display, new resolution, encoder restart). */
    val streamId: Long,
    val display: WindowDisplay,
    val width: Int,
    val height: Int,
    val framesPerSecond: Int,
    val bitrate: Int,
    /** "overview" or "detail". */
    val mode: String,
)

/** Live numbers from the Mac's side of the stream (about once a second while streaming). */
data class WindowStreamStats(
    val captureFps: Double,
    val encodeFps: Double,
    val bitrate: Int,
    /** Acked bytes per second, in bits: what actually reached the phone. */
    val estimatedBandwidth: Int,
    /** Capture to decoded on the phone, measured from acks. */
    val latencyMilliseconds: Double,
    val skippedFrames: Int,
    val width: Int,
    val height: Int,
    val framesPerSecond: Int,
)

enum class WindowErrorCode(val wire: String) {
    /** Screen Recording isn't allowed for MacRemote Host. */
    PERMISSION_DENIED("permissionDenied"),
    DISPLAY_UNAVAILABLE("displayUnavailable"),
    ENCODER_FAILED("encoderFailed"),
    CAPTURE_FAILED("captureFailed"),
    UNSUPPORTED_VERSION("unsupportedVersion"),
    BUSY("busy"),
    ;

    companion object {
        fun fromWire(value: String): WindowErrorCode? = entries.firstOrNull { it.wire == value }
    }
}

data class WindowError(val code: WindowErrorCode, val message: String)

/** Why a stream stopped. */
enum class WindowStopReason(val wire: String) {
    REQUESTED("requested"),
    /** The Mac user pressed Stop in the menu bar. The phone shouldn't restart on its own. */
    STOPPED_ON_MAC("stoppedOnMac"),
    MAC_ASLEEP("macAsleep"),
    ERROR("error"),
    HOST_QUIT("hostQuit"),
    ;

    companion object {
        fun fromWire(value: String): WindowStopReason? = entries.firstOrNull { it.wire == value }
    }
}

/** Mac to phone Window events. */
sealed class WindowHostEvent {
    data class Displays(val displays: List<WindowDisplay>) : WindowHostEvent()
    /** Sent when streaming starts and whenever the encoding changes. */
    data class Configured(val info: WindowStreamInfo) : WindowHostEvent()
    data class Stats(val stats: WindowStreamStats) : WindowHostEvent()
    /** Capture is paused (Mac asleep, display gone) but will resume on its own. */
    data class Paused(val reason: String) : WindowHostEvent()
    data class Stopped(val reason: WindowStopReason) : WindowHostEvent()
    data class Error(val error: WindowError) : WindowHostEvent()
}
