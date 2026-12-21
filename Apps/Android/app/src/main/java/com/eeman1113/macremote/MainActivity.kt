package com.eeman1113.macremote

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
}
