package com.eeman1113.macremote.protocol

import java.util.UUID

// App actions: long-press an app in Controls > Apps for a menu the Mac builds (browser tabs, New Tab,
// New Window, Hide, Quit). Mirror of MacRemoteKit `AppActionsProtocol.swift`.
//
// Phone to Mac: `appActionsRequest`; the Mac answers with `appActions`. Running an entry is the
// `app.action` command, which gets the normal response. Action IDs are opaque: the phone only echoes back
// an ID the Mac gave it, and the Mac re-validates everything. Never send either to a host that doesn't
// list `HostFeature.APP_ACTIONS`: older hosts close the session on unknown messages.

data class AppActionsRequest(val requestId: UUID = UUID.randomUUID(), val bundleId: String)

enum class AppActionStyle(val wire: String) {
    NORMAL("normal"),
    /** Shown in red; the phone asks for confirmation first (Quit). */
    DESTRUCTIVE("destructive"),
    ;

    companion object {
        fun fromWire(value: String): AppActionStyle? = entries.firstOrNull { it.wire == value }
    }
}

data class AppAction(
    /** Opaque; sent back unchanged in `app.action`. */
    val id: String,
    val title: String,
    val subtitle: String? = null,
    /** SF Symbol name; [AppActionIcons] maps the ones the Mac sends to Material icons. */
    val systemImage: String? = null,
    val style: AppActionStyle = AppActionStyle.NORMAL,
    /** The current item, e.g. a browser window's active tab. */
    val isActive: Boolean? = null,
)

data class AppActionSection(
    /** Empty for an untitled group. */
    val title: String,
    val actions: List<AppAction>,
)

data class AppActions(
    val requestId: UUID,
    val bundleId: String,
    val sections: List<AppActionSection>,
    /** Why something is missing (e.g. the Automation permission for reading tabs). */
    val hint: String? = null,
)
