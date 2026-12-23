package com.eeman1113.macremote.ui

import android.content.Context
import android.text.InputType
import android.text.Selection
import android.text.SpannableStringBuilder
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material3.IconButton
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Backspace
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.KeyboardReturn
import androidx.compose.material.icons.automirrored.rounded.KeyboardTab
import androidx.compose.material.icons.automirrored.rounded.Undo
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.Dashboard
import androidx.compose.material.icons.rounded.DisabledByDefault
import androidx.compose.material.icons.rounded.FilterNone
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.LibraryAdd
import androidx.compose.material.icons.rounded.OpenInFull
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Screenshot
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SelectAll
import androidx.compose.material.icons.rounded.SpaceBar
import androidx.compose.material.icons.rounded.VerticalAlignBottom
import androidx.compose.material.icons.rounded.VerticalAlignTop
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.protocol.KeyModifier
import com.eeman1113.macremote.protocol.MacKeyCode
import com.eeman1113.macremote.protocol.RemoteCommand

@Composable
fun KeyboardScreen(contentPadding: PaddingValues, onChooseMac: () -> Unit) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    if (!state.isConnected) {
        NotConnectedView(onChooseMac = onChooseMac, contentPadding = contentPadding)
        return
    }

    var isTyping by remember { mutableStateOf(false) }
    var modifiers by remember { mutableStateOf(emptySet<KeyModifier>()) }
    var echo by remember { mutableStateOf("") }

    fun handleText(text: String) {
        // Modifier shortcuts, Return for newlines, text for the rest; the preview tracks what was sent.
        modifiers = RemoteTyping.send(text, modifiers, client::send) { echo = RemoteTyping.appending(it, echo) }
    }

    fun handleDelete() {
        if (echo.isNotEmpty()) echo = echo.dropLast(1)
        client.send(RemoteCommand.Key(MacKeyCode.DELETE, modifiers))
    }

    LaunchedEffect(state.isConnected) { if (!state.isConnected) isTyping = false }
    EndTypingWhenImeHides(isTyping) { isTyping = false }
    val density = LocalDensity.current
    val imeBottomPx = WindowInsets.ime.getBottom(density)

    val layoutDirection = LocalLayoutDirection.current
    val imeBottom = with(density) { imeBottomPx.toDp() }
    val bottomPadding = maxOf(contentPadding.calculateBottomPadding(), imeBottom)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                start = contentPadding.calculateStartPadding(layoutDirection),
                end = contentPadding.calculateEndPadding(layoutDirection),
                top = contentPadding.calculateTopPadding(),
                bottom = bottomPadding,
            )
            .verticalScroll(rememberScrollState())
            .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        ConnectionPill()
        TypingCard(
            isTyping = isTyping,
            echo = echo,
            onTypingChange = { isTyping = it },
            onClear = { echo = "" },
            onText = ::handleText,
            onDelete = ::handleDelete,
        )
        ModifierRow(modifiers) { modifiers = it }
        SpecialKeys { code ->
            client.send(RemoteCommand.Key(code, modifiers))
            modifiers = emptySet()
        }
        Shortcuts()
        if (state.hostState?.canPostEvents == false) {
            PermissionHint()
        }
    }
}

