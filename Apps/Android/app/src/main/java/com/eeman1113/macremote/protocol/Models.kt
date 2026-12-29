package com.eeman1113.macremote.protocol

import java.util.UUID

/** Constants shared with the Mac host (mirror of MacRemoteKit `ProtocolInfo`). */
object ProtocolInfo {
    const val VERSION = 1
    const val SERVICE_TYPE = "_macremote._tcp"
    const val TXT_HOST_ID = "id"
    const val TXT_VERSION = "v"
    const val MAX_FRAME_SIZE = 1 shl 20
    const val MAX_TEXT_LENGTH = 1_000
    const val MAX_POINTER_DELTA = 4_000.0
}

enum class MouseButton(val wire: String) { LEFT("left"), RIGHT("right"), MIDDLE("middle") }

enum class ButtonAction(val wire: String) { CLICK("click"), DOWN("down"), UP("up") }

/** Modifier keys. On the wire they are a sorted array of names. */
enum class KeyModifier(val wire: String) {
    COMMAND("command"), CONTROL("control"), FUNCTION("function"), OPTION("option"), SHIFT("shift"),
}

/** Every action the phone can ask the Mac to perform. */
sealed class RemoteCommand(val type: String) {
    data object PlayPause : RemoteCommand("media.playPause")
    data object NextTrack : RemoteCommand("media.next")
    data object PreviousTrack : RemoteCommand("media.previous")
    data class Seek(val position: Double) : RemoteCommand("media.seek")

    data class SetVolume(val level: Double) : RemoteCommand("audio.setVolume")
    data class StepVolume(val delta: Double) : RemoteCommand("audio.stepVolume")
    data class SetMuted(val muted: Boolean) : RemoteCommand("audio.setMuted")
    data object ToggleMute : RemoteCommand("audio.toggleMute")

    data class MovePointer(val dx: Double, val dy: Double) : RemoteCommand("pointer.move")
    /**
     * Absolute position on a display, normalised to 0...1 (Window's tap-to-click). [display] is the
     * display's `CGDirectDisplayID`. Only send it to hosts that support `HostFeature.WINDOW`.
     */
    data class MovePointerTo(val display: Long, val x: Double, val y: Double) : RemoteCommand("pointer.moveTo")
    data class Button(val button: MouseButton, val action: ButtonAction) : RemoteCommand("pointer.button")
    data class Scroll(val dx: Double, val dy: Double) : RemoteCommand("pointer.scroll")

    data class Key(val code: Int, val modifiers: Set<KeyModifier> = emptySet()) : RemoteCommand("keyboard.key")
    data class TypeText(val text: String) : RemoteCommand("keyboard.text")

    data class LaunchApp(val bundleId: String) : RemoteCommand("app.launch")
    data class ActivateApp(val bundleId: String) : RemoteCommand("app.activate")
    /** Runs one entry from the app's [AppActions] menu. Only send it to hosts that support `HostFeature.APP_ACTIONS`. */
    data class AppAction(val bundleId: String, val actionId: String) : RemoteCommand("app.action")

    data object LockScreen : RemoteCommand("system.lock")
    data object Sleep : RemoteCommand("system.sleep")
    data object DisplaySleep : RemoteCommand("system.displaySleep")
    data class Brightness(val up: Boolean) : RemoteCommand("system.brightness")

    /** Pointer traffic is fire-and-forget. */
    val isHighFrequency: Boolean get() = this is MovePointer || this is Scroll
}

/** What the Mac is currently playing. */
data class NowPlaying(
    val appName: String,
    val bundleId: String,
    val title: String,
    val artist: String?,
    val album: String?,
    val isPlaying: Boolean,
    /** Seconds into the track at [sampledAtMs]. */
    val position: Double?,
    val duration: Double?,
    val canSeek: Boolean,
    val artworkId: String?,
    /** Mac wall clock, milliseconds since 1970. */
    val sampledAtMs: Double,
) {
    /** Position extrapolated to [nowMs] while playing. */
    fun estimatedPosition(nowMs: Long = System.currentTimeMillis()): Double? {
        val p = position ?: return null
        val elapsed = if (isPlaying) maxOf(0.0, (nowMs - sampledAtMs) / 1000.0) else 0.0
        val estimate = p + elapsed
        return duration?.let { minOf(estimate, it) } ?: estimate
    }
}

data class HostState(
    val hostName: String,
    val volume: Double?,
    val isMuted: Boolean?,
    val nowPlaying: NowPlaying?,
    val frontmostBundleId: String?,
    /** Accessibility granted on the Mac (media keys, pointer, keyboard). */
    val canPostEvents: Boolean,
    val playerHint: String?,
    /** Optional capabilities (see [HostFeature]). null on older hosts. */
    val features: List<String>? = null,
    /** Screen Recording granted on the Mac (needed for Window). null on older hosts. */
    val canCaptureScreen: Boolean? = null,
) {
    fun supports(feature: String): Boolean = features?.contains(feature) ?: false
}

class AppInfo(
    val bundleId: String,
    val name: String,
    val isRunning: Boolean,
    val canLaunch: Boolean,
    /** Small PNG icon. */
    val icon: ByteArray?,
)

