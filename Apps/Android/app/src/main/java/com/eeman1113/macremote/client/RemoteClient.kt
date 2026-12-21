package com.eeman1113.macremote.client

import android.content.Context
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import com.eeman1113.macremote.diagnostics.AppLog
import androidx.compose.runtime.ProvidableCompositionLocal
import androidx.compose.runtime.staticCompositionLocalOf
import com.eeman1113.macremote.protocol.ClientHandshake
import com.eeman1113.macremote.protocol.CommandEnvelope
import com.eeman1113.macremote.protocol.PairedPeer
import com.eeman1113.macremote.protocol.RemoteCommand
import com.eeman1113.macremote.protocol.SecureConnection
import com.eeman1113.macremote.protocol.WireMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.UUID
import java.util.concurrent.Executor
import kotlin.math.min
import kotlin.math.pow

val LocalRemoteClient: ProvidableCompositionLocal<RemoteClient> =
    staticCompositionLocalOf { error("RemoteClient not provided") }

/**
 * Discovers Macs, pairs, keeps one authenticated session alive and exposes the Mac's state to the UI.
 * Every method must be called on the main thread.
 */
class RemoteClient(context: Context) {
    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences("client", Context.MODE_PRIVATE)
    private val trustStore = TrustStore(appContext)
    private val scope: CoroutineScope = MainScope()
    private val main = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { main.post(it) }

    private val _state = MutableStateFlow(ClientUiState())
    val state: StateFlow<ClientUiState> = _state.asStateFlow()

    private val deviceId: UUID
    private var trusted: List<PairedPeer> = trustStore.all()
    private var discovered: Map<UUID, DiscoveredMac> = emptyMap()
    private val manualStore = ManualMacStore(prefs)
    /** Macs added by address. A row's ID is the real host ID once known, else the entry's placeholder ID. */
    private var manualMacs: List<ManualMac> = manualStore.load()

    private val browser = MacBrowser(appContext,
        onChange = { discoveryChanged(it) },
        onError = { message -> _state.update { it.copy(browserError = message) } })

    private var connection: SecureConnection? = null
    private var handshake: ClientHandshake? = null
    private var activeHostId: UUID? = null
    private var userClosed = false
    private var reconnectAttempt = 0
    private var reconnectJob: Job? = null
    private var heartbeatJob: Job? = null
    private var connectTimeoutJob: Job? = null
    private var noticeJob: Job? = null
    /** Resolving manual addresses (DNS, off the main thread) before the first TCP attempt. */
    private var resolveJob: Job? = null
    /** Holds auto-connect briefly after discovery starts so NSD wins over a saved address on the same Wi-Fi. */
    private var autoDelayJob: Job? = null
    private var discoveryStartedAt = 0L
    private var lastHeard = 0L
    private var pingCounter = 0L
    private val pendingCommands = LinkedHashMap<UUID, String>()
    private var isForeground = false

    /** The addresses the current connect() walks through, one TCP attempt each until one connects. */
    private var attemptCandidates: List<InetSocketAddress> = emptyList()
    private var candidateIndex = 0
    /** TCP connected for the current attempt (so a later close is a session/handshake problem, not a bad address). */
    private var attemptReady = false
    private var attemptAuto = false
    private var attemptFromCache = false
    /** Resolved manual addresses in the current attempt list, and the manual entries they came from. */
    private var attemptManual: Set<InetSocketAddress> = emptySet()
    private var attemptManualEntries: Set<UUID> = emptySet()
    /** The current connect had no fresh NSD address, so it relies on a manual (maybe Tailscale) path. */
    private var attemptManualOnly = false

    /**
     * Why auto-connect is held back, if it is. USER (tapped Disconnect) and PERMANENT (revoked, handshake
     * refused) last until the user taps a Mac or the process restarts; SESSION (the Mac said goodbye)
     * lasts until the app next comes to the foreground.
     */
    private enum class AutoBlock { USER, SESSION, PERMANENT }
    private var autoBlock: AutoBlock? = null
    private var lastAutoLog: String? = null

    private val phase: Phase get() = _state.value.phase

    private var lastHostId: UUID?
        get() = prefs.getString("lastHostID", null)?.let { runCatching { UUID.fromString(it) }.getOrNull() }
        set(value) { prefs.edit().putString("lastHostID", value?.toString()).apply() }

