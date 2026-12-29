package com.eeman1113.macremote

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.content.pm.ActivityInfo
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.ui.LocalRemoteSettings
import com.eeman1113.macremote.ui.MacRemoteTheme
import com.eeman1113.macremote.ui.RemoteSettings
import com.eeman1113.macremote.ui.RootScreen

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)
        // Portrait on phones; the Window tab allows landscape while it's on screen.
        requestedOrientation = defaultOrientation(this)
        val client = (application as MacRemoteApp).client
        // Share › MacRemote. Not on a restore (the share was already handled before the activity was recreated).
        if (savedInstanceState == null) handleShare(intent)
        setContent {
            val settings = remember { RemoteSettings(applicationContext) }
            CompositionLocalProvider(LocalRemoteClient provides client, LocalRemoteSettings provides settings) {
                MacRemoteTheme {
                    RootScreen()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShare(intent)
    }

    /** Photos, videos or any files shared to MacRemote from another app go to the Mac (Send to Mac). */
    private fun handleShare(intent: Intent?) {
        val intent = intent ?: return
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE) return
        val client = (application as MacRemoteApp).client
        val uris = sharedUris(intent)
        if (uris.isEmpty()) {
            client.files.showMessage("MacRemote sends photos, videos and files. There was no file to send.")
        } else {
            client.sendFiles(uris)
        }
        // Handled: don't send the same files again if the activity is recreated with this intent.
        intent.action = Intent.ACTION_MAIN
    }

    companion object {
        /** The content URIs of an ACTION_SEND / ACTION_SEND_MULTIPLE intent (read access is granted with it). */
        fun sharedUris(intent: Intent): List<Uri> {
            val uris = when (intent.action) {
                Intent.ACTION_SEND -> listOfNotNull(
                    if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                    else @Suppress("DEPRECATION") (intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri),
                )
                Intent.ACTION_SEND_MULTIPLE -> (
                    if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                    else @Suppress("DEPRECATION") intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                    ).orEmpty()
                else -> emptyList()
            }
            val fromClip = intent.clipData?.let { clip -> (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri } }.orEmpty()
            // Only content:// URIs: never read the app's own files through a file:// URI someone hands us.
            return (uris.ifEmpty { fromClip }).filter { it.scheme == "content" }.distinct()
        }


        /** Phones stay portrait outside Window, like the iPhone app; tablets rotate freely. */
        fun defaultOrientation(context: Context): Int =
            if (context.resources.configuration.smallestScreenWidthDp >= 600) ActivityInfo.SCREEN_ORIENTATION_FULL_USER
            else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
    }
}
