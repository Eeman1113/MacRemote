package com.eeman1113.macremote.client

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.eeman1113.macremote.diagnostics.AppLog
import com.eeman1113.macremote.protocol.ProtocolInfo
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.UUID
import java.util.concurrent.Executor

/**
 * A Mac advertising MacRemote Host over Bonjour. [addresses] is ordered best first and is never empty.
 * The host's port is ephemeral, so an address is only good until the next resolve.
 */
data class DiscoveredMac(val id: UUID, val name: String, val addresses: List<InetSocketAddress>) {
    val address: InetSocketAddress get() = addresses.first()
}

/**
 * Finds MacRemote hosts with Android's DNS-SD (NsdManager) and resolves each to its addresses and
 * the host ID from its TXT record. Results are delivered on the main thread.
 *
 * Stopping keeps the last results (so the app can reconnect straight away on return); every start
 * begins a new generation, and entries that aren't seen again within [PRUNE_AFTER_MS] are dropped.
 */
class MacBrowser(context: Context, private val onChange: (Map<UUID, DiscoveredMac>) -> Unit, private val onError: (String?) -> Unit) {
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val main = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { main.post(it) }

    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    /** False after [stop]; stops a pending retry from restarting discovery in the background. */
    private var wantRunning = false

    private class Entry(val mac: DiscoveredMac, val generation: Int)

    /** Keyed by service name. */
    private val found = mutableMapOf<String, Entry>()
    private var generation = 0
    private val callbacks = mutableMapOf<String, Any>()
    private val resolveQueue = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private var lastRefresh = 0L

    val isRunning: Boolean get() = discoveryListener != null