@Composable
private fun TypingCard(
    isTyping: Boolean,
    echo: String,
    onTypingChange: (Boolean) -> Unit,
    onClear: () -> Unit,
    onText: (String) -> Unit,
    onDelete: () -> Unit,
) {
    val haptics = rememberHaptics()
    val tint by animateColorAsState(
        if (isTyping) RemoteColors.Indigo.copy(alpha = 0.18f) else Color.Transparent,
        animationSpec = tween(250),
        label = "typingTint",
    )
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .glass(RoundedCornerShape(28.dp), tint)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
            ) { if (!isTyping) onTypingChange(true) }
            .padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            AnimatedContent(
                targetState = isTyping,
                transitionSpec = { fadeIn(tween(200)) togetherWith fadeOut(tween(150)) },
                label = "typingLabel",
                modifier = Modifier.weight(1f),
            ) { typing ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(
                        if (typing) Icons.Rounded.Keyboard else Icons.Outlined.Keyboard,
                        contentDescription = null,
                        tint = if (typing) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                    )
                    Text(
                        if (typing) "Typing on your Mac" else "Keyboard",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
            AnimatedVisibility(
                visible = echo.isNotEmpty(),
                enter = scaleIn() + fadeIn(),
                exit = scaleOut() + fadeOut(),
            ) {
                // Clears only this preview; nothing is deleted on the Mac.
                IconButton(onClick = {
                    haptics.light()
                    onClear()
                }) {
                    Icon(
                        Icons.Rounded.Cancel,
                        contentDescription = "Clear typed text preview",
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            Button(
                onClick = {
                    haptics.light()
                    onTypingChange(!isTyping)
                },
                shape = RoundedCornerShape(percent = 50),
                colors = ButtonDefaults.buttonColors(containerColor = RemoteColors.Indigo, contentColor = Color.White),
            ) {
                Text(if (isTyping) "Done" else "Start Typing")
            }
        }
        TypingPreview(
            text = echo,
            isTyping = isTyping,
            placeholder = "Keys go straight to the Mac’s focused app as you type.",
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 60.dp),
        )
        KeyCapture(
            isActive = isTyping,
            onText = onText,
            onDelete = onDelete,
            modifier = Modifier
                .size(1.dp)
                .alpha(0.01f),
        )
    }
}

/** Latching modifier toggles. They apply to the next key or shortcut, then release. */
@Composable
private fun ModifierRow(modifiers: Set<KeyModifier>, onChange: (Set<KeyModifier>) -> Unit) {
    val haptics = rememberHaptics()
    val items = listOf(
        Triple("⌘", "Command", KeyModifier.COMMAND),
        Triple("⌥", "Option", KeyModifier.OPTION),
        Triple("⌃", "Control", KeyModifier.CONTROL),
        Triple("⇧", "Shift", KeyModifier.SHIFT),
    )
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        for ((glyph, name, modifier) in items) {
            val isOn = modifier in modifiers
            val tint by animateColorAsState(
                if (isOn) RemoteColors.Indigo.copy(alpha = 0.85f) else Color.Transparent,
                label = "modifierTint",
            )
            GlassTile(
                onClick = {
                    haptics.selection()
                    onChange(if (isOn) modifiers - modifier else modifiers + modifier)
                },
                modifier = Modifier
                    .weight(1f)
                    .heightIn(min = 48.dp),
                shape = RoundedCornerShape(16.dp),
                tint = tint,
                haptic = null,
                contentDescription = if (isOn) "$name, on" else name,
            ) {
                Text(
                    glyph,
                    fontSize = 22.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (isOn) Color.White else MaterialTheme.colorScheme.onSurface,
                )
            }
        }
    }
}

private class KeySpec(val label: String, val code: Int, val icon: ImageVector? = null, val glyph: String? = null, val mirrored: Boolean = false)

@Composable
private fun SpecialKeys(onKey: (Int) -> Unit) {
    val keys = remember {
        listOf(
            KeySpec("Escape", MacKeyCode.ESCAPE, glyph = "esc"),
            KeySpec("Tab", MacKeyCode.TAB, Icons.AutoMirrored.Rounded.KeyboardTab),
            KeySpec("Space", MacKeyCode.SPACE, Icons.Rounded.SpaceBar),
            KeySpec("Delete", MacKeyCode.DELETE, Icons.AutoMirrored.Rounded.Backspace),
            KeySpec("Page Up", MacKeyCode.PAGE_UP, Icons.Rounded.VerticalAlignTop),
            KeySpec("Up", MacKeyCode.UP, Icons.Rounded.KeyboardArrowUp),
            KeySpec("Page Down", MacKeyCode.PAGE_DOWN, Icons.Rounded.VerticalAlignBottom),
            KeySpec("Return", MacKeyCode.RETURN, Icons.AutoMirrored.Rounded.KeyboardReturn),
            KeySpec("Left", MacKeyCode.LEFT, Icons.AutoMirrored.Rounded.KeyboardArrowLeft),
            KeySpec("Down", MacKeyCode.DOWN, Icons.Rounded.KeyboardArrowDown),
            KeySpec("Right", MacKeyCode.RIGHT, Icons.AutoMirrored.Rounded.KeyboardArrowRight),
            KeySpec("Forward Delete", MacKeyCode.FORWARD_DELETE, Icons.AutoMirrored.Rounded.Backspace, mirrored = true),
        )
    }
    SimpleGrid(items = keys, columns = 4, key = { it.label }) { key ->
        KeyButton(key, showsLabel = false) { onKey(key.code) }
    }
}

private class Shortcut(val spec: KeySpec, val modifiers: Set<KeyModifier>)