    init {
        deviceId = prefs.getString("deviceID", null)?.let { runCatching { UUID.fromString(it) }.getOrNull() }
            ?: UUID.randomUUID().also { prefs.edit().putString("deviceID", it.toString()).apply() }
        val name = prefs.getString("deviceName", null) ?: defaultDeviceName()
        _state.update { it.copy(deviceName = name) }
        refreshHosts()
        AppLog.i(TAG, "Started: ${trusted.size} trusted Mac(s), ${manualMacs.size} added by address, " +
            "last=${lastHostId ?: "none"}, " +
            "cached address for last=${lastHostId?.let { cachedAddresses(it).isNotEmpty() } ?: false}")
    }

    private fun defaultDeviceName(): String {
        val named = runCatching { Settings.Global.getString(appContext.contentResolver, Settings.Global.DEVICE_NAME) }.getOrNull()
        return named?.takeIf { it.isNotBlank() } ?: Build.MODEL.ifBlank { "Android" }
    }

    fun setDeviceName(name: String) {
        prefs.edit().putString("deviceName", name).apply()
        _state.update { it.copy(deviceName = name) }
    }

    // MARK: Host list

    private fun setPhase(phase: Phase) {
        _state.update { it.copy(phase = phase) }
        refreshHosts()
    }

    private fun availability(id: UUID): Availability = when (val p = phase) {
        is Phase.Connected -> if (p.hostId == id) Availability.CONNECTED else fallback(id)
        is Phase.Connecting -> if (p.hostId == id) Availability.CONNECTING else fallback(id)
        is Phase.Pairing -> if (p.hostId == id) Availability.CONNECTING else fallback(id)
        else -> fallback(id)
    }

    /** Reachability of a manual address is unknown until we try, so it counts as available. */
    private fun fallback(id: UUID) =
        if (discovered.containsKey(id) || hasManual(id)) Availability.AVAILABLE else Availability.OFFLINE

    private fun refreshHosts() {
        val trustedIds = trusted.map { it.id }.toSet()
        val mine = trusted.map { peer ->
            val manual = manualFor(peer.id).firstOrNull()
            HostEntry(peer.id, discovered[peer.id]?.name ?: peer.name, true, availability(peer.id),
                viaAddress = if (discovered.containsKey(peer.id)) null else manual?.displayAddress,
                hasManualAddress = manual != null)
        }
        val nearbyFound = discovered.values.filter { it.id !in trustedIds }
            .sortedBy { it.name.lowercase() }
            .map { HostEntry(it.id, it.name, false, availability(it.id), hasManualAddress = hasManual(it.id)) }
        // Manual entries not merged into a trusted or discovered row (same real host ID).
        val nearbyManual = manualMacs
            .filter { it.rowId !in trustedIds && !discovered.containsKey(it.rowId) }
            .distinctBy { it.rowId }
            .map { m ->
                HostEntry(m.rowId, if (m.hostId != null) m.name ?: m.displayAddress else m.displayAddress, false,
                    availability(m.rowId), viaAddress = m.displayAddress, hasManualAddress = true)
            }
        _state.update { it.copy(hosts = mine + nearbyFound + nearbyManual) }
    }

    // MARK: Macs added by address

    /** Manual entries for a row: matched by real host ID, or by placeholder ID before we know it. */
    private fun manualFor(id: UUID): List<ManualMac> = manualMacs.filter { it.hostId == id || it.id == id }

    private fun hasManual(id: UUID) = manualMacs.any { it.hostId == id || it.id == id }

    private fun saveManual(macs: List<ManualMac>) {
        manualMacs = macs
        manualStore.save(macs)
    }

    /**
     * Saves a Mac by address (doesn't connect; the user taps the row to pair). Re-adding the same host and
     * port reuses the existing entry. Returns the row ID.
     */
    fun addManualMac(host: String, port: Int): UUID {
        manualMacs.firstOrNull { it.sameAddress(host, port) }?.let { existing ->
            AppLog.i(TAG, "Manual Mac ${existing.displayAddress} already added (${existing.rowId})")
            return existing.rowId
        }
        val mac = ManualMac(UUID.randomUUID(), host, port)
        saveManual(manualMacs + mac)
        AppLog.i(TAG, "Manual Mac added: ${mac.displayAddress} as ${mac.id}")
        refreshHosts()
        return mac.rowId
    }

    /** Removes the manual address(es) for a row: an unpaired entry, or "Remove Address" on a trusted Mac. */
    fun removeManualMac(rowId: UUID) {
        val removed = manualFor(rowId)
        if (removed.isEmpty()) return
        val isTrusted = trusted.any { it.id == rowId }
        if (!isTrusted && activeHostId == rowId && phase !is Phase.Idle && phase !is Phase.Failed) {
            val block = autoBlock
            disconnect()
            autoBlock = block
        }
        saveManual(manualMacs - removed.toSet())
        AppLog.i(TAG, "Manual Mac removed: ${removed.joinToString { it.displayAddress }} ($rowId)")
        if (phase is Phase.Failed && (phase as Phase.Failed).hostId == rowId && !isTrusted) setPhase(Phase.Idle)
        refreshHosts()
    }

