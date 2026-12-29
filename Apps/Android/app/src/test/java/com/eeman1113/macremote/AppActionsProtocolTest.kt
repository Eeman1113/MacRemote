package com.eeman1113.macremote

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import com.eeman1113.macremote.client.ClientUiState
import com.eeman1113.macremote.client.Phase
import com.eeman1113.macremote.protocol.AppAction
import com.eeman1113.macremote.protocol.AppActionSection
import com.eeman1113.macremote.protocol.AppActionStyle
import com.eeman1113.macremote.protocol.AppActions
import com.eeman1113.macremote.protocol.AppActionsRequest
import com.eeman1113.macremote.protocol.CommandEnvelope
import com.eeman1113.macremote.protocol.HostFeature
import com.eeman1113.macremote.protocol.RemoteCommand
import com.eeman1113.macremote.protocol.WireCoding
import com.eeman1113.macremote.protocol.WireMessage
import com.eeman1113.macremote.ui.AppActionIcons
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

/** App actions JSON, checked against the fixtures MacRemoteKit's `AppActionsProtocolTests` pins for Swift. */
class AppActionsProtocolTest {
    private val requestId = UUID.fromString("E621E1F8-C36C-495A-93FC-0C247A3E6E5F")

    // Copied verbatim from Packages/MacRemoteKit/Tests/MacRemoteKitTests/AppActionsTests.swift.
    private val requestJson = """{"body":{"bundleID":"com.google.Chrome","requestID":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"},"type":"appActionsRequest"}"""
    private val menuJson = """{"body":{"bundleID":"com.google.Chrome","hint":"Allow it","requestID":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","sections":[{"actions":[{"id":"tab:12:3","isActive":true,"style":"normal","subtitle":"github.com","systemImage":"globe","title":"Docs"}],"title":"Tabs"},{"actions":[{"id":"quit","style":"destructive","systemImage":"xmark.circle","title":"Quit Chrome"}],"title":""}]},"type":"appActions"}"""
    private val emptyMenuJson = """{"body":{"bundleID":"com.apple.TextEdit","requestID":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","sections":[]},"type":"appActions"}"""
    private val commandJson = """{"actionID":"tab:12:3","bundleID":"com.google.Chrome","type":"app.action"}"""

    private val menu = AppActions(requestId, "com.google.Chrome", listOf(
        AppActionSection("Tabs", listOf(AppAction("tab:12:3", "Docs", "github.com", "globe", AppActionStyle.NORMAL, true))),
        AppActionSection("", listOf(AppAction("quit", "Quit Chrome", systemImage = "xmark.circle", style = AppActionStyle.DESTRUCTIVE))),
    ), hint = "Allow it")

    /** Structural JSON equality (key order and escaping of "/" may differ; values may not). */
    private fun sameJson(a: Any?, b: Any?): Boolean = when {
        a is JSONObject && b is JSONObject -> {
            val keysA = a.keys().asSequence().toSet()
            keysA == b.keys().asSequence().toSet() && keysA.all { sameJson(a.get(it), b.get(it)) }
        }
        a is JSONArray && b is JSONArray -> a.length() == b.length() && (0 until a.length()).all { sameJson(a.get(it), b.get(it)) }
        a is Number && b is Number -> java.math.BigDecimal(a.toString()).compareTo(java.math.BigDecimal(b.toString())) == 0
        else -> a == b
    }

    @Test
    fun requestAndCommandMatchSwift() {
        val actual = String(WireCoding.encodeMessage(WireMessage.AppActionsRequestMessage(AppActionsRequest(requestId, "com.google.Chrome"))))
        assertTrue("Got $actual", sameJson(JSONObject(requestJson), JSONObject(actual)))
        val command = WireCoding.encodeCommand(RemoteCommand.AppAction("com.google.Chrome", "tab:12:3"))
        assertTrue("Got $command", sameJson(JSONObject(commandJson), command))
        assertTrue("app.action wants a response so errors show", CommandEnvelope(command = RemoteCommand.AppAction("a.b", "quit")).wantsResponse)
    }

    @Test
    fun menusDecodeLikeSwift() {
        assertEquals(WireMessage.AppActionsMessage(menu), WireCoding.decodeMessage(menuJson.toByteArray()))
        assertEquals(WireMessage.AppActionsMessage(AppActions(requestId, "com.apple.TextEdit", emptyList())),
            WireCoding.decodeMessage(emptyMenuJson.toByteArray()))
        // And the Kotlin encoder writes what Swift writes (absent keys for nulls).
        assertTrue(sameJson(JSONObject(menuJson).getJSONObject("body"), JSONObject(WireCoding.encodeAppActions(menu).toString())))
        assertTrue(sameJson(JSONObject(emptyMenuJson).getJSONObject("body"),
            JSONObject(WireCoding.encodeAppActions(AppActions(requestId, "com.apple.TextEdit", emptyList())).toString())))
    }

    @Test
    fun unknownStylesAndMissingOptionalsAreTolerated() {
        val future = """{"type":"appActions","body":{"bundleID":"a.b","requestID":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","sections":[{"title":"","actions":[{"id":"x","title":"X","style":"sparkly"}]}],"extra":1}}"""
        val decoded = (WireCoding.decodeMessage(future.toByteArray()) as WireMessage.AppActionsMessage).actions
        val action = decoded.sections.single().actions.single()
        assertEquals(AppActionStyle.NORMAL, action.style)
        assertEquals(null, action.isActive)
        assertEquals(null, action.subtitle)
        assertEquals(null, decoded.hint)
    }

    @Test
    fun oldHostsDontGetMenus() {
        fun state(json: String) = WireCoding.decodeHostState(JSONObject(json))
        val connected = ClientUiState(phase = Phase.Connected(UUID.randomUUID()))
        val old = state("""{"hostName":"Mac","permissions":{"canPostEvents":true}}""")
        assertFalse(connected.copy(hostState = old).supportsAppActions)
        val previous = state("""{"features":["window","files"],"hostName":"Mac","permissions":{"canPostEvents":true}}""")
        assertFalse(connected.copy(hostState = previous).supportsAppActions)
        assertTrue(connected.copy(hostState = previous).supportsFiles)
        val new = state("""{"features":["window","files","appActions","somethingNew"],"hostName":"Mac","permissions":{"canPostEvents":true}}""")
        assertTrue(connected.copy(hostState = new).supportsAppActions)
        assertTrue(new.supports(HostFeature.APP_ACTIONS))
        assertFalse("Not connected means no menus", ClientUiState(hostState = new).supportsAppActions)
    }

    @Test
    fun everySymbolTheMacSendsHasAnIcon() {
        // Symbols used by AppActionMenu.build in MacRemoteKit.
        for (symbol in listOf("arrow.up.forward.app", "globe", "plus.square.on.square", "macwindow.badge.plus", "eyeglasses", "eye.slash", "xmark.circle")) {
            assertNotEquals(symbol, Icons.Rounded.ChevronRight, AppActionIcons.icon(symbol))
        }
        assertEquals(Icons.Rounded.ChevronRight, AppActionIcons.icon(null))
        assertEquals(Icons.Rounded.ChevronRight, AppActionIcons.icon("something.new"))
    }
}