@Composable
private fun Shortcuts() {
    val client = LocalRemoteClient.current
    val shortcuts = remember {
        val cmd = setOf(KeyModifier.COMMAND)
        fun ansi(c: Char) = MacKeyCode.ansi.getValue(c)
        listOf(
            Shortcut(KeySpec("Copy", ansi('c'), Icons.Rounded.ContentCopy), cmd),
            Shortcut(KeySpec("Paste", ansi('v'), Icons.Rounded.ContentPaste), cmd),
            Shortcut(KeySpec("Undo", ansi('z'), Icons.AutoMirrored.Rounded.Undo), cmd),
            Shortcut(KeySpec("Select All", ansi('a'), Icons.Rounded.SelectAll), cmd),
            Shortcut(KeySpec("Spotlight", MacKeyCode.SPACE, Icons.Rounded.Search), cmd),
            Shortcut(KeySpec("Switch App", MacKeyCode.TAB, Icons.Rounded.FilterNone), cmd),
            Shortcut(KeySpec("New Tab", ansi('t'), Icons.Rounded.LibraryAdd), cmd),
            Shortcut(KeySpec("Close Window", ansi('w'), Icons.Rounded.DisabledByDefault), cmd),
            Shortcut(KeySpec("Full Screen", ansi('f'), Icons.Rounded.OpenInFull), setOf(KeyModifier.COMMAND, KeyModifier.CONTROL)),
            Shortcut(KeySpec("Mission Control", MacKeyCode.UP, Icons.Rounded.Dashboard), setOf(KeyModifier.CONTROL)),
            Shortcut(KeySpec("Screenshot", ansi('5'), Icons.Rounded.Screenshot), setOf(KeyModifier.COMMAND, KeyModifier.SHIFT)),
            Shortcut(KeySpec("Refresh", ansi('r'), Icons.Rounded.Refresh), cmd),
        )
    }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(
            "Shortcuts",
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(start = 4.dp),
        )
        SimpleGrid(items = shortcuts, columns = 3, key = { it.spec.label }) { shortcut ->
            KeyButton(shortcut.spec, showsLabel = true) {
                client.send(RemoteCommand.Key(shortcut.spec.code, shortcut.modifiers))
            }
        }
    }
}

