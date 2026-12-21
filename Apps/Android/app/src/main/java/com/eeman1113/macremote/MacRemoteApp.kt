package com.eeman1113.macremote

import android.app.Application
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import com.eeman1113.macremote.client.RemoteClient
import com.eeman1113.macremote.diagnostics.AppLog

class MacRemoteApp : Application() {
    lateinit var client: RemoteClient
        private set

    override fun onCreate() {
        super.onCreate()
        AppLog.init(this)
        client = RemoteClient(this)
        AppLog.stateSummary = {
            val state = client.state.value
            buildString {
                appendLine("Phase: ${state.phase}")
                appendLine("Connected Mac: ${state.connectedHostName ?: "none"}")
                appendLine("Macs: " + state.hosts.joinToString { "${it.name} [${if (it.isTrusted) "trusted" else "new"}, ${it.availability}]" }.ifEmpty { "none" })
                state.browserError?.let { appendLine("Discovery error: $it") }
                state.hostState?.let { appendLine("Mac accessibility granted: ${it.canPostEvents}") }
            }
        }
        // Browse and stay connected while any activity is visible; drop the socket in the background.
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                AppLog.i("App", "Foreground")
                client.onForeground()
            }
            override fun onStop(owner: LifecycleOwner) {
                AppLog.i("App", "Background")
                client.onBackground()
            }
        })
    }
}
