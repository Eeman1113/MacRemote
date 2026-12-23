package com.eeman1113.macremote.ui

import android.os.SystemClock
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.rounded.DesktopMac
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.OpenWith
import androidx.compose.material.icons.rounded.PanTool
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.ViewCarousel
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.client.RemoteClient
import com.eeman1113.macremote.protocol.ButtonAction
import com.eeman1113.macremote.protocol.MouseButton
import com.eeman1113.macremote.protocol.ProtocolInfo
import com.eeman1113.macremote.protocol.RemoteCommand
import kotlinx.coroutines.channels.Channel
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.pow

@Composable
fun TrackpadScreen(
    contentPadding: PaddingValues,
    onChooseMac: () -> Unit,
    showsScreen: Boolean = false,
    onShowsScreenChange: (Boolean) -> Unit = {},
) {
    val state = rememberClientState()
    val client = LocalRemoteClient.current
    // The live screen streams only while this tab is visible with the preview on.
    val previewVisible = state.isConnected && showsScreen && state.supportsWindow
    WindowViewerVisibility(client.window, "trackpad", previewVisible)
    if (!state.isConnected) {
        NotConnectedView(onChooseMac = onChooseMac, contentPadding = contentPadding)
        return
    }

    var isDragging by remember { mutableStateOf(false) }
    val tint by animateColorAsState(
        targetValue = if (isDragging) RemoteColors.Indigo.copy(alpha = 0.25f) else Color.Transparent,
        animationSpec = tween(250),
        label = "trackpadTint",
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(contentPadding)
            .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ConnectionPill(Modifier.height(38.dp))
            if (state.supportsWindow) {
                GlassCircleButton(
                    icon = Icons.Rounded.DesktopMac,
                    contentDescription = if (showsScreen) "Hide Mac screen" else "Show Mac screen",
                    size = 38.dp,
                    tint = if (showsScreen) RemoteColors.Indigo.copy(alpha = 0.85f) else Color.Transparent,
                    onClick = { onShowsScreenChange(!showsScreen) },
                )
            }
        }

        AnimatedVisibility(
            visible = previewVisible,
            enter = expandVertically(expandFrom = Alignment.Top) + fadeIn(),
            exit = shrinkVertically(shrinkTowards = Alignment.Top) + fadeOut(),
        ) {
            TrackpadScreenPreview()
        }

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .glass(RoundedCornerShape(36.dp), tint)
                .trackpadGestures(onDragChange = { isDragging = it })
                .semantics { contentDescription = "Trackpad. Move one finger to move the pointer. Tap to click. Two fingers scroll or pinch to zoom. Three fingers swipe for Mission Control and Spaces." },
            contentAlignment = Alignment.Center,
        ) {
            TrackpadHints(isDragging, compact = previewVisible)
        }

        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            ClickButton("Left Click", MouseButton.LEFT, Modifier.weight(1f))
            ClickButton("Right Click", MouseButton.RIGHT, Modifier.weight(1f))
        }

        if (state.hostState?.canPostEvents == false) {
            PermissionHint()
        }
    }
}

@Composable
private fun TrackpadHints(isDragging: Boolean, compact: Boolean = false) {
    val bounce = remember { Animatable(1f) }
    LaunchedEffect(isDragging) {
        bounce.snapTo(0.8f)
        bounce.animateTo(1f, spring(dampingRatio = 0.4f, stiffness = Spring.StiffnessMedium))
    }
    val contentAlpha by animateFloatAsState(if (isDragging) 0.4f else 1f, label = "hintsAlpha")
    val faint = MaterialTheme.colorScheme.onSurfaceVariant

    Column(
        modifier = Modifier.graphicsLayer { alpha = contentAlpha },
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 18.dp),
    ) {
        Icon(
            if (isDragging) Icons.Rounded.PanTool else Icons.Rounded.TouchApp,
            contentDescription = null,
            tint = faint.copy(alpha = 0.45f),
            modifier = Modifier
                .size(if (compact) 24.dp else 44.dp)
                .graphicsLayer {
                    scaleX = bounce.value
                    scaleY = bounce.value
                },
        )
        Column(
            modifier = Modifier.padding(horizontal = if (compact) 12.dp else 20.dp),
            verticalArrangement = Arrangement.spacedBy(if (compact) 4.dp else 10.dp),
        ) {
            Hint(Icons.Rounded.TouchApp, "Tap to click · Two fingers to right-click", compact)
            Hint(Icons.Rounded.OpenWith, "Two fingers to scroll · Pinch to zoom", compact)
            Hint(Icons.Rounded.ViewCarousel, "Three fingers: swipe for Mission Control & Spaces", compact)
            Hint(Icons.Rounded.Search, "Three-finger tap to look up", compact)
            Hint(Icons.Rounded.PanTool, "Touch and hold, then move to drag", compact)
        }
    }
}