    /** Records the real host ID (and name) on the manual entries used to reach [peer]. */
    private fun bindManual(peer: PairedPeer) {
        if (attemptManualEntries.isEmpty()) return
        var changed = false
        val updated = manualMacs.map { m ->
            if (m.id in attemptManualEntries && (m.hostId != peer.id || m.name != peer.name)) {
                changed = true
                AppLog.i(TAG, "Manual Mac ${m.displayAddress} bound to ${peer.id}")
                m.copy(hostId = peer.id, name = peer.name)
            } else m
        }
        if (!changed) return
        // Two entries for the same Mac and address collapse into one.
        saveManual(updated.distinctBy { Triple(it.rowId, it.host.lowercase(), it.port) })
    }

    /** DNS for a manual entry; always on Dispatchers.IO, with a timeout. Literal IPs don't hit the network. */
    private suspend fun resolve(mac: ManualMac): List<InetSocketAddress> {
        val lookup = scope.async(Dispatchers.IO) { runCatching { InetAddress.getAllByName(mac.host).toList() } }
        val result = withTimeoutOrNull(RESOLVE_TIMEOUT_MS) { lookup.await() }
        return when {
            result == null -> {
                AppLog.i(TAG, "Resolving ${mac.host} timed out")
                emptyList()
            }
            result.isFailure -> {
                AppLog.i(TAG, "Couldn’t resolve ${mac.host}: ${result.exceptionOrNull()?.javaClass?.simpleName}")
                emptyList()
            }
            else -> result.getOrThrow().take(4).map { InetSocketAddress(it, mac.port) }.also { addresses ->
                AppLog.i(TAG, "Resolved ${mac.host} → ${addresses.joinToString { MacBrowser.describe(it) }}")
            }
        }
    }

    private fun manualFailureMessage(hostId: UUID): String? {
        if (discovered.containsKey(hostId)) return null
        val manual = manualFor(hostId).firstOrNull() ?: return null
        return "Couldn’t reach the Mac at ${manual.displayAddress}. Check that Tailscale (or your VPN) is connected on both devices."
    }

    // MARK: Discovery and the address cache

    private fun discoveryChanged(now: Map<UUID, DiscoveredMac>) {
        val old = discovered
        discovered = now
        val appeared = now.keys - old.keys
        val gone = old.keys - now.keys
        if (appeared.isNotEmpty() || gone.isNotEmpty()) {
            AppLog.i(TAG, "Nearby Macs: ${now.size} (appeared ${appeared.size}, gone ${gone.size})")
        }
        val trustedIds = trusted.map { it.id }.toSet()
        for ((id, mac) in now) {
            if (id in trustedIds && old[id]?.addresses != mac.addresses) saveCachedAddresses(id, mac.addresses)
        }
        refreshHosts()

        val p = phase
        if (p is Phase.Connecting) {
            val fresh = now[p.hostId]?.addresses.orEmpty()
            val freshChanged = fresh.isNotEmpty() && fresh != old[p.hostId]?.addresses
            if (reconnectJob != null && connection == null && freshChanged) {
                // We're waiting out a backoff and the Mac just (re)appeared, maybe at a new address or port.
                AppLog.i(TAG, "Fresh address for the Mac we're waiting on; reconnecting now instead of after backoff")
                connect(p.hostId, isReconnect = p.isReconnect, auto = true)
                return
            }
            val onFallback = attemptFromCache || attemptCandidates.getOrNull(candidateIndex) in attemptManual
            if (connection != null && !attemptReady && onFallback) {
                val tried = attemptCandidates.take(candidateIndex + 1).toSet()
                if (fresh.any { it !in tried }) {
                    AppLog.i(TAG, "Discovery found a fresh address while trying a cached/manual one; switching to it")
                    connect(p.hostId, isReconnect = p.isReconnect, auto = attemptAuto)
                    return
                }
            }
        }
        autoConnectIfPossible("discovery", appeared)
    }

    private fun cacheKey(hostId: UUID) = "addr.$hostId"

    private fun cachedAddresses(hostId: UUID): List<InetSocketAddress> {
        val raw = prefs.getString(cacheKey(hostId), null) ?: return emptyList()
        return raw.split(';').mapNotNull { item ->
            val cut = item.lastIndexOf('|')
            if (cut <= 0) return@mapNotNull null
            val port = item.substring(cut + 1).toIntOrNull() ?: return@mapNotNull null
            // Literal IPs only, so this never does a DNS lookup.
            runCatching { InetSocketAddress(InetAddress.getByName(item.substring(0, cut)), port) }.getOrNull()
        }
    }

