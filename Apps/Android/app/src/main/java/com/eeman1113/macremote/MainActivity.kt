package com.eeman1113.macremote

import android.content.Context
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
        setContent {
            val settings = remember { RemoteSettings(applicationContext) }
            CompositionLocalProvider(LocalRemoteClient provides client, LocalRemoteSettings provides settings) {
                MacRemoteTheme {
                    RootScreen()
                }
            }
        }
    }

    companion object {
        /** Phones stay portrait outside Window, like the iPhone app; tablets rotate freely. */
        fun defaultOrientation(context: Context): Int =
            if (context.resources.configuration.smallestScreenWidthDp >= 600) ActivityInfo.SCREEN_ORIENTATION_FULL_USER
            else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
    }
}
