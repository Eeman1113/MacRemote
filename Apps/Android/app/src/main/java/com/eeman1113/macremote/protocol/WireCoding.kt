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
            is RemoteCommand.Scroll -> { put("dx", command.dx); put("dy", command.dy) }
            is RemoteCommand.Button -> { put("button", command.button.wire); put("action", command.action.wire) }
            is RemoteCommand.Key -> {
                put("code", command.code)
                put("modifiers", JSONArray(command.modifiers.map { it.wire }.sorted()))
            }
            is RemoteCommand.TypeText -> put("text", command.text)
            is RemoteCommand.LaunchApp -> put("bundleID", command.bundleId)
            is RemoteCommand.ActivateApp -> put("bundleID", command.bundleId)
            is RemoteCommand.Brightness -> put("up", command.up)
        }
    }

    // MARK: Session messages

    fun encodeMessage(message: WireMessage): ByteArray {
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
            is WireMessage.State, is WireMessage.Apps, is WireMessage.ArtworkMessage ->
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
            "command" -> throw DecodingException("The Mac never sends commands")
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
    )
}