    private fun saveCachedAddresses(hostId: UUID, addresses: List<InetSocketAddress>) {
        val raw = addresses.distinct().take(6).mapNotNull { a -> a.address?.hostAddress?.let { "$it|${a.port}" } }.joinToString(";")
        if (raw.isEmpty() || prefs.getString(cacheKey(hostId), null) == raw) return
        prefs.edit().putString(cacheKey(hostId), raw).apply()
        AppLog.i(TAG, "Cached addresses for $hostId: ${addresses.joinToString { MacBrowser.describe(it) }}")
    }

    private fun clearCachedAddresses(hostId: UUID) {
        prefs.edit().remove(cacheKey(hostId)).apply()
    }

    /** Freshly resolved addresses first; then cached ones, which are only a hint (the host's port is ephemeral). */
    private fun candidatesFor(hostId: UUID): List<InetSocketAddress> {
        val fresh = discovered[hostId]?.addresses.orEmpty()
        val cached = if (trusted.any { it.id == hostId }) cachedAddresses(hostId) else emptyList()
        return (fresh + cached).distinct()
    }

    // MARK: Lifecycle

    fun onForeground() {
        isForeground = true
        reconnectAttempt = 0
        if (autoBlock == AutoBlock.SESSION) {
            AppLog.i(TAG, "Foreground: clearing the hold from the Mac's goodbye")
            autoBlock = null
        }
        lastAutoLog = null
        AppLog.i(TAG, "Foreground: phase=${phase.describe()}, nearby=${discovered.size}, trusted=${trusted.size}")
        if (discoveryStartedAt == 0L) discoveryStartedAt = System.currentTimeMillis()
        browser.start()
        autoConnectIfPossible("foreground")
    }

    fun onBackground() {
        isForeground = false
        reconnectJob?.cancel()
        reconnectJob = null
        reconnectAttempt = 0
        // Keep a pairing in progress; otherwise drop the socket and reconnect on return.
        if (phase is Phase.Pairing) {
            AppLog.i(TAG, "Background: keeping the pairing in progress")
            return
        }
        AppLog.i(TAG, "Background: phase=${phase.describe()}; dropping the connection and stopping discovery")
        browser.stop()
        discoveryStartedAt = 0L
        autoDelayJob?.cancel()
        autoDelayJob = null
        val p = phase
        if (connection != null || p is Phase.Connecting || p is Phase.Connected) {
            closeConnection()
            setPhase(Phase.Idle)
        }
    }

    private fun logAuto(message: String) {
        if (message == lastAutoLog) return
        lastAutoLog = message
        AppLog.i(TAG, "Auto-connect: $message")
    }

    /**
     * Connects to the last Mac (or the only trusted one) when nothing else is going on.
     * A retryable failure is retried when the app comes back or the Mac reappears on the network.
     */
    private fun autoConnectIfPossible(trigger: String, appeared: Set<UUID> = emptySet()) {
        if (!isForeground) return
        if (connection != null || reconnectJob != null || resolveJob != null) return
        autoBlock?.let { block ->
            logAuto("skipped ($trigger): " + when (block) {
                AutoBlock.USER -> "you tapped Disconnect; waiting for a tap on a Mac"
                AutoBlock.SESSION -> "the Mac ended the session; waiting for the app to reopen"
                AutoBlock.PERMANENT -> "the last attempt was refused; waiting for a tap on a Mac"
            })
            return
        }
        when (val p = phase) {
            is Phase.Idle -> Unit
            is Phase.Failed -> if (trigger != "foreground" && (p.hostId == null || p.hostId !in appeared)) {
                logAuto("skipped ($trigger): showing a failure; will retry when the app reopens or the Mac reappears")
                return
            }
            else -> return
        }
        val last = lastHostId
        val lastTrusted = last != null && trusted.any { it.id == last }
        val target: UUID? = when {
            lastTrusted && (discovered.containsKey(last) || cachedAddresses(last!!).isNotEmpty() || hasManual(last)) -> last
            !lastTrusted -> trusted.filter { discovered.containsKey(it.id) || hasManual(it.id) }.singleOrNull()?.id
            else -> null
        }
        if (target == null) {
            logAuto("nothing to do ($trigger): " + when {
                trusted.isEmpty() -> "no trusted Macs"
                lastTrusted -> "the last Mac isn't nearby and has no cached or manual address"
                else -> "no single trusted Mac nearby"
            })
            return
        }
        if (!discovered.containsKey(target)) {
            // Give NSD a moment first: on the same Wi-Fi a fresh local address beats a saved/manual one.
            val waited = System.currentTimeMillis() - discoveryStartedAt
            if (discoveryStartedAt != 0L && waited < DISCOVERY_GRACE_MS) {
                if (autoDelayJob == null) {
                    logAuto("waiting for discovery before using a saved address for $target")
                    autoDelayJob = scope.launch {
                        delay(DISCOVERY_GRACE_MS - waited)
                        autoDelayJob = null
                        autoConnectIfPossible("discovery grace")
                    }
                }
                return
            }
        }
        autoDelayJob?.cancel()
        autoDelayJob = null
        lastAutoLog = null
        AppLog.i(TAG, "Auto-connect ($trigger) to $target (nearby=${discovered.containsKey(target)}, " +
            "manual=${hasManual(target)})")
        reconnectAttempt = 0
        connect(target, isReconnect = false, auto = true)
    }

