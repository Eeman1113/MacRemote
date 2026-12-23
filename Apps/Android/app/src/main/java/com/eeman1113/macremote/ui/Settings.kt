package com.eeman1113.macremote.ui

import android.content.Context
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf

/**
 * User preferences (pointer speed, scrolling direction, haptics), persisted in SharedPreferences
 * and exposed as Compose snapshot state so every screen recomposes when they change.
 */
@Stable
class RemoteSettings(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private var _pointerSpeed by mutableFloatStateOf(
        prefs.getFloat(KEY_POINTER_SPEED, DEFAULT_POINTER_SPEED).coerceIn(POINTER_SPEED_RANGE),
    )
    private var _naturalScrolling by mutableStateOf(prefs.getBoolean(KEY_NATURAL_SCROLLING, true))
    private var _haptics by mutableStateOf(prefs.getBoolean(KEY_HAPTICS, true))
    private var _swipeBetweenPages by mutableStateOf(prefs.getBoolean(KEY_SWIPE_BETWEEN_PAGES, true))
    private var _windowShowsStats by mutableStateOf(prefs.getBoolean(KEY_WINDOW_SHOWS_STATS, false))

    /** Pointer gain multiplier, [POINTER_SPEED_RANGE]. */
    var pointerSpeed: Float
        get() = _pointerSpeed
        set(value) {
            val clamped = value.coerceIn(POINTER_SPEED_RANGE)
            if (clamped == _pointerSpeed) return
            _pointerSpeed = clamped
            prefs.edit().putFloat(KEY_POINTER_SPEED, clamped).apply()
        }

    /** Content follows the fingers when scrolling, like a Mac trackpad. */
    var naturalScrolling: Boolean
        get() = _naturalScrolling
        set(value) {
            if (value == _naturalScrolling) return
            _naturalScrolling = value
            prefs.edit().putBoolean(KEY_NATURAL_SCROLLING, value).apply()
        }

    var haptics: Boolean
        get() = _haptics
        set(value) {
            if (value == _haptics) return
            _haptics = value
            prefs.edit().putBoolean(KEY_HAPTICS, value).apply()
        }

    /** A fast two-finger horizontal swipe goes Back / Forward, like "Swipe between pages" on a Mac. */
    var swipeBetweenPages: Boolean
        get() = _swipeBetweenPages
        set(value) {
            if (value == _swipeBetweenPages) return
            _swipeBetweenPages = value
            prefs.edit().putBoolean(KEY_SWIPE_BETWEEN_PAGES, value).apply()
        }

    /** Window shows its stream details panel. */
    var windowShowsStats: Boolean
        get() = _windowShowsStats
        set(value) {
            if (value == _windowShowsStats) return
            _windowShowsStats = value
            prefs.edit().putBoolean(KEY_WINDOW_SHOWS_STATS, value).apply()
        }

    companion object {
        const val PREFS_NAME = "settings"
        const val KEY_POINTER_SPEED = "pointerSpeed"
        const val KEY_NATURAL_SCROLLING = "naturalScrolling"
        const val KEY_HAPTICS = "haptics"
        const val KEY_SWIPE_BETWEEN_PAGES = "swipeBetweenPages"
        const val KEY_WINDOW_SHOWS_STATS = "windowShowsStats"
        const val DEFAULT_POINTER_SPEED = 1.6f
        val POINTER_SPEED_RANGE = 0.6f..3.5f
    }
}

val LocalRemoteSettings = staticCompositionLocalOf<RemoteSettings> {
    error("LocalRemoteSettings not provided. Wrap the UI in CompositionLocalProvider(LocalRemoteSettings provides RemoteSettings(context)).")
}