@Composable
private fun Hint(icon: ImageVector, text: String, compact: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 10.dp)) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(if (compact) 14.dp else 18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(
            text,
            style = if (compact) MaterialTheme.typography.labelSmall else MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ClickButton(title: String, button: MouseButton, modifier: Modifier = Modifier) {
    val client = LocalRemoteClient.current
    GlassTile(
        onClick = { client.send(RemoteCommand.Button(button, ButtonAction.CLICK)) },
        modifier = modifier.heightIn(min = 56.dp),
        shape = RoundedCornerShape(22.dp),
    ) {
        Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
    }
}

// region Gesture engine

/**
 * Accumulates pointer and scroll deltas between frames, runs scroll momentum, and flushes once
 * per display frame so the Mac gets one smooth update per frame instead of one per touch event.
 * All access happens on the main thread (gesture and frame callbacks share the UI dispatcher).
 */
private class TrackpadEngine(private val client: RemoteClient) {
    var pendingMoveX = 0.0
    var pendingMoveY = 0.0
    var pendingScrollX = 0.0
    var pendingScrollY = 0.0

    /** Momentum scroll velocity, in scroll units per second. */
    var momentumX = 0.0
    var momentumY = 0.0

    /** True while at least one finger is on the surface. */
    var touching = false

    /** Wakes the frame loop; conflated so repeated wakes cost nothing. */
    val wake = Channel<Unit>(Channel.CONFLATED)

    fun requestFrames() {
        wake.trySend(Unit)
    }

    fun stopMomentum() {
        momentumX = 0.0
        momentumY = 0.0
    }

    fun addMove(dx: Double, dy: Double) {
        pendingMoveX += dx
        pendingMoveY += dy
    }

    fun addScroll(dx: Double, dy: Double) {
        pendingScrollX += dx
        pendingScrollY += dy
    }

    /** Advances momentum by [dt] seconds and sends what accumulated. Returns whether more frames are needed. */
    fun tick(dt: Double): Boolean {
        if (momentumX != 0.0 || momentumY != 0.0) {
            pendingScrollX += momentumX * dt
            pendingScrollY += momentumY * dt
            // 0.94 per 60 Hz frame, made frame-rate independent so 90/120 Hz screens feel the same.
            val decay = 0.94.pow(dt * 60.0)
            momentumX *= decay
            momentumY *= decay
            if (hypot(momentumX, momentumY) < 15.0) stopMomentum()
        }
        flush()
        return touching || momentumX != 0.0 || momentumY != 0.0
    }

    fun flush() {
        if (pendingMoveX != 0.0 || pendingMoveY != 0.0) {
            client.send(RemoteCommand.MovePointer(clamp(pendingMoveX), clamp(pendingMoveY)))
            pendingMoveX = 0.0
            pendingMoveY = 0.0
        }
        if (abs(pendingScrollX) >= 0.5 || abs(pendingScrollY) >= 0.5) {
            client.send(RemoteCommand.Scroll(clamp(pendingScrollX), clamp(pendingScrollY)))
            pendingScrollX = 0.0
            pendingScrollY = 0.0
        }
    }

    fun send(command: RemoteCommand) = client.send(command)

    private fun clamp(value: Double): Double =
        value.coerceIn(-ProtocolInfo.MAX_POINTER_DELTA, ProtocolInfo.MAX_POINTER_DELTA)
}

private enum class GestureMode {
    UNDECIDED,
    MOVE,
    /** Two fingers down after the pointer moved: pinch or scroll still undecided, and no tap on lift. */
    TWO_FINGER_PENDING,
    SCROLL,
    PINCH,
    DRAG,
    /** Three or more fingers: system gestures only, until every finger lifts. */
    MULTI,
    DONE,
}

private const val TAP_SLOP_DP = 8f
private const val TWO_FINGER_TAP_SLOP_DP = 16f
private const val LONG_PRESS_MS = 350L
private const val TWO_FINGER_TAP_MAX_MS = 500L
private const val SCROLL_GAIN = 1.6

/**
 * The trackpad gesture engine on any surface. [swipeBetweenPages] overrides the user's setting
 * (Window's compact trackpad turns it off).
 */
@Composable
internal fun Modifier.trackpadGestures(onDragChange: (Boolean) -> Unit, swipeBetweenPages: Boolean? = null): Modifier {
    val client = LocalRemoteClient.current
    val settings = LocalRemoteSettings.current
    val haptics = rememberHaptics()
    val engine = remember(client) { TrackpadEngine(client) }
    val dragCallback = remember { arrayOf(onDragChange) }
    dragCallback[0] = onDragChange

    // Frame loop: runs only while fingers are down or momentum is active.
    LaunchedEffect(engine) {
        while (true) {
            engine.wake.receive()
            var last = 0L
            var keepGoing = true
            while (keepGoing) {
                keepGoing = withFrameNanos { frameTime ->
                    val dt = if (last == 0L) 1.0 / 60.0 else ((frameTime - last) / 1e9).coerceIn(0.0, 0.05)
                    last = frameTime
                    engine.tick(dt)
                }
            }
        }
    }

    return this.pointerInput(engine) {
        awaitEachGesture {
            val first = awaitFirstDown(requireUnconsumed = false)
            first.consume()
            engine.stopMomentum()
            engine.touching = true
            engine.requestFrames()

            val pxPerDp = this.density
            val downTime = first.uptimeMillis
            val speed = settings.pointerSpeed.toDouble()
            val scrollDirection = if (settings.naturalScrolling) 1.0 else -1.0
            val swipeBetweenPages = swipeBetweenPages ?: settings.swipeBetweenPages

            var mode = GestureMode.UNDECIDED
            var maxPointers = 1
            var maxDisplacementDp = 0f // furthest any finger strayed from where it landed
            val downPositions = HashMap<PointerId, Offset>().apply { put(first.id, first.position) }
            var trackedId = first.id
            val moveTracker = VelocityTracker().apply { addPosition(first.uptimeMillis, first.position) }
            val scrollTracker = VelocityTracker()
            var scrollPointerCount = 0
            var lastScrollSample = 0L

            val twoFinger = TwoFingerClassifier()
            var twoFingerIds: Set<PointerId> = emptySet()
            val pinch = PinchZoomAccumulator()
            val scrollSwipe = ScrollSwipeTracker()
            val multi = MultiFingerClassifier()

            fun perform(action: TrackpadAction) {
                engine.flush()
                engine.send(action.command)
            }

            fun zoomSteps(steps: Int) {
                val action = if (steps > 0) TrackpadAction.ZOOM_IN else TrackpadAction.ZOOM_OUT
                repeat(abs(steps)) {
                    haptics.light()
                    perform(action)
                }
            }

            fun releaseDrag() {
                engine.flush()
                dragCallback[0](false)
                engine.send(RemoteCommand.Button(MouseButton.LEFT, ButtonAction.UP))
            }

            fun startDrag() {
                mode = GestureMode.DRAG
                haptics.medium()
                dragCallback[0](true)
                engine.flush()
                engine.send(RemoteCommand.Button(MouseButton.LEFT, ButtonAction.DOWN))
            }

            fun fingersDp(pressed: List<PointerInputChange>): List<Finger> = pressed.map {
                Finger(it.id.value, it.position.x / pxPerDp.toDouble(), it.position.y / pxPerDp.toDouble())
            }

            fun sampleScroll(pressed: List<PointerInputChange>, time: Long) {
                // A finger joining or leaving shifts the centroid; restart so it doesn't read as a fling.
                if (pressed.size != scrollPointerCount) {
                    scrollTracker.resetTracking()
                    scrollPointerCount = pressed.size
                }
                scrollTracker.addPosition(time, centroid(pressed))
                lastScrollSample = time
            }

            fun endScroll(liftTime: Long) {
                // Hand off to a decaying momentum scroll, like a real trackpad.
                if (liftTime - lastScrollSample > 80) return // fingers had stopped before lifting
                val v = scrollTracker.calculateVelocity()
                if (swipeBetweenPages) {
                    val swipe = scrollSwipe.pageSwipe(v.x / pxPerDp.toDouble())
                    if (swipe != null) {
                        engine.stopMomentum()
                        haptics.medium()
                        perform(swipe)
                        return
                    }
                }
                engine.momentumX = v.x / pxPerDp * SCROLL_GAIN * scrollDirection
                engine.momentumY = v.y / pxPerDp * SCROLL_GAIN * scrollDirection
                if (hypot(engine.momentumX, engine.momentumY) < 15.0) engine.stopMomentum()
            }

            /** Two fingers, pinch or scroll not yet decided: classify from the first ~12 dp. */
            fun classifyTwoFingers(pressed: List<PointerInputChange>, time: Long) {
                val c = centroid(pressed) / pxPerDp
                val distance = ((pressed[0].position - pressed[1].position).getDistance() / pxPerDp).toDouble()
                val ids = pressed.mapTo(HashSet()) { it.id }
                if (ids != twoFingerIds) {
                    twoFingerIds = ids
                    twoFinger.reset(distance, c.x.toDouble(), c.y.toDouble())
                }
                sampleScroll(pressed, time)
                when (twoFinger.update(distance, c.x.toDouble(), c.y.toDouble())) {
                    TwoFingerClassifier.Decision.PINCH -> {
                        mode = GestureMode.PINCH
                        pinch.begin(twoFinger.startDistance)
                        val steps = pinch.update(distance)
                        if (steps != 0) zoomSteps(steps)
                    }
                    TwoFingerClassifier.Decision.SCROLL -> {
                        mode = GestureMode.SCROLL
                        scrollSwipe.reset()
                        // The travel spent deciding still scrolls.
                        scrollSwipe.add(twoFinger.travelX, twoFinger.travelY)
                        engine.addScroll(
                            twoFinger.travelX * SCROLL_GAIN * scrollDirection,
                            twoFinger.travelY * SCROLL_GAIN * scrollDirection,
                        )
                    }
                    TwoFingerClassifier.Decision.UNDECIDED -> Unit
                }
            }

            fun enterMulti(pressed: List<PointerInputChange>) {
                if (mode == GestureMode.DRAG) releaseDrag() else engine.flush()
                engine.stopMomentum()
                mode = GestureMode.MULTI
                multi.update(fingersDp(pressed))
            }

            try {
                while (true) {
                    // While a long-press could still begin, wake up at its deadline.
                    val canLongPress = mode == GestureMode.UNDECIDED && maxPointers == 1
                    val event = if (canLongPress) {
                        val remaining = LONG_PRESS_MS - (SystemClock.uptimeMillis() - downTime)
                        if (remaining <= 0) null else withTimeoutOrNull(remaining) { awaitPointerEvent() }
                    } else {
                        awaitPointerEvent()
                    }

                    if (event == null) {
                        // Held still long enough: press the button and drag.
                        startDrag()
                        continue
                    }

                    val changes = event.changes
                    val pressed = changes.filter { it.pressed }
                    val eventTime = changes.maxOfOrNull { it.uptimeMillis } ?: downTime
                    if (pressed.size > maxPointers) maxPointers = pressed.size
                    for (change in pressed) {
                        val origin = downPositions.getOrPut(change.id) { change.position }
                        val displacement = (change.position - origin).getDistance() / pxPerDp
                        if (displacement > maxDisplacementDp) maxDisplacementDp = displacement
                    }

                    if (pressed.isEmpty()) {
                        // All fingers lifted.
                        changes.forEach { it.consume() }
                        when (mode) {
                            GestureMode.UNDECIDED -> {
                                val elapsed = eventTime - downTime
                                val button = if (maxPointers >= 2) MouseButton.RIGHT else MouseButton.LEFT
                                val isTap = maxPointers == 1 ||
                                    (elapsed < TWO_FINGER_TAP_MAX_MS && maxDisplacementDp <= TWO_FINGER_TAP_SLOP_DP)
                                if (isTap) {
                                    haptics.light()
                                    engine.stopMomentum()
                                    engine.flush()
                                    engine.send(RemoteCommand.Button(button, ButtonAction.CLICK))
                                }
                            }
                            GestureMode.SCROLL -> endScroll(eventTime)
                            GestureMode.DRAG -> {
                                releaseDrag()
                                mode = GestureMode.DONE
                            }
                            GestureMode.MULTI -> multi.finish(eventTime - downTime)?.let {
                                haptics.medium()
                                perform(it)
                            }
                            else -> Unit
                        }
                        break
                    }

                    if (pressed.size >= 3 && mode != GestureMode.MULTI) {
                        // Three or more fingers: stop pointer and scroll output, system gestures only.
                        enterMulti(pressed)
                        changes.forEach { it.consume() }
                        continue
                    }

                    when (mode) {
                        GestureMode.UNDECIDED -> {
                            if (pressed.size >= 2) {
                                classifyTwoFingers(pressed, eventTime)
                            } else if (maxPointers == 1) {
                                val change = pressed.first()
                                moveTracker.addPosition(change.uptimeMillis, change.position)
                                if (maxDisplacementDp > TAP_SLOP_DP) {
                                    mode = GestureMode.MOVE
                                    trackedId = change.id
                                }
                            }
                        }

                        GestureMode.MOVE -> {
                            if (pressed.size >= 2) {
                                // A second finger joined: pinch or scroll, decided from what comes next.
                                mode = GestureMode.TWO_FINGER_PENDING
                                engine.flush()
                                classifyTwoFingers(pressed, eventTime)
                            } else {
                                val change = pressed.first()
                                if (change.id != trackedId || !change.previousPressed) {
                                    // A different finger took over; track it fresh.
                                    trackedId = change.id
                                    moveTracker.resetTracking()
                                    moveTracker.addPosition(change.uptimeMillis, change.position)
                                } else {
                                    moveTracker.addPosition(change.uptimeMillis, change.position)
                                    val delta = change.position - change.previousPosition
                                    val v = moveTracker.calculateVelocity()
                                    val speedDp = hypot(v.x.toDouble(), v.y.toDouble()) / pxPerDp
                                    // Pointer acceleration: slow movements stay precise, fast flicks cross the screen.
                                    val gain = speed * (1 + min(speedDp / 900.0, 2.5))
                                    engine.addMove(delta.x / pxPerDp * gain, delta.y / pxPerDp * gain)
                                }
                            }
                        }

                        GestureMode.TWO_FINGER_PENDING -> {
                            if (pressed.size < 2) mode = GestureMode.DONE else classifyTwoFingers(pressed, eventTime)
                        }

                        GestureMode.SCROLL -> {
                            if (pressed.size < 2) {
                                // Down to one finger: the scroll ends, the rest of the touch is ignored.
                                endScroll(eventTime)
                                mode = GestureMode.DONE
                            } else {
                                val delta = averageDelta(pressed)
                                sampleScroll(pressed, eventTime)
                                scrollSwipe.add((delta.x / pxPerDp).toDouble(), (delta.y / pxPerDp).toDouble())
                                engine.addScroll(
                                    delta.x / pxPerDp * SCROLL_GAIN * scrollDirection,
                                    delta.y / pxPerDp * SCROLL_GAIN * scrollDirection,
                                )
                            }
                        }

                        GestureMode.PINCH -> {
                            if (pressed.size < 2) {
                                mode = GestureMode.DONE
                            } else {
                                val distance = (pressed[0].position - pressed[1].position).getDistance() / pxPerDp
                                val steps = pinch.update(distance.toDouble())
                                if (steps != 0) zoomSteps(steps)
                            }
                        }

                        GestureMode.DRAG -> {
                            // Dragging follows one finger at unaccelerated speed, for precision.
                            val change = pressed.firstOrNull { it.id == trackedId } ?: pressed.first()
                            if (change.id == trackedId && change.previousPressed) {
                                val delta = change.position - change.previousPosition
                                engine.addMove(delta.x / pxPerDp * speed, delta.y / pxPerDp * speed)
                            }
                            trackedId = change.id
                        }

                        GestureMode.MULTI -> multi.update(fingersDp(pressed))?.let {
                            haptics.medium()
                            perform(it)
                        }

                        GestureMode.DONE -> Unit
                    }
                    changes.forEach { it.consume() }
                }
            } finally {
                engine.touching = false
                if (mode == GestureMode.DRAG) {
                    // Gesture cancelled mid-drag (e.g. the screen left composition): never leave the button down.
                    releaseDrag()
                }
                engine.requestFrames()
            }
        }
    }
}

/** Mean movement of the pointers that were already down in the previous event. */
private fun averageDelta(pressed: List<PointerInputChange>): Offset {
    var sum = Offset.Zero
    var count = 0
    for (change in pressed) {
        if (!change.previousPressed) continue
        sum += change.position - change.previousPosition
        count++
    }
    return if (count == 0) Offset.Zero else sum / count.toFloat()
}

private fun centroid(pressed: List<PointerInputChange>): Offset {
    var sum = Offset.Zero
    for (change in pressed) sum += change.position
    return sum / pressed.size.toFloat()
}

// endregion