    // MARK: Connecting

    fun connect(hostId: UUID) {
        AppLog.i(TAG, "User tapped Mac $hostId")
        if (autoBlock != null) AppLog.i(TAG, "Clearing auto-connect hold ${autoBlock}")
        autoBlock = null
        reconnectAttempt = 0
        connect(hostId, isReconnect = false, auto = false)
    }

    private fun connect(hostId: UUID, isReconnect: Boolean, auto: Boolean) {
        reconnectJob?.cancel()
        reconnectJob = null
        val peer = trusted.firstOrNull { it.id == hostId }
        val candidates = candidatesFor(hostId)
        val manual = manualFor(hostId)
        if (candidates.isEmpty() && manual.isEmpty()) {
            if (peer != null && (auto || isReconnect)) {
                AppLog.i(TAG, "No address for $hostId yet; waiting for discovery")
                scheduleReconnect(hostId)
            } else {
                AppLog.i(TAG, "Can't connect to $hostId: not nearby")
                setPhase(Phase.Failed(hostId, "That Mac isn’t nearby. Make sure MacRemote Host is running on it."))
            }
            return
        }
        closeConnection()
        autoDelayJob?.cancel()
        autoDelayJob = null
        userClosed = false
        activeHostId = hostId
        attemptAuto = auto
        attemptCandidates = emptyList()
        candidateIndex = 0
        attemptManual = emptySet()
        attemptManualEntries = manual.map { it.id }.toSet()
        attemptManualOnly = false

        if (peer != null) {
            setPhase(Phase.Connecting(hostId, isReconnect))
        } else {
            val name = discovered[hostId]?.name ?: manual.firstOrNull()?.let { it.name ?: it.displayAddress } ?: "Mac"
            setPhase(Phase.Pairing(hostId, name, code = null, confirmed = false))
        }
        val how = "${if (peer != null) "trusted" else "pairing"}, " +
            "${if (auto) "auto" else "user"}${if (isReconnect) ", reconnect #$reconnectAttempt" else ""}"
        if (manual.isEmpty()) {
            beginAttempts(hostId, peer, candidates, how)
            return
        }

        AppLog.i(TAG, "Connecting to $hostId ($how): resolving ${manual.joinToString { it.displayAddress }}")
        resolveJob = scope.launch {
            val resolved = manual.flatMap { resolve(it) }
            resolveJob = null
            if (activeHostId != hostId || connection != null || userClosed) return@launch
            val p = phase
            val stillOurs = (p is Phase.Connecting && p.hostId == hostId) || (p is Phase.Pairing && p.hostId == hostId)
            if (!stillOurs) return@launch
            // Fresh NSD first, then the manual address(es), then cached hints.
            val fresh = discovered[hostId]?.addresses.orEmpty()
            val cached = if (peer != null) cachedAddresses(hostId) else emptyList()
            val all = (fresh + resolved + cached).distinct()
            if (all.isEmpty()) {
                val message = manualFailureMessage(hostId)
                    ?: "Couldn’t reach the Mac. Check that both devices are on the same network."
                if (peer != null) {
                    AppLog.i(TAG, "No usable address for $hostId; retrying with backoff")
                    scheduleReconnect(hostId)
                } else {
                    AppLog.i(TAG, "No usable address for $hostId; giving up on pairing")
                    setPhase(Phase.Failed(hostId, message))
                }
                return@launch
            }
            attemptManual = resolved.toSet() - fresh.toSet()
            attemptManualOnly = fresh.isEmpty()
            beginAttempts(hostId, peer, all, how)
        }
    }

    private fun beginAttempts(hostId: UUID, peer: PairedPeer?, candidates: List<InetSocketAddress>, how: String) {
        attemptCandidates = candidates
        candidateIndex = 0
        AppLog.i(TAG, "Connecting to $hostId ($how); " +
            "candidates: ${candidates.joinToString { MacBrowser.describe(it) + if (it in attemptManual) " (manual)" else "" }}")
        startAttempt(hostId, peer)
    }