    fun start() {
        wantRunning = true
        if (discoveryListener != null) return
        generation++
        val gen = generation
        AppLog.i(TAG, "Discovery starting (generation $gen, ${found.size} remembered)")
        multicastLock = wifi.createMulticastLock("MacRemote").apply {
            setReferenceCounted(false)
            runCatching { acquire() }.onFailure { AppLog.w(TAG, "Multicast lock failed", it) }
        }
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {
                main.post {
                    AppLog.i(TAG, "Discovery started")
                    onError(null)
                }
            }
            override fun onDiscoveryStopped(serviceType: String) {
                main.post { AppLog.i(TAG, "Discovery stopped") }
            }
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                main.post {
                    AppLog.w(TAG, "Discovery failed to start: error $errorCode; retrying in 3 s")
                    if (discoveryListener !== this) return@post
                    discoveryListener = null
                    releaseLock()
                    onError("Couldn’t look for Macs on this network (error $errorCode).")
                    main.postDelayed({ if (wantRunning) start() }, 3_000)
                }
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                main.post { AppLog.w(TAG, "Stopping discovery failed: error $errorCode") }
            }
            override fun onServiceFound(info: NsdServiceInfo) {
                main.post {
                    if (discoveryListener !== this) return@post
                    AppLog.i(TAG, "Service found: ${info.serviceName}")
                    resolve(info)
                }
            }
            override fun onServiceLost(info: NsdServiceInfo) {
                main.post {
                    if (discoveryListener !== this) return@post
                    AppLog.i(TAG, "Service lost: ${info.serviceName}")
                    lost(info.serviceName)
                }
            }
        }
        discoveryListener = listener
        try {
            nsd.discoverServices(ProtocolInfo.SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            AppLog.w(TAG, "discoverServices threw", e)
            discoveryListener = null
            releaseLock()
            onError("Couldn’t look for Macs: ${e.message}")
            main.postDelayed({ if (wantRunning) start() }, 3_000)
            return
        }
        // Forget services from earlier runs that don't show up again.
        main.postDelayed({ prune(gen) }, PRUNE_AFTER_MS)
    }

    /** Stops browsing. The last results are kept until the next start confirms or prunes them. */
    fun stop() {
        wantRunning = false
        stopDiscovery()
    }

    private fun stopDiscovery() {
        val listener = discoveryListener ?: return
        discoveryListener = null
        AppLog.i(TAG, "Discovery stopping")
        runCatching { nsd.stopServiceDiscovery(listener) }.onFailure { AppLog.w(TAG, "stopServiceDiscovery threw", it) }
        if (Build.VERSION.SDK_INT >= 34) {
            callbacks.values.forEach { cb ->
                runCatching { nsd.unregisterServiceInfoCallback(cb as NsdManager.ServiceInfoCallback) }
            }
        }
        callbacks.clear()
        resolveQueue.clear()
        resolving = false
        releaseLock()
    }

    private fun releaseLock() {
        runCatching { multicastLock?.release() }
        multicastLock = null
    }

    /** Re-resolve everything (e.g. after a connection failure, in case the Mac's address or port changed). */
    fun refresh() {
        if (discoveryListener == null) return
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastRefresh < 5_000) return
        lastRefresh = now
        AppLog.i(TAG, "Refreshing discovery")
        stopDiscovery()
        start()
    }

    private fun prune(gen: Int) {
        if (discoveryListener == null || generation != gen) return
        val stale = found.filterValues { it.generation < gen }.keys
        if (stale.isEmpty()) return
        AppLog.i(TAG, "Dropping services not seen again: ${stale.joinToString()}")
        stale.forEach { found.remove(it) }
        publish()
    }

    private fun resolve(info: NsdServiceInfo) {
        if (Build.VERSION.SDK_INT >= 34) {
            if (callbacks.containsKey(info.serviceName)) return
            val name = info.serviceName
            val callback = object : NsdManager.ServiceInfoCallback {
                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {
                    if (callbacks[name] !== this) return
                    callbacks.remove(name)
                    AppLog.w(TAG, "Service info callback failed for $name: error $errorCode; using resolveService")
                    legacyResolve(info)
                }
                override fun onServiceUpdated(updated: NsdServiceInfo) {
                    if (callbacks[name] === this) resolved(updated)
                }
                override fun onServiceLost() {
                    if (callbacks[name] !== this) return
                    AppLog.i(TAG, "Service lost (info callback): $name")
                    lost(name)
                }
                override fun onServiceInfoCallbackUnregistered() = Unit
            }
            callbacks[name] = callback
            try {
                nsd.registerServiceInfoCallback(info, mainExecutor, callback)
            } catch (e: Exception) {
                callbacks.remove(name)
                AppLog.w(TAG, "registerServiceInfoCallback threw for $name; using resolveService", e)
                legacyResolve(info)
            }
        } else {
            legacyResolve(info)
        }
    }

    private fun legacyResolve(info: NsdServiceInfo) {
        if (resolveQueue.none { it.serviceName == info.serviceName }) resolveQueue.addLast(info)
        resolveNext()
    }

    @Suppress("DEPRECATION")
    private fun resolveNext() {
        if (resolving || discoveryListener == null) return
        val next = resolveQueue.removeFirstOrNull() ?: return
        resolving = true
        val listener = discoveryListener
        try {
            nsd.resolveService(next, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    main.post {
                        if (discoveryListener !== listener) return@post
                        resolving = false
                        if (errorCode == NsdManager.FAILURE_ALREADY_ACTIVE) {
                            resolveQueue.addFirst(next)
                            main.postDelayed({ resolveNext() }, 300)
                        } else {
                            AppLog.w(TAG, "Resolve failed for ${next.serviceName}: error $errorCode")
                            resolveNext()
                        }
                    }
                }
                override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                    main.post {
                        if (discoveryListener !== listener) return@post
                        resolving = false
                        resolved(serviceInfo)
                        resolveNext()
                    }
                }
            })
        } catch (e: Exception) {
            resolving = false
            AppLog.w(TAG, "resolveService threw for ${next.serviceName}", e)
        }
    }

    private fun resolved(info: NsdServiceInfo) {
        if (discoveryListener == null) return
        val idBytes = info.attributes[ProtocolInfo.TXT_HOST_ID]
        val id = idBytes?.let { runCatching { UUID.fromString(String(it, Charsets.UTF_8)) }.getOrNull() }
        if (id == null) {
            AppLog.w(TAG, "Resolved ${info.serviceName} without a valid host ID; ignoring")
            return
        }
        val addresses = orderedAddresses(info).map { InetSocketAddress(it, info.port) }
        if (addresses.isEmpty() || info.port <= 0) {
            AppLog.i(TAG, "Resolved ${info.serviceName} but no usable address yet (port ${info.port})")
            return
        }
        val mac = DiscoveredMac(id, unescape(info.serviceName), addresses)
        val previous = found[info.serviceName]
        found[info.serviceName] = Entry(mac, generation)
        if (previous?.mac != mac) {
            AppLog.i(TAG, "Resolved ${info.serviceName} id=$id -> ${addresses.joinToString { describe(it) }}")
        }
        publish()
    }

    /** Usable IPv4 first, then routable IPv6, then link-local (scoped IPv6 before unscoped). */
    private fun orderedAddresses(info: NsdServiceInfo): List<InetAddress> {
        val addresses: List<InetAddress> = if (Build.VERSION.SDK_INT >= 34) {
            info.hostAddresses
        } else {
            listOfNotNull(@Suppress("DEPRECATION") info.host)
        }
        fun rank(a: InetAddress): Int = when {
            a.isLoopbackAddress || a.isAnyLocalAddress -> 9
            a is Inet4Address && !a.isLinkLocalAddress -> 0
            a is Inet6Address && !a.isLinkLocalAddress -> 1
            a is Inet4Address -> 2
            a is Inet6Address && a.scopeId != 0 -> 3
            else -> 4
        }
        return addresses.distinct().filter { rank(it) < 9 }.sortedBy { rank(it) }
    }

    private fun lost(serviceName: String) {
        if (Build.VERSION.SDK_INT >= 34) {
            (callbacks.remove(serviceName) as? NsdManager.ServiceInfoCallback)?.let { runCatching { nsd.unregisterServiceInfoCallback(it) } }
        }
        if (found.remove(serviceName) != null) publish()
    }

    private fun publish() {
        onChange(found.values.associate { it.mac.id to it.mac })
    }

    /** NSD sometimes hands back DNS-escaped names like `Eeman\032MacBook`. */
    private fun unescape(name: String): String {
        if (!name.contains('\\')) return name
        val bytes = java.io.ByteArrayOutputStream()
        var i = 0
        while (i < name.length) {
            val c = name[i]
            if (c == '\\' && i + 3 < name.length && name.substring(i + 1, i + 4).all { it.isDigit() }) {
                bytes.write(name.substring(i + 1, i + 4).toInt())
                i += 4
            } else if (c == '\\' && i + 1 < name.length) {
                bytes.write(name[i + 1].toString().toByteArray())
                i += 2
            } else {
                bytes.write(c.toString().toByteArray())
                i++
            }
        }
        return bytes.toString("UTF-8")
    }

    companion object {
        private const val TAG = "MacBrowser"
        private const val PRUNE_AFTER_MS = 12_000L

        fun describe(address: InetSocketAddress): String {
            val host = address.address?.hostAddress ?: address.hostString
            return if (host.contains(':')) "[$host]:${address.port}" else "$host:${address.port}"
        }
    }
}
