package com.eeman1113.macremote.ui

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import com.eeman1113.macremote.protocol.KeyModifier
import com.eeman1113.macremote.protocol.MacKeyCode
import com.eeman1113.macremote.protocol.RemoteCommand
import kotlinx.coroutines.delay

/** Shared typing behaviour for the Keyboard tab and Window's keyboard. Mirror of the iOS `RemoteTyping`. */
object RemoteTyping {
    /** The preview clears itself once it gets long, at a word boundary, so it never turns into a wall of text. */
    const val AUTO_CLEAR_LENGTH = 160

    /** How a newline shows in the preview. */
    const val RETURN_GLYPH = "⏎ "

    /**
     * The preview after typing [text]: newlines show as a return glyph, and a long preview starts over at
     * the next space or newline (or outright, keeping the tail, if a paste makes it very long).
     * Only the on-phone preview changes; nothing is ever deleted on the Mac.
     */
    fun appending(text: String, preview: String): String {
        val shown = if (text == "\n") RETURN_GLYPH else text
        val isBoundary = text == " " || text == "\n"
        if ((preview.length >= AUTO_CLEAR_LENGTH && isBoundary) || preview.length + shown.length > AUTO_CLEAR_LENGTH * 2) {
            return if (isBoundary) "" else shown.takeLast(AUTO_CLEAR_LENGTH)
        }
        return preview + shown
    }

    /**
     * Sends [text] to the Mac. With a modifier latched, a single character becomes a shortcut (Cmd+C...);
     * newlines become Return key presses. [echo] receives each piece for the preview. Returns the modifiers
     * still latched afterwards.
     */
    fun send(
        text: String,
        modifiers: Set<KeyModifier>,
        send: (RemoteCommand) -> Unit,
        echo: (String) -> Unit,
    ): Set<KeyModifier> {
        if (text.isEmpty()) return modifiers
        if (modifiers.isNotEmpty() && text.length == 1) {
            val code = MacKeyCode.code(text[0])
            if (code != null) {
                echo(text)
                send(RemoteCommand.Key(code, modifiers))
                return emptySet()
            }
        }
        val parts = text.split('\n')
        parts.forEachIndexed { index, part ->
            if (part.isNotEmpty()) {
                echo(part)
                send(RemoteCommand.TypeText(part))
            }
            if (index < parts.lastIndex) {
                echo("\n")
                send(RemoteCommand.Key(MacKeyCode.RETURN, modifiers))
            }
        }
        return modifiers
    }
}

/**
 * The typed-text preview with a blinking cursor at the end while typing. When the text doesn't fit in
 * [maxLines], the start is dropped so the newest characters and the cursor stay visible.
 */
@Composable
fun TypingPreview(
    text: String,
    isTyping: Boolean,
    placeholder: String,
    modifier: Modifier = Modifier,
    maxLines: Int = 3,
    style: TextStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace),
) {
    var cursorOn by remember { mutableStateOf(true) }
    LaunchedEffect(isTyping) {
        cursorOn = true
        while (isTyping) {
            delay(550)
            cursorOn = !cursorOn
        }
    }
    val colors = MaterialTheme.colorScheme
    BoxWithConstraints(modifier.semantics { contentDescription = if (text.isEmpty()) placeholder else "Typed: $text" }) {
        if (text.isEmpty() && !isTyping) {
            Text(placeholder, style = style, color = colors.onSurfaceVariant, maxLines = maxLines, modifier = Modifier.fillMaxWidth())
            return@BoxWithConstraints
        }
        val measurer = rememberTextMeasurer()
        val width = constraints.maxWidth
        val visible = remember(text, width, style, maxLines) {
            if (width == Constraints.Infinity || width <= 0) text else {
                fun fits(candidate: String) =
                    measurer.measure(candidate + CURSOR, style, constraints = Constraints(maxWidth = width)).lineCount <= maxLines
                if (fits(text)) text else {
                    // Smallest number of leading characters to drop so the tail fits.
                    var lo = 1
                    var hi = text.length
                    while (lo < hi) {
                        val mid = (lo + hi) / 2
                        if (fits(ELLIPSIS + text.drop(mid))) hi = mid else lo = mid + 1
                    }
                    ELLIPSIS + text.drop(lo)
                }
            }
        }
        Text(
            buildAnnotatedString {
                append(visible)
                withStyle(SpanStyle(color = if (isTyping && cursorOn) colors.primary else Color.Transparent)) { append(CURSOR) }
            },
            style = style,
            color = colors.onSurface,
            maxLines = maxLines,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

private const val CURSOR = "▏"
private const val ELLIPSIS = "…"