    /** One TCP attempt at attemptCandidates[candidateIndex]; on a failure before TCP connects, tries the next. */
    private fun startAttempt(hostId: UUID, peer: PairedPeer?) {
        val address = attemptCandidates[candidateIndex]
        val remaining = attemptCandidates.size - candidateIndex - 1
        attemptReady = false
        val isManual = address in attemptManual
        attemptFromCache = !isManual && discovered[hostId]?.addresses?.contains(address) != true
        AppLog.i(TAG, "TCP attempt ${candidateIndex + 1}/${attemptCandidates.size} to ${MacBrowser.describe(address)}" +
            if (isManual) " (manual)" else if (attemptFromCache) " (cached)" else "")

        val mode = if (peer != null) ClientHandshake.Mode.Authenticate(peer) else ClientHandshake.Mode.Pair
        val handshake = ClientHandshake(deviceId, _state.value.deviceName, mode)
        this.handshake = handshake

        val connection = SecureConnection(address, mainExecutor)
        connection.onReady = {
            if (this.connection === connection) {
                attemptReady = true
                AppLog.i(TAG, "TCP connected to ${MacBrowser.describe(address)}; starting handshake")
                connection.sendHandshake(handshake.start())
            }
        }
        connection.onHandshake = { message -> if (this.connection === connection) perform(handshake.receive(message)) }
        connection.onMessage = { message -> if (this.connection === connection) receive(message) }
        connection.onClose = { reason ->
            if (this.connection === connection) {
                if (!attemptReady && !userClosed && candidateIndex + 1 < attemptCandidates.size) {
                    AppLog.i(TAG, "Couldn’t reach ${MacBrowser.describe(address)} ($reason); trying the next address")
                    this.connection = null
                    connectTimeoutJob?.cancel()
                    candidateIndex++
                    startAttempt(hostId, peer)
                } else {
                    connectionClosed(reason)
                }
            }
        }
        this.connection = connection
        // A Tailscale path may need a few seconds to wake (DERP), so manual addresses get longer.
        connection.start(connectTimeoutMs = if (isManual) 8_000 else if (remaining > 0) 3_000 else 6_000)

        connectTimeoutJob?.cancel()
        connectTimeoutJob = scope.launch {
            delay(if (attemptManualOnly) 15_000 else 10_000)
            if (this@RemoteClient.connection !== connection) return@launch
            when (val p = phase) {
                is Phase.Connecting -> {
                    // Retryable: the close goes through onClose, i.e. next address or backoff.
                    AppLog.i(TAG, "Connect to ${MacBrowser.describe(address)} timed out (tcp=${attemptReady})")
                    connection.close(SecureConnection.CloseReason.Failed("Timed out"))
                }
                is Phase.Pairing -> if (p.code == null) {
                    AppLog.i(TAG, "Pairing connect to ${MacBrowser.describe(address)} timed out")
                    fail(manualFailureMessage(hostId) ?: "Couldn’t reach the Mac. Check that both devices are on the same network.",
                        block = null)
                    browser.refresh()
                }
                else -> Unit
            }
        }
    }

    /** The user verified the code matches the one on the Mac. */
    fun confirmPairingCode() {
        val p = phase as? Phase.Pairing ?: return
        val handshake = handshake ?: return
        if (p.code == null || p.confirmed) return
        val actions = handshake.confirmCode()
        setPhase(p.copy(confirmed = true))
        perform(actions)
    }

    /** Cancel a pairing or connection attempt, or disconnect. */
    fun disconnect() {
        reconnectJob?.cancel()
        reconnectJob = null
        reconnectAttempt = 0
        AppLog.i(TAG, "User disconnected (phase=${phase.describe()}); auto-connect held until a Mac is tapped")
        if (phase is Phase.Connected) connection?.send(WireMessage.Goodbye("Disconnected from phone."))
        userClosed = true
        autoBlock = AutoBlock.USER
        closeConnection()
        setPhase(Phase.Idle)
    }

    fun dismissFailure() {
        if (phase is Phase.Failed) setPhase(Phase.Idle)
    }

    fun forget(hostId: UUID) {
        AppLog.i(TAG, "Forgetting $hostId")
        if (activeHostId == hostId) {
            val block = autoBlock
            disconnect()
            autoBlock = block
        }
        clearCachedAddresses(hostId)
        manualFor(hostId).takeIf { it.isNotEmpty() }?.let { removed ->
            saveManual(manualMacs - removed.toSet())
            AppLog.i(TAG, "Manual Mac removed with forget: ${removed.joinToString { it.displayAddress }}")
        }
        trustStore.remove(hostId)
        trusted = trustStore.all()
        if (lastHostId == hostId) lastHostId = null
        refreshHosts()
    }

