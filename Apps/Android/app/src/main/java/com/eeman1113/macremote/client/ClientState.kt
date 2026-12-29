package com.eeman1113.macremote.client

import android.graphics.Bitmap
import com.eeman1113.macremote.protocol.AppActions
import com.eeman1113.macremote.protocol.AppInfo
import com.eeman1113.macremote.protocol.HostFeature
import com.eeman1113.macremote.protocol.HostState
import java.util.UUID

sealed class Phase {
    data object Idle : Phase()
    data class Connecting(val hostId: UUID, val isReconnect: Boolean) : Phase()
    /** Both screens show [code]; [confirmed] once the user tapped "Codes Match". */
    data class Pairing(val hostId: UUID, val hostName: String, val code: String?, val confirmed: Boolean) : Phase()
    data class Connected(val hostId: UUID) : Phase()
    data class Failed(val hostId: UUID?, val message: String) : Phase()
}

enum class Availability { CONNECTED, CONNECTING, AVAILABLE, OFFLINE }

/** A row in the Mac picker. */
data class HostEntry(val id: UUID, val name: String, val isTrusted: Boolean, val availability: Availability)

class ArtworkImage(val id: String, val bitmap: Bitmap)

/** Everything the UI renders, as one immutable snapshot. */
data class ClientUiState(
    val phase: Phase = Phase.Idle,
    val hostState: HostState? = null,
    val apps: List<AppInfo> = emptyList(),
    val artwork: ArtworkImage? = null,
    val hosts: List<HostEntry> = emptyList(),
    val browserError: String? = null,
    /** Short-lived error banner from a failed command. */
    val notice: String? = null,
    val deviceName: String = "",
    /** The long-press menu last asked for (app actions); null while loading. */
    val appActions: AppActions? = null,
) {
    val isConnected: Boolean get() = phase is Phase.Connected
    /** The connected Mac's host supports Window (and therefore `pointer.moveTo`). */
    val supportsWindow: Boolean get() = isConnected && hostState?.supports(HostFeature.WINDOW) == true
    /** The connected Mac accepts files (Send to Mac). False for older hosts, which must never get file messages. */
    val supportsFiles: Boolean get() = isConnected && hostState?.supports(HostFeature.FILES) == true
    /** The connected Mac builds long-press menus for apps. False for older hosts, which must never get them. */
    val supportsAppActions: Boolean get() = isConnected && hostState?.supports(HostFeature.APP_ACTIONS) == true
    /** At least one Mac is paired (files can wait for it to connect). */
    val hasTrustedMac: Boolean get() = hosts.any { it.isTrusted }
    val connectedHostId: UUID? get() = (phase as? Phase.Connected)?.hostId
    val connectedHostName: String?
        get() = hostState?.hostName ?: connectedHostId?.let { id -> hosts.firstOrNull { it.id == id }?.name }
}
