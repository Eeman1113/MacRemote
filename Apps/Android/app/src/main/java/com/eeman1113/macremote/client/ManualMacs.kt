package com.eeman1113.macremote.client

import android.content.SharedPreferences
import com.eeman1113.macremote.diagnostics.AppLog
import com.eeman1113.macremote.protocol.ProtocolInfo
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * A Mac the user added by address (Tailscale, VPN, any routed network where NSD doesn't reach).
 * [id] is a local placeholder; [hostId] is the Mac's real ID once a pairing or authentication tells us.
 */
data class ManualMac(
    val id: UUID,
    val host: String,
    val port: Int,
    val hostId: UUID? = null,
    val name: String? = null,
) {
    /** The ID the host list and the connection state machine use for this entry. */
    val rowId: UUID get() = hostId ?: id

    /** "host" for the default port, else "host:port" (IPv6 bracketed). */
    val displayAddress: String
        get() = if (port == ProtocolInfo.DEFAULT_PORT) host
            else if (host.contains(':')) "[$host]:$port" else "$host:$port"

    fun sameAddress(host: String, port: Int) = this.host.equals(host, ignoreCase = true) && this.port == port
}

/** Manual Macs persisted as a small JSON list in SharedPreferences. */
internal class ManualMacStore(private val prefs: SharedPreferences) {
    fun load(): List<ManualMac> {
        val raw = prefs.getString(KEY, null) ?: return emptyList()
        return try {
            val json = JSONArray(raw)
            (0 until json.length()).mapNotNull { i ->
                val o = json.getJSONObject(i)
                runCatching {
                    ManualMac(
                        id = UUID.fromString(o.getString("id")),
                        host = o.getString("host"),
                        port = o.getInt("port"),
                        hostId = o.optString("hostId", "").takeIf { it.isNotEmpty() }?.let(UUID::fromString),
                        name = o.optString("name", "").takeIf { it.isNotEmpty() },
                    )
                }.getOrNull()
            }
        } catch (e: Exception) {
            AppLog.e(TAG, "Couldn't read manual Macs", e)
            emptyList()
        }
    }

    fun save(macs: List<ManualMac>) {
        val json = JSONArray(macs.map { m ->
            JSONObject().put("id", m.id.toString()).put("host", m.host).put("port", m.port).apply {
                m.hostId?.let { put("hostId", it.toString()) }
                m.name?.let { put("name", it) }
            }
        })
        prefs.edit().putString(KEY, json.toString()).apply()
    }

    private companion object {
        const val TAG = "ManualMacs"
        const val KEY = "manualMacs"
    }
}

/** Parses what the user typed into the "Add Mac by Address" fields. Pure, no DNS. */
object ManualAddress {
    sealed class Result {
        data class Ok(val host: String, val port: Int) : Result()
        data class Error(val message: String) : Result()
    }

    /**
     * Trims, strips an http(s):// prefix and any path, and splits off a trailing `:port`. A `:port` is only
     * recognised with exactly one colon (`host:port`, `1.2.3.4:port`) or the `[v6]:port` form, so a bare IPv6
     * literal is left alone. Returns the host (IPv6 without brackets) and the port, if one was given.
     */
    fun split(input: String): Pair<String, String?> {
        var s = input.trim()
        for (scheme in listOf("http://", "https://")) {
            if (s.startsWith(scheme, ignoreCase = true)) {
                s = s.substring(scheme.length)
                break
            }
        }
        s = s.substringBefore('/').trim()
        if (s.startsWith("[")) {
            val close = s.indexOf(']')
            if (close < 0) return s to null
            val host = s.substring(1, close)
            val rest = s.substring(close + 1)
            return host to (if (rest.startsWith(":")) rest.substring(1) else null)
        }
        if (s.count { it == ':' } == 1) return s.substringBefore(':') to s.substringAfter(':')
        return s to null
    }

    fun parse(addressInput: String, portInput: String): Result {
        val (rawHost, embeddedPort) = split(addressInput)
        val host = rawHost.trim().trimEnd('.')
        if (host.isEmpty()) return Result.Error("Enter your Mac’s address.")
        if (host.any { it.isWhitespace() || it == '[' || it == ']' || it == '/' }) return Result.Error("Check the address.")
        val portText = (embeddedPort?.takeIf { it.isNotBlank() } ?: portInput).trim()
        val port = portText.toIntOrNull()
        if (port == null || port !in 1..65535) return Result.Error("Port must be a number from 1 to 65535.")
        return Result.Ok(host, port)
    }
}