    // MARK: Handshake

    private fun perform(actions: List<ClientHandshake.Action>) {
        for (action in actions) {
            when (action) {
                is ClientHandshake.Action.Send -> connection?.sendHandshake(action.message)
                is ClientHandshake.Action.ShowCode -> {
                    connectTimeoutJob?.cancel()
                    (phase as? Phase.Pairing)?.let { setPhase(it.copy(hostName = action.hostName, code = action.code)) }
                }
                is ClientHandshake.Action.Paired -> {
                    AppLog.i(TAG, "Paired with ${action.peer.id}")
                    try {
                        trustStore.save(action.peer)
                    } catch (e: Exception) {
                        AppLog.e(TAG, "Saving pairing failed", e)
                    }
                    trusted = trustStore.all()
                    bindManual(action.peer)
                    if (activeHostId != action.peer.id) {
                        // Paired via a manual entry's placeholder ID: from here on everything keys off the real ID.
                        AppLog.i(TAG, "Switching active Mac from placeholder $activeHostId to ${action.peer.id}")
                        activeHostId = action.peer.id
                        (phase as? Phase.Pairing)?.let { _state.update { s -> s.copy(phase = it.copy(hostId = action.peer.id)) } }
                    }
                    refreshHosts()
                }
                is ClientHandshake.Action.Established -> {
                    connection?.upgrade(action.cipher)
                    established(action.host)
                }
                is ClientHandshake.Action.Failed -> {
                    AppLog.i(TAG, "Handshake failed: ${action.reason} (${action.message})")
                    if (action.reason == "unknownDevice") {
                        // The Mac revoked us; the stored key is useless now.
                        activeHostId?.let { trustStore.remove(it); clearCachedAddresses(it) }
                        trusted = trustStore.all()
                    }
                    fail(action.message, block = AutoBlock.PERMANENT)
                }
            }
        }
    }

    private fun established(host: PairedPeer) {
        connectTimeoutJob?.cancel()
        reconnectAttempt = 0
        autoBlock = null
        lastHostId = host.id
        bindManual(host)
        // Remember the address that worked, first, as a hint for the next cold start.
        attemptCandidates.getOrNull(candidateIndex)?.let { worked ->
            saveCachedAddresses(host.id, listOf(worked) + candidatesFor(host.id).filter { it != worked })
            AppLog.i(TAG, "Session established with ${host.id} via ${MacBrowser.describe(worked)}")
        }
        lastHeard = System.currentTimeMillis()
        setPhase(Phase.Connected(host.id))
        startHeartbeat()
    }

    // MARK: Session traffic

    private fun receive(message: WireMessage) {
        lastHeard = System.currentTimeMillis()
        when (message) {
            is WireMessage.State -> _state.update {
                val keepArt = message.state.nowPlaying?.artworkId != null
                it.copy(hostState = message.state, artwork = if (keepArt) it.artwork else null)
            }
            is WireMessage.Apps -> _state.update { it.copy(apps = message.apps) }
            is WireMessage.ArtworkMessage -> {
                val bitmap = runCatching {
                    BitmapFactory.decodeByteArray(message.artwork.jpeg, 0, message.artwork.jpeg.size)
                }.getOrNull()
                if (bitmap != null) _state.update { it.copy(artwork = ArtworkImage(message.artwork.id, bitmap)) }
            }
            is WireMessage.Response -> {
                val command = pendingCommands.remove(message.id)
                message.error?.let {
                    AppLog.i(TAG, "${command ?: "?"} failed: ${it.message}")
                    showNotice(it.message)
                }
            }
            is WireMessage.Goodbye -> {
                // Only sent for a Mac-side revoke or Disconnect: hold auto-connect until the app reopens.
                AppLog.i(TAG, "Mac said goodbye: ${message.reason}")
                userClosed = true
                autoBlock = AutoBlock.SESSION
                val hostId = activeHostId
                closeConnection()
                setPhase(Phase.Failed(hostId, message.reason))
            }
            is WireMessage.Pong, is WireMessage.Ping, is WireMessage.Command -> Unit
        }
    }

    /** Sends a command to the connected Mac. Pointer traffic is fire-and-forget. */
    fun send(command: RemoteCommand) {
        val connection = connection ?: return
        if (phase !is Phase.Connected) return
        val envelope = CommandEnvelope(command = command)
        if (envelope.wantsResponse) {
            if (pendingCommands.size > 64) pendingCommands.clear()
            pendingCommands[envelope.id] = command.type
        }
        connection.send(WireMessage.Command(envelope))
    }