class Artwork(val id: String, val jpeg: ByteArray)

data class RemoteError(val code: String, val message: String)

data class CommandEnvelope(
    val id: UUID = UUID.randomUUID(),
    val command: RemoteCommand,
    val wantsResponse: Boolean = !command.isHighFrequency,
)

/** Messages inside the encrypted channel. */
sealed class WireMessage {
    data class Command(val envelope: CommandEnvelope) : WireMessage()
    data class Response(val id: UUID, val error: RemoteError?) : WireMessage()
    data class State(val state: HostState) : WireMessage()
    class Apps(val apps: List<AppInfo>) : WireMessage()
    class ArtworkMessage(val artwork: Artwork) : WireMessage()
    data class Ping(val value: Long) : WireMessage()
    data class Pong(val value: Long) : WireMessage()
    data class Goodbye(val reason: String) : WireMessage()
    /** Window control, phone to Mac. Only sent to hosts that list `HostFeature.WINDOW`. */
    data class Window(val message: WindowClientMessage) : WireMessage()
    /** Window events, Mac to phone. */
    data class WindowEvent(val event: WindowHostEvent) : WireMessage()
    /** Send to Mac, phone to Mac. Only sent to hosts that list `HostFeature.FILES`. */
    data class FileOfferMessage(val offer: FileOffer) : WireMessage()
    data class FileChunkMessage(val chunk: FileChunk) : WireMessage()
    data class FileEndMessage(val end: FileEnd) : WireMessage()
    data class FileCancelMessage(val id: UUID) : WireMessage()
    /** Send to Mac, Mac to phone. */
    data class FileEventMessage(val event: FileEvent) : WireMessage()
    /** App actions, phone to Mac. Only sent to hosts that list `HostFeature.APP_ACTIONS`. */
    data class AppActionsRequestMessage(val request: AppActionsRequest) : WireMessage()
    /** App actions, Mac to phone, in reply to [AppActionsRequestMessage]. */
    data class AppActionsMessage(val actions: AppActions) : WireMessage()
}

/** Plaintext messages before the encrypted channel exists. */
sealed class HandshakeMessage {
    data class PairRequest(val protocolVersion: Int, val deviceId: UUID, val deviceName: String, val commitment: ByteArray) : HandshakeMessage()
    data class PairChallenge(val hostId: UUID, val hostName: String, val publicKey: ByteArray, val nonce: ByteArray) : HandshakeMessage()
    data class PairReveal(val publicKey: ByteArray, val nonce: ByteArray) : HandshakeMessage()
    data object PairConfirm : HandshakeMessage()
    data class PairResult(val accepted: Boolean) : HandshakeMessage()
    data class Hello(val protocolVersion: Int, val deviceId: UUID, val nonce: ByteArray) : HandshakeMessage()
    data class Challenge(val hostId: UUID, val hostName: String, val nonce: ByteArray, val proof: ByteArray) : HandshakeMessage()
    data class Finish(val proof: ByteArray) : HandshakeMessage()
    data object Authenticated : HandshakeMessage()
    data class Failure(val reason: String, val message: String) : HandshakeMessage()
}

/** macOS virtual key codes (kVK_*) for the keys the remote exposes. */
object MacKeyCode {
    const val RETURN = 0x24
    const val TAB = 0x30
    const val SPACE = 0x31
    const val DELETE = 0x33
    const val ESCAPE = 0x35
    const val FORWARD_DELETE = 0x75
    const val HOME = 0x73
    const val END = 0x77
    const val PAGE_UP = 0x74
    const val PAGE_DOWN = 0x79
    const val LEFT = 0x7B
    const val RIGHT = 0x7C
    const val DOWN = 0x7D
    const val UP = 0x7E

    val ansi: Map<Char, Int> = mapOf(
        'a' to 0x00, 's' to 0x01, 'd' to 0x02, 'f' to 0x03, 'h' to 0x04, 'g' to 0x05, 'z' to 0x06, 'x' to 0x07,
        'c' to 0x08, 'v' to 0x09, 'b' to 0x0B, 'q' to 0x0C, 'w' to 0x0D, 'e' to 0x0E, 'r' to 0x0F, 'y' to 0x10,
        't' to 0x11, '1' to 0x12, '2' to 0x13, '3' to 0x14, '4' to 0x15, '6' to 0x16, '5' to 0x17, '=' to 0x18,
        '9' to 0x19, '7' to 0x1A, '-' to 0x1B, '8' to 0x1C, '0' to 0x1D, ']' to 0x1E, 'o' to 0x1F, 'u' to 0x20,
        '[' to 0x21, 'i' to 0x22, 'p' to 0x23, 'l' to 0x25, 'j' to 0x26, '\'' to 0x27, 'k' to 0x28, ';' to 0x29,
        '\\' to 0x2A, ',' to 0x2B, '/' to 0x2C, 'n' to 0x2D, 'm' to 0x2E, '.' to 0x2F, '`' to 0x32, ' ' to 0x31,
    )

    /** Key code for a character on an ANSI layout, if it has one. */
    fun code(char: Char): Int? = ansi[char.lowercaseChar()]
}