@Composable
private fun KeyButton(spec: KeySpec, showsLabel: Boolean, onClick: () -> Unit) {
    GlassTile(
        onClick = onClick,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = if (showsLabel) 64.dp else 52.dp),
        shape = RoundedCornerShape(16.dp),
        contentDescription = spec.label,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier.padding(horizontal = 4.dp, vertical = 8.dp),
        ) {
            if (spec.icon != null) {
                Icon(
                    spec.icon,
                    contentDescription = null,
                    modifier = Modifier
                        .size(24.dp)
                        .graphicsLayer { if (spec.mirrored) scaleX = -1f },
                )
            } else if (spec.glyph != null) {
                Text(spec.glyph, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            }
            if (showsLabel) {
                Text(
                    spec.label,
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

// region Key capture

/**
 * An invisible text editor that forwards every keystroke from the soft keyboard. It uses its
 * own [InputConnection] so commits, composing text, `deleteSurroundingText` and raw key events
 * all arrive here, with suggestions and autocorrect switched off.
 */
/** Hiding the soft keyboard (back gesture, the keyboard's own hide key) ends typing. */
@Composable
internal fun EndTypingWhenImeHides(isTyping: Boolean, onEnd: () -> Unit) {
    val density = LocalDensity.current
    val imeVisible = WindowInsets.ime.getBottom(density) > 0
    var sawIme by remember { mutableStateOf(false) }
    val currentOnEnd by rememberUpdatedState(onEnd)
    LaunchedEffect(isTyping, imeVisible) {
        when {
            !isTyping -> sawIme = false
            imeVisible -> sawIme = true
            sawIme -> {
                sawIme = false
                currentOnEnd()
            }
        }
    }
}

@Composable
internal fun KeyCapture(
    isActive: Boolean,
    onText: (String) -> Unit,
    onDelete: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val currentOnText by rememberUpdatedState(onText)
    val currentOnDelete by rememberUpdatedState(onDelete)

    AndroidView(
        modifier = modifier,
        factory = { context ->
            KeyCaptureView(context).apply {
                this.onText = { currentOnText(it) }
                this.onDelete = { currentOnDelete() }
            }
        },
        update = { view -> view.setActive(isActive) },
    )
}

private class KeyCaptureView(context: Context) : View(context) {
    var onText: (String) -> Unit = {}
    var onDelete: () -> Unit = {}
    private var active = false

    private val imm: InputMethodManager
        get() = context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager

    init {
        isFocusable = true
        isFocusableInTouchMode = true
    }

    fun setActive(value: Boolean) {
        if (value == active) return
        active = value
        if (value) {
            // Post so focus is requested once the view is attached and laid out.
            post {
                if (!active) return@post
                requestFocus()
                imm.restartInput(this)
                imm.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
            }
        } else {
            imm.hideSoftInputFromWindow(windowToken, 0)
            clearFocus()
        }
    }

    override fun onDetachedFromWindow() {
        if (active) imm.hideSoftInputFromWindow(windowToken, 0)
        super.onDetachedFromWindow()
    }

    override fun onCheckIsTextEditor(): Boolean = true

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection {
        // Visible-password + no-suggestions gives a normal keyboard without autocorrect,
        // auto-capitalisation or composing text on virtually every IME.
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT or
            InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD or
            InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        outAttrs.imeOptions = EditorInfo.IME_ACTION_NONE or
            EditorInfo.IME_FLAG_NO_EXTRACT_UI or
            EditorInfo.IME_FLAG_NO_FULLSCREEN or
            EditorInfo.IME_FLAG_NO_ENTER_ACTION
        outAttrs.initialSelStart = SENTINEL.length
        outAttrs.initialSelEnd = SENTINEL.length
        return KeyInputConnection(this)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (handleKey(event)) return true
        return super.onKeyDown(keyCode, event)
    }

    /** Hardware keys and IMEs that send raw key events. */
    fun handleKey(event: KeyEvent): Boolean {
        if (event.action != KeyEvent.ACTION_DOWN) return event.keyCode == KeyEvent.KEYCODE_DEL || event.keyCode == KeyEvent.KEYCODE_ENTER
        when (event.keyCode) {
            KeyEvent.KEYCODE_DEL -> {
                onDelete()
                return true
            }
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> {
                onText("\n")
                return true
            }
            KeyEvent.KEYCODE_BACK -> return false
        }
        val unicode = event.unicodeChar
        if (unicode != 0) {
            onText(String(Character.toChars(unicode)))
            return true
        }
        return false
    }

    private inner class KeyInputConnection(view: View) : BaseInputConnection(view, true) {
        /** Never changes: there's always "text" before the cursor, so IMEs keep sending deletes. */
        private val buffer = SpannableStringBuilder(SENTINEL).also { Selection.setSelection(it, SENTINEL.length) }

        /** Composing text we've already forwarded, so updates can be sent as diffs. */
        private var composing = ""

        override fun getEditable() = buffer

        override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
            applyComposing(text?.toString().orEmpty())
            composing = ""
            return true
        }

        override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean {
            applyComposing(text?.toString().orEmpty())
            return true
        }

        override fun finishComposingText(): Boolean {
            composing = ""
            return true
        }

        override fun setComposingRegion(start: Int, end: Int): Boolean = true

        override fun setSelection(start: Int, end: Int): Boolean = true

        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
            var count = beforeLength
            // Deleting into text we're composing: shrink the composition first.
            if (composing.isNotEmpty()) {
                val fromComposing = minOf(count, composing.length)
                composing = composing.dropLast(fromComposing)
            }
            if (count > 64) count = 64 // ignore IMEs trying to clear the whole "field"
            repeat(count) { onDelete() }
            return true
        }

        override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean =
            deleteSurroundingText(beforeLength, afterLength)

        override fun sendKeyEvent(event: KeyEvent): Boolean {
            handleKey(event)
            return true
        }

        override fun performEditorAction(actionCode: Int): Boolean {
            onText("\n")
            return true
        }

        override fun getCursorCapsMode(reqModes: Int): Int = 0

        /** Sends the difference between what we've forwarded and the IME's new composing text. */
        private fun applyComposing(new: String) {
            val old = composing
            var prefix = 0
            val max = minOf(old.length, new.length)
            while (prefix < max && old[prefix] == new[prefix]) prefix++
            repeat(old.length - prefix) { onDelete() }
            val added = new.substring(prefix)
            if (added.isNotEmpty()) onText(added)
            composing = new
        }
    }

    private companion object {
        const val SENTINEL = "        "
    }
}

// endregion