    fun showNotice(text: String) {
        _state.update { it.copy(notice = text) }
        noticeJob?.cancel()
        noticeJob = scope.launch {
            delay(4_000)
            _state.update { it.copy(notice = null) }
        }
    }

    private fun startHeartbeat() {
        heartbeatJob?.cancel()
        heartbeatJob = scope.launch {
            while (isActive) {
                delay(5_000)
                if (phase !is Phase.Connected) return@launch
                if (System.currentTimeMillis() - lastHeard > 15_000) {
                    connection?.close(SecureConnection.CloseReason.Failed("Timed out"))
                    return@launch
                }
                pingCounter++
                connection?.send(WireMessage.Ping(pingCounter))
            }
        }
    }

    // MARK: Teardown and reconnect

    private fun connectionClosed(reason: SecureConnection.CloseReason) {
        val wasConnected = phase is Phase.Connected
        val hostId = activeHostId
        val reachedTcp = attemptReady
        AppLog.i(TAG, "Connection closed: $reason (phase=${phase.describe()}, tcp=$reachedTcp, userClosed=$userClosed)")
        closeConnection()
        if (userClosed) return
        val p = phase
        val isTrusted = hostId != null && trusted.any { it.id == hostId }
        when {
            p is Phase.Pairing -> setPhase(Phase.Failed(hostId,
                if (reachedTcp) "Pairing was cancelled on the Mac."
                else hostId?.let { manualFailureMessage(it) } ?: "Couldn’t connect to the Mac."))
            p is Phase.Failed -> return
            // Refused, timed out, or a bare EOF before the handshake (the Mac's sessions are full): all retryable.
            hostId != null && (isTrusted || wasConnected) -> {
                if (!reachedTcp) browser.refresh()
                scheduleReconnect(hostId)
            }
            else -> {
                setPhase(Phase.Failed(hostId, "Couldn’t connect to the Mac."))
                browser.refresh()
            }
        }
    }

    private fun scheduleReconnect(hostId: UUID) {
        if (!isForeground) {
            AppLog.i(TAG, "Not reconnecting while in the background")
            reconnectAttempt = 0
            setPhase(Phase.Idle)
            return
        }
        if (reconnectAttempt >= MAX_RECONNECTS) {
            AppLog.i(TAG, "Giving up on $hostId after $reconnectAttempt retries; will retry when the app reopens or the Mac reappears")
            reconnectAttempt = 0
            setPhase(Phase.Failed(hostId, manualFailureMessage(hostId)
                ?: "Couldn’t reach the Mac. Check that both devices are on the same network."))
            browser.refresh()
            return
        }
        val delayMs = (min(8.0, 0.5 * 2.0.pow(reconnectAttempt)) * 1000).toLong()
        reconnectAttempt++
        AppLog.i(TAG, "Reconnect #$reconnectAttempt to $hostId in $delayMs ms")
        setPhase(Phase.Connecting(hostId, isReconnect = true))
        reconnectJob?.cancel()
        reconnectJob = scope.launch {
            delay(delayMs)
            reconnectJob = null
            connect(hostId, isReconnect = true, auto = true)
        }
    }

    private fun fail(message: String, block: AutoBlock?) {
        val hostId = activeHostId
        AppLog.i(TAG, "Failed: $message" + (block?.let { " (auto-connect held: $it)" } ?: ""))
        userClosed = true
        if (block != null) autoBlock = block
        closeConnection()
        setPhase(Phase.Failed(hostId, message))
    }

    private fun closeConnection() {
        resolveJob?.cancel()
        resolveJob = null
        connectTimeoutJob?.cancel()
        heartbeatJob?.cancel()
        val connection = connection
        this.connection = null
        handshake = null
        connection?.close()
        pendingCommands.clear()
        _state.update { it.copy(hostState = null, apps = emptyList(), artwork = null) }
    }

    private fun Phase.describe(): String = when (this) {
        is Phase.Idle -> "idle"
        is Phase.Connecting -> "connecting(${hostId}, reconnect=$isReconnect)"
        is Phase.Pairing -> "pairing(${hostId}, code=${if (code != null) "shown" else "none"})"
        is Phase.Connected -> "connected($hostId)"
        is Phase.Failed -> "failed($hostId)"
    }

    private companion object {
        const val TAG = "RemoteClient"
        const val MAX_RECONNECTS = 6
        const val RESOLVE_TIMEOUT_MS = 5_000L
        const val DISCOVERY_GRACE_MS = 1_500L
    }
}
