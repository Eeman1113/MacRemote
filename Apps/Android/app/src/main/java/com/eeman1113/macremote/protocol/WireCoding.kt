package com.eeman1113.macremote.protocol

import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64
import java.util.UUID

/**
 * JSON encoding matching MacRemoteKit's `WireCoding`: Swift `Codable` with base64 `Data`,
 * milliseconds-since-1970 dates, uppercase UUID strings and absent keys for nil optionals.
 */
object WireCoding {
    class DecodingException(message: String) : Exception(message)

    // MARK: Helpers

    private fun b64(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
    private fun unb64(text: String): ByteArray = Base64.getDecoder().decode(text)
    private fun uuid(text: String): UUID = UUID.fromString(text)
    private fun uuidString(id: UUID): String = id.toString().uppercase()

    private fun JSONObject.optStringOrNull(key: String): String? = if (has(key) && !isNull(key)) getString(key) else null
    private fun JSONObject.optDoubleOrNull(key: String): Double? = if (has(key) && !isNull(key)) getDouble(key) else null
    private fun JSONObject.optBoolOrNull(key: String): Boolean? = if (has(key) && !isNull(key)) getBoolean(key) else null
    private fun JSONObject.optObjectOrNull(key: String): JSONObject? = if (has(key) && !isNull(key)) getJSONObject(key) else null
    private fun JSONObject.optArrayOrNull(key: String): JSONArray? = if (has(key) && !isNull(key)) getJSONArray(key) else null

    private fun tagged(type: String, body: Any? = null): JSONObject = JSONObject().apply {
        put("type", type)
        if (body != null) put("body", body)
    }

    // MARK: Handshake

    fun encodeHandshake(message: HandshakeMessage): ByteArray {
        val json = when (message) {
            is HandshakeMessage.PairRequest -> tagged("pairRequest", JSONObject().apply {
                put("protocolVersion", message.protocolVersion)
                put("deviceID", uuidString(message.deviceId))
                put("deviceName", message.deviceName)
                put("commitment", b64(message.commitment))
            })
            is HandshakeMessage.PairChallenge -> tagged("pairChallenge", JSONObject().apply {
                put("hostID", uuidString(message.hostId))
                put("hostName", message.hostName)
                put("publicKey", b64(message.publicKey))
                put("nonce", b64(message.nonce))
            })
            is HandshakeMessage.PairReveal -> tagged("pairReveal", JSONObject().apply {
                put("publicKey", b64(message.publicKey))
                put("nonce", b64(message.nonce))
            })
            HandshakeMessage.PairConfirm -> tagged("pairConfirm")
            is HandshakeMessage.PairResult -> tagged("pairResult", message.accepted)
            is HandshakeMessage.Hello -> tagged("hello", JSONObject().apply {
                put("protocolVersion", message.protocolVersion)
                put("deviceID", uuidString(message.deviceId))
                put("nonce", b64(message.nonce))
            })
            is HandshakeMessage.Challenge -> tagged("challenge", JSONObject().apply {
                put("hostID", uuidString(message.hostId))
                put("hostName", message.hostName)
                put("nonce", b64(message.nonce))
                put("proof", b64(message.proof))
            })
            is HandshakeMessage.Finish -> tagged("finish", JSONObject().put("proof", b64(message.proof)))
            HandshakeMessage.Authenticated -> tagged("authenticated")
            is HandshakeMessage.Failure -> tagged("failure", JSONObject().put("reason", message.reason).put("message", message.message))
        }
        return json.toString().toByteArray(Charsets.UTF_8)
    }

    fun decodeHandshake(data: ByteArray): HandshakeMessage {
        val json = JSONObject(String(data, Charsets.UTF_8))
        return when (val type = json.getString("type")) {
            "pairRequest" -> json.getJSONObject("body").let {
                HandshakeMessage.PairRequest(it.getInt("protocolVersion"), uuid(it.getString("deviceID")),
                    it.getString("deviceName"), unb64(it.getString("commitment")))
            }
            "pairChallenge" -> json.getJSONObject("body").let {
                HandshakeMessage.PairChallenge(uuid(it.getString("hostID")), it.getString("hostName"),
                    unb64(it.getString("publicKey")), unb64(it.getString("nonce")))
            }
            "pairReveal" -> json.getJSONObject("body").let {
                HandshakeMessage.PairReveal(unb64(it.getString("publicKey")), unb64(it.getString("nonce")))
            }
            "pairConfirm" -> HandshakeMessage.PairConfirm
            "pairResult" -> HandshakeMessage.PairResult(json.getBoolean("body"))
            "hello" -> json.getJSONObject("body").let {
                HandshakeMessage.Hello(it.getInt("protocolVersion"), uuid(it.getString("deviceID")), unb64(it.getString("nonce")))
            }
            "challenge" -> json.getJSONObject("body").let {
                HandshakeMessage.Challenge(uuid(it.getString("hostID")), it.getString("hostName"),
                    unb64(it.getString("nonce")), unb64(it.getString("proof")))
            }
            "finish" -> HandshakeMessage.Finish(unb64(json.getJSONObject("body").getString("proof")))
            "authenticated" -> HandshakeMessage.Authenticated
            "failure" -> json.getJSONObject("body").let {
                HandshakeMessage.Failure(it.getString("reason"), it.getString("message"))
            }
            else -> throw DecodingException("Unknown handshake message $type")
        }
    }

    // MARK: Commands

    fun encodeCommand(command: RemoteCommand): JSONObject = JSONObject().apply {
        put("type", command.type)
        when (command) {
            RemoteCommand.PlayPause, RemoteCommand.NextTrack, RemoteCommand.PreviousTrack, RemoteCommand.ToggleMute,
            RemoteCommand.LockScreen, RemoteCommand.Sleep, RemoteCommand.DisplaySleep -> Unit
            is RemoteCommand.Seek -> put("position", command.position)
            is RemoteCommand.SetVolume -> put("level", command.level)
            is RemoteCommand.StepVolume -> put("delta", command.delta)
            is RemoteCommand.SetMuted -> put("muted", command.muted)
            is RemoteCommand.MovePointer -> { put("dx", command.dx); put("dy", command.dy) }
            is RemoteCommand.MovePointerTo -> { put("display", command.display); put("x", command.x); put("y", command.y) }
            is RemoteCommand.Scroll -> { put("dx", command.dx); put("dy", command.dy) }
            is RemoteCommand.Button -> { put("button", command.button.wire); put("action", command.action.wire) }
            is RemoteCommand.Key -> {
                put("code", command.code)
                put("modifiers", JSONArray(command.modifiers.map { it.wire }.sorted()))
            }
            is RemoteCommand.TypeText -> put("text", command.text)
            is RemoteCommand.LaunchApp -> put("bundleID", command.bundleId)
            is RemoteCommand.ActivateApp -> put("bundleID", command.bundleId)
            is RemoteCommand.AppAction -> { put("bundleID", command.bundleId); put("actionID", command.actionId) }
            is RemoteCommand.Brightness -> put("up", command.up)
        }
    }

    // MARK: Session messages

    fun encodeMessage(message: WireMessage): ByteArray {
        // Chunks are large and frequent: build them directly (base64 and an uppercase UUID never need escaping).
        if (message is WireMessage.FileChunkMessage) return encodeFileChunk(message.chunk)
        val json = when (message) {
            is WireMessage.Command -> tagged("command", JSONObject().apply {
                put("id", uuidString(message.envelope.id))
                put("command", encodeCommand(message.envelope.command))
                put("wantsResponse", message.envelope.wantsResponse)
            })
            is WireMessage.Ping -> tagged("ping", message.value)
            is WireMessage.Pong -> tagged("pong", message.value)
            is WireMessage.Goodbye -> tagged("goodbye", message.reason)
            is WireMessage.Response -> tagged("response", JSONObject().apply {
                put("id", uuidString(message.id))
                message.error?.let { put("error", JSONObject().put("code", it.code).put("message", it.message)) }
            })
            is WireMessage.Window -> tagged("window", encodeWindowClientMessage(message.message))
            is WireMessage.FileOfferMessage -> tagged("fileOffer", encodeFileOffer(message.offer))
            is WireMessage.FileEndMessage -> tagged("fileEnd", JSONObject().apply {
                put("id", uuidString(message.end.id))
                put("sha256", b64(message.end.sha256))
            })
            is WireMessage.FileCancelMessage -> tagged("fileCancel", JSONObject().put("id", uuidString(message.id)))
            is WireMessage.FileChunkMessage -> error("handled above")
            is WireMessage.AppActionsRequestMessage -> tagged("appActionsRequest", JSONObject().apply {
                put("bundleID", message.request.bundleId)
                put("requestID", uuidString(message.request.requestId))
            })
            is WireMessage.State, is WireMessage.Apps, is WireMessage.ArtworkMessage, is WireMessage.WindowEvent,
            is WireMessage.FileEventMessage, is WireMessage.AppActionsMessage ->
                throw IllegalArgumentException("The phone never sends ${message::class.simpleName}")
        }
        return json.toString().toByteArray(Charsets.UTF_8)
    }

    fun decodeMessage(data: ByteArray): WireMessage {
        val json = JSONObject(String(data, Charsets.UTF_8))
        return when (val type = json.getString("type")) {
            "response" -> json.getJSONObject("body").let { body ->
                WireMessage.Response(uuid(body.getString("id")), body.optObjectOrNull("error")?.let {
                    RemoteError(it.getString("code"), it.getString("message"))
                })
            }
            "state" -> WireMessage.State(decodeHostState(json.getJSONObject("body")))
            "apps" -> {
                val array = json.getJSONArray("body")
                WireMessage.Apps((0 until array.length()).map { i ->
                    val app = array.getJSONObject(i)
                    AppInfo(app.getString("bundleID"), app.getString("name"), app.getBoolean("isRunning"),
                        app.getBoolean("canLaunch"), app.optStringOrNull("icon")?.let(::unb64))
                })
            }
            "artwork" -> json.getJSONObject("body").let {
                WireMessage.ArtworkMessage(Artwork(it.getString("id"), unb64(it.getString("jpeg"))))
            }
            "ping" -> WireMessage.Ping(json.getLong("body"))
            "pong" -> WireMessage.Pong(json.getLong("body"))
            "goodbye" -> WireMessage.Goodbye(json.getString("body"))
            "windowEvent" -> WireMessage.WindowEvent(decodeWindowHostEvent(json.getJSONObject("body")))
            "fileEvent" -> WireMessage.FileEventMessage(decodeFileEvent(json.getJSONObject("body")))
            "appActions" -> WireMessage.AppActionsMessage(decodeAppActions(json.getJSONObject("body")))
            "appActionsRequest" -> throw DecodingException("The Mac never sends $type")
            "fileOffer", "fileChunk", "fileEnd", "fileCancel" -> throw DecodingException("The Mac never sends $type")
            "command" -> throw DecodingException("The Mac never sends commands")
            "window" -> throw DecodingException("The Mac never sends window control messages")
            else -> throw DecodingException("Unknown message $type")
        }
    }

    fun decodeHostState(json: JSONObject): HostState = HostState(
        hostName = json.getString("hostName"),
        volume = json.optDoubleOrNull("volume"),
        isMuted = json.optBoolOrNull("isMuted"),
        nowPlaying = json.optObjectOrNull("nowPlaying")?.let { np ->
            NowPlaying(
                appName = np.getString("appName"),
                bundleId = np.getString("bundleID"),
                title = np.getString("title"),
                artist = np.optStringOrNull("artist"),
                album = np.optStringOrNull("album"),
                isPlaying = np.getBoolean("isPlaying"),
                position = np.optDoubleOrNull("position"),
                duration = np.optDoubleOrNull("duration"),
                canSeek = np.optBoolean("canSeek", false),
                artworkId = np.optStringOrNull("artworkID"),
                sampledAtMs = np.optDoubleOrNull("sampledAt") ?: System.currentTimeMillis().toDouble(),
            )
        },
        frontmostBundleId = json.optStringOrNull("frontmostBundleID"),
        canPostEvents = json.optObjectOrNull("permissions")?.optBoolean("canPostEvents", true) ?: true,
        playerHint = json.optStringOrNull("playerHint"),
        features = json.optArrayOrNull("features")?.let { array -> (0 until array.length()).map { array.getString(it) } },
        canCaptureScreen = json.optObjectOrNull("permissions")?.optBoolOrNull("canCaptureScreen"),
    )

    // MARK: Window

    /** UInt32 values travel as plain JSON numbers; read them as Long so the full range survives. */
    private fun JSONObject.getUInt32(key: String): Long {
        val value = getLong(key)
        if (value < 0 || value > 0xFFFF_FFFFL) throw DecodingException("$key out of range")
        return value
    }

    private fun JSONObject.getUInt64(key: String): Long {
        val value = getLong(key)
        if (value < 0) throw DecodingException("$key out of range")
        return value
    }

    private fun bodyUInt32(json: JSONObject): Long {
        val value = json.getLong("body")
        if (value < 0 || value > 0xFFFF_FFFFL) throw DecodingException("body out of range")
        return value
    }

    fun encodeWindowDisplay(display: WindowDisplay): JSONObject = JSONObject().apply {
        put("id", display.id)
        put("name", display.name)
        put("pointWidth", display.pointWidth)
        put("pointHeight", display.pointHeight)
        put("pixelWidth", display.pixelWidth)
        put("pixelHeight", display.pixelHeight)
        put("isMain", display.isMain)
    }

    fun decodeWindowDisplay(json: JSONObject): WindowDisplay = WindowDisplay(
        id = json.getUInt32("id"),
        name = json.getString("name"),
        pointWidth = json.getInt("pointWidth"),
        pointHeight = json.getInt("pointHeight"),
        pixelWidth = json.getInt("pixelWidth"),
        pixelHeight = json.getInt("pixelHeight"),
        isMain = json.getBoolean("isMain"),
    )

    fun encodeWindowClientMessage(message: WindowClientMessage): JSONObject = when (message) {
        is WindowClientMessage.Start -> tagged("start", JSONObject().apply {
            put("protocolVersion", message.request.protocolVersion)
            // nil optionals are absent keys, as Swift's synthesized Codable writes them.
            message.request.displayId?.let { put("displayID", it) }
            put("maxLongEdge", message.request.maxLongEdge)
            put("maxShortEdge", message.request.maxShortEdge)
        })
        WindowClientMessage.Stop -> tagged("stop")
        is WindowClientMessage.SelectDisplay -> tagged("selectDisplay", message.displayId)
        is WindowClientMessage.Viewport -> tagged("viewport", JSONObject().apply {
            put("zoom", message.viewport.zoom)
            put("viewerLongEdgePixels", message.viewport.viewerLongEdgePixels)
        })
        is WindowClientMessage.RequestKeyframe -> tagged("requestKeyframe", message.streamId)
        is WindowClientMessage.Ack -> tagged("ack", JSONObject().apply {
            put("streamID", message.ack.streamId)
            put("sequence", message.ack.sequence)
            put("captureTime", message.ack.captureTime)
            put("decodeMilliseconds", message.ack.decodeMilliseconds)
        })
    }

    fun decodeWindowClientMessage(json: JSONObject): WindowClientMessage = when (val type = json.getString("type")) {
        "start" -> json.getJSONObject("body").let {
            WindowClientMessage.Start(WindowStartRequest(
                protocolVersion = it.getInt("protocolVersion"),
                displayId = if (it.has("displayID") && !it.isNull("displayID")) it.getUInt32("displayID") else null,
                maxLongEdge = it.getInt("maxLongEdge"),
                maxShortEdge = it.getInt("maxShortEdge"),
            ))
        }
        "stop" -> WindowClientMessage.Stop
        "selectDisplay" -> WindowClientMessage.SelectDisplay(bodyUInt32(json))
        "viewport" -> json.getJSONObject("body").let {
            WindowClientMessage.Viewport(WindowViewport(it.getDouble("zoom"), it.getInt("viewerLongEdgePixels")))
        }
        "requestKeyframe" -> WindowClientMessage.RequestKeyframe(bodyUInt32(json))
        "ack" -> json.getJSONObject("body").let {
            WindowClientMessage.Ack(WindowFrameAck(it.getUInt32("streamID"), it.getUInt32("sequence"),
                it.getUInt64("captureTime"), it.getDouble("decodeMilliseconds")))
        }
        else -> throw DecodingException("Unknown window message $type")
    }

    fun encodeWindowHostEvent(event: WindowHostEvent): JSONObject = when (event) {
        is WindowHostEvent.Displays -> tagged("displays", JSONArray(event.displays.map(::encodeWindowDisplay)))
        is WindowHostEvent.Configured -> tagged("configured", JSONObject().apply {
            put("streamID", event.info.streamId)
            put("display", encodeWindowDisplay(event.info.display))
            put("width", event.info.width)
            put("height", event.info.height)
            put("framesPerSecond", event.info.framesPerSecond)
            put("bitrate", event.info.bitrate)
            put("mode", event.info.mode)
        })
        is WindowHostEvent.Stats -> tagged("stats", JSONObject().apply {
            put("captureFPS", event.stats.captureFps)
            put("encodeFPS", event.stats.encodeFps)
            put("bitrate", event.stats.bitrate)
            put("estimatedBandwidth", event.stats.estimatedBandwidth)
            put("latencyMilliseconds", event.stats.latencyMilliseconds)
            put("skippedFrames", event.stats.skippedFrames)
            put("width", event.stats.width)
            put("height", event.stats.height)
            put("framesPerSecond", event.stats.framesPerSecond)
        })
        is WindowHostEvent.Paused -> tagged("paused", event.reason)
        is WindowHostEvent.Stopped -> tagged("stopped", event.reason.wire)
        is WindowHostEvent.Error -> tagged("error", JSONObject().put("code", event.error.code.wire).put("message", event.error.message))
    }

    fun decodeWindowHostEvent(json: JSONObject): WindowHostEvent = when (val type = json.getString("type")) {
        "displays" -> json.getJSONArray("body").let { array ->
            WindowHostEvent.Displays((0 until array.length()).map { decodeWindowDisplay(array.getJSONObject(it)) })
        }
        "configured" -> json.getJSONObject("body").let {
            WindowHostEvent.Configured(WindowStreamInfo(
                streamId = it.getUInt32("streamID"),
                display = decodeWindowDisplay(it.getJSONObject("display")),
                width = it.getInt("width"),
                height = it.getInt("height"),
                framesPerSecond = it.getInt("framesPerSecond"),
                bitrate = it.getInt("bitrate"),
                mode = it.getString("mode"),
            ))
        }
        "stats" -> json.getJSONObject("body").let {
            WindowHostEvent.Stats(WindowStreamStats(
                captureFps = it.getDouble("captureFPS"),
                encodeFps = it.getDouble("encodeFPS"),
                bitrate = it.getInt("bitrate"),
                estimatedBandwidth = it.getInt("estimatedBandwidth"),
                latencyMilliseconds = it.getDouble("latencyMilliseconds"),
                skippedFrames = it.getInt("skippedFrames"),
                width = it.getInt("width"),
                height = it.getInt("height"),
                framesPerSecond = it.getInt("framesPerSecond"),
            ))
        }
        "paused" -> WindowHostEvent.Paused(json.getString("body"))
        // A reason this build doesn't know yet is treated as a generic error stop rather than dropping the session.
        "stopped" -> WindowHostEvent.Stopped(WindowStopReason.fromWire(json.getString("body")) ?: WindowStopReason.ERROR)
        "error" -> json.getJSONObject("body").let {
            WindowHostEvent.Error(WindowError(WindowErrorCode.fromWire(it.getString("code")) ?: WindowErrorCode.CAPTURE_FAILED,
                it.getString("message")))
        }
        else -> throw DecodingException("Unknown window event $type")
    }

    // MARK: Send to Mac

    fun encodeFileOffer(offer: FileOffer): JSONObject = JSONObject().apply {
        put("id", uuidString(offer.id))
        put("name", offer.name)
        put("size", offer.size)
        offer.mimeType?.let { put("mimeType", it) }
        offer.batchId?.let { put("batchID", uuidString(it)) }
        offer.batchIndex?.let { put("batchIndex", it) }
        offer.batchCount?.let { put("batchCount", it) }
    }

    fun encodeFileChunk(chunk: FileChunk): ByteArray =
        """{"type":"fileChunk","body":{"id":"${uuidString(chunk.id)}","index":${chunk.index},"data":"${b64(chunk.data)}"}}"""
            .toByteArray(Charsets.UTF_8)

    fun encodeFileEvent(event: FileEvent): JSONObject = JSONObject().apply {
        put("id", uuidString(event.id))
        put("state", event.state.wire)
        put("bytesReceived", event.bytesReceived)
        put("chunksReceived", event.chunksReceived)
        event.savedName?.let { put("savedName", it) }
        event.message?.let { put("message", it) }
    }

    fun decodeFileEvent(json: JSONObject): FileEvent = FileEvent(
        id = uuid(json.getString("id")),
        // A state this build doesn't know is treated as a failure rather than dropping the session.
        state = FileEventState.fromWire(json.getString("state")) ?: FileEventState.FAILED,
        bytesReceived = json.optLong("bytesReceived", 0),
        chunksReceived = json.optInt("chunksReceived", 0),
        savedName = json.optStringOrNull("savedName"),
        message = json.optStringOrNull("message"),
    )

    // MARK: App actions

    fun encodeAppActions(actions: AppActions): JSONObject = JSONObject().apply {
        put("requestID", uuidString(actions.requestId))
        put("bundleID", actions.bundleId)
        put("sections", JSONArray(actions.sections.map { section ->
            JSONObject().apply {
                put("title", section.title)
                put("actions", JSONArray(section.actions.map { action ->
                    JSONObject().apply {
                        put("id", action.id)
                        put("title", action.title)
                        action.subtitle?.let { put("subtitle", it) }
                        action.systemImage?.let { put("systemImage", it) }
                        put("style", action.style.wire)
                        action.isActive?.let { put("isActive", it) }
                    }
                }))
            }
        }))
        actions.hint?.let { put("hint", it) }
    }

    fun decodeAppActions(json: JSONObject): AppActions {
        val sections = json.getJSONArray("sections")
        return AppActions(
            requestId = uuid(json.getString("requestID")),
            bundleId = json.getString("bundleID"),
            sections = (0 until sections.length()).map { i ->
                val section = sections.getJSONObject(i)
                val actions = section.getJSONArray("actions")
                AppActionSection(
                    title = section.optString("title", ""),
                    actions = (0 until actions.length()).map { j ->
                        val action = actions.getJSONObject(j)
                        AppAction(
                            id = action.getString("id"),
                            title = action.getString("title"),
                            subtitle = action.optStringOrNull("subtitle"),
                            systemImage = action.optStringOrNull("systemImage"),
                            // A style this build doesn't know yet shows as a normal entry.
                            style = AppActionStyle.fromWire(action.optString("style", "normal")) ?: AppActionStyle.NORMAL,
                            isActive = action.optBoolOrNull("isActive"),
                        )
                    },
                )
            },
            hint = json.optStringOrNull("hint"),
        )
    }
}
