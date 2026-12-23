package com.eeman1113.macremote.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.os.SystemClock
import android.view.Surface
import android.view.TextureView
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.viewinterop.AndroidView
import com.eeman1113.macremote.protocol.ButtonAction
import com.eeman1113.macremote.protocol.MouseButton
import com.eeman1113.macremote.protocol.RemoteCommand
import com.eeman1113.macremote.protocol.WindowDisplay
import com.eeman1113.macremote.window.WindowStream
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.min

/** How touches on the viewer behave. */
enum class WindowInteractionMode {
    /** Pinch, pan and double-tap to zoom: a telescope. */
    VIEW,
    /** Tap clicks where you tap, touch and hold right-clicks, drag moves the pointer; two fingers pan and zoom the view. */
    CONTROL,
}

/**
 * Zoom and pan state of one viewer, also driven by buttons (fit, zoom in, zoom out).
 * Main thread only.
 */
@Stable
class WindowViewerState internal constructor(private val scope: CoroutineScope) {
    var transform by mutableStateOf(ViewerTransform())
        private set
    var geometry by mutableStateOf<ViewerGeometry?>(null)
        private set
    var sourcePixelWidth = 0
        private set
    private var animation: Job? = null

    val isZoomed: Boolean get() = transform.isZoomed
    val maxZoom: Float get() = geometry?.maxZoom(sourcePixelWidth) ?: 3f

    internal fun layout(width: Int, height: Int, display: WindowDisplay?) {
        val aspectW = display?.pointWidth?.toFloat() ?: 16f
        val aspectH = display?.pointHeight?.toFloat() ?: 10f
        sourcePixelWidth = display?.pixelWidth ?: 0
        val old = geometry
        val sameShape = old != null && old.viewWidth == width.toFloat() && old.viewHeight == height.toFloat() &&
            abs(old.fittedWidth / old.fittedHeight.coerceAtLeast(1f) - aspectW / aspectH) < 0.0005f
        if (sameShape) {
            transform = old!!.clamp(transform, maxZoom)
            return
        }
        val next = ViewerGeometry(width.toFloat(), height.toFloat(), aspectW, aspectH)
        animation?.cancel()
        transform = next.refit(old, transform, sourcePixelWidth)
        geometry = next
    }

    internal fun stopAnimation() {
        animation?.cancel()
        animation = null
    }

    internal fun set(value: ViewerTransform) {
        val g = geometry ?: return
        transform = g.clamp(value, maxZoom)
    }

    internal fun pinch(factor: Float, focus: Offset, pan: Offset) {
        val g = geometry ?: return
        val zoomed = g.zoomed(transform, factor, focus.x, focus.y, maxZoom)
        transform = g.panned(zoomed, pan.x, pan.y, maxZoom)
    }

    internal fun pan(dx: Float, dy: Float) {
        val g = geometry ?: return
        transform = g.panned(transform, dx, dy, maxZoom)
    }

    fun fit() {
        val g = geometry ?: return
        animateTo(g.fit())
    }

    fun zoomIn() = zoomBy(1.6f)

    fun zoomOut() = zoomBy(1f / 1.6f)

    private fun zoomBy(factor: Float) {
        val g = geometry ?: return
        val (u, v) = g.visibleCenter(transform)
        animateTo(g.centered(u, v, transform.zoom * factor, maxZoom))
    }

    /** Double tap: back to fit when zoomed; otherwise zoom to about 3x at the tapped point. */
    internal fun toggleZoom(at: Offset) {
        val g = geometry ?: return
        if (transform.isZoomed) {
            animateTo(g.fit())
        } else {
            val (u, v) = g.contentPoint(transform, at.x, at.y)
            animateTo(g.centered(u.coerceIn(0f, 1f), v.coerceIn(0f, 1f), min(maxZoom, 3f), maxZoom))
        }
    }

    internal fun fling(velocity: Offset) {
        if (!transform.isZoomed || hypot(velocity.x, velocity.y) < 150f) return
        stopAnimation()
        animation = scope.launch {
            var vx = velocity.x
            var vy = velocity.y
            var last = SystemClock.uptimeMillis()
            while (isActive && hypot(vx, vy) > 20f) {
                delay(8)
                val now = SystemClock.uptimeMillis()
                val dt = ((now - last) / 1000f).coerceIn(0f, 0.05f)
                last = now
                val before = transform
                pan(vx * dt, vy * dt)
                // Stop along an axis that hit the edge.
                if (transform.left == before.left) vx = 0f
                if (transform.top == before.top) vy = 0f
                val decay = exp(-4.5f * dt)
                vx *= decay
                vy *= decay
            }
        }
    }

    private fun animateTo(target: ViewerTransform) {
        stopAnimation()
        val start = transform
        animation = scope.launch {
            animate(0f, 1f, animationSpec = tween(260, easing = FastOutSlowInEasing)) { t, _ ->
                set(ViewerTransform(
                    zoom = start.zoom + (target.zoom - start.zoom) * t,
                    left = start.left + (target.left - start.left) * t,
                    top = start.top + (target.top - start.top) * t,
                ))
            }
            set(target)
        }
    }
}

@Composable
fun rememberWindowViewerState(): WindowViewerState {
    val scope = rememberCoroutineScope()
    return remember(scope) { WindowViewerState(scope) }
}

/**
 * The Mac's live screen: a TextureView the hardware decoder renders into, transformed with a Matrix for
 * zoom and pan (sampling the real stream pixels, not an upscaled copy), with touch handling on top.
 *
 * [viewerId] identifies the viewer to the stream; the newest attached viewer receives frames. Only an
 * [isActive] viewer reports its zoom to the Mac.
 */
@Composable
fun WindowViewer(
    stream: WindowStream,
    viewerId: String,
    state: WindowViewerState,
    mode: WindowInteractionMode,
    display: WindowDisplay?,
    snapshot: Bitmap?,
    isActive: Boolean,
    modifier: Modifier = Modifier,
    onSingleTap: () -> Unit = {},
    sendCommand: (RemoteCommand) -> Unit,
) {
    val haptics = rememberHaptics()
    val scope = rememberCoroutineScope()
    var viewHasFrame by remember { mutableStateOf(false) }
    val currentMode by rememberUpdatedState(mode)
    val currentDisplay by rememberUpdatedState(display)
    val currentOnSingleTap by rememberUpdatedState(onSingleTap)
    val currentSend by rememberUpdatedState(sendCommand)

    // Only the visible viewer drives stream quality; a hidden one zoomed in mustn't keep detail mode on.
    LaunchedEffect(isActive, state) {
        if (!isActive) return@LaunchedEffect
        snapshotFlow { state.transform.zoom to (state.geometry?.viewerLongEdgePixels ?: 0) }
            .collect { (zoom, longEdge) -> if (longEdge > 0) stream.updateViewport(zoom.toDouble(), longEdge) }
    }

    Box(
        modifier
            .onSizeChanged { size -> state.layout(size.width, size.height, currentDisplay) }
            .semantics {
                contentDescription = "Mac screen"
                role = Role.Image
            },
    ) {
        // Re-layout when the display (its shape or native size) changes without a size change.
        LaunchedEffect(display?.id, display?.pointWidth, display?.pointHeight, display?.pixelWidth) {
            val g = state.geometry ?: return@LaunchedEffect
            state.layout(g.viewWidth.toInt(), g.viewHeight.toInt(), display)
        }

        val transform = state.transform
        val geometry = state.geometry

        // The last frame, until this viewer's own first frame arrives.
        if (snapshot != null && !viewHasFrame && geometry != null) {
            val image = remember(snapshot) { snapshot.asImageBitmap() }
            Canvas(Modifier.fillMaxSize()) {
                drawImage(
                    image,
                    dstOffset = IntOffset(transform.left.toInt(), transform.top.toInt()),
                    dstSize = IntSize((geometry.fittedWidth * transform.zoom).toInt(), (geometry.fittedHeight * transform.zoom).toInt()),
                    filterQuality = FilterQuality.Low,
                )
            }
        }

        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { context ->
                WindowTextureView(context).apply {
                    onFirstFrame = { viewHasFrame = true }
                    onSurfaceReady = { surface ->
                        viewHasFrame = false
                        stream.attachSurface(viewerId, surface) { snapshotBitmap() }
                    }
                    onSurfaceGone = { stream.detachSurface(viewerId) }
                }
            },
            update = { view ->
                val g = state.geometry
                if (g != null) {
                    val m = g.textureMatrix(state.transform)
                    view.applyTransform(m[0], m[1], m[2], m[3])
                    view.snapshotAspect = g.fittedWidth / g.fittedHeight.coerceAtLeast(1f)
                }
            },
        )

        // Touch layer above the TextureView.
        Box(
            Modifier
                .fillMaxSize()
                .pointerInput(state) {
                    var lastTapTime = 0L
                    var lastTapPosition = Offset.Zero
                    var pendingSingleTap: Job? = null
                    val slop = 8f * density
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        down.consume()
                        state.stopAnimation()
                        val mode0 = currentMode
                        val downTime = down.uptimeMillis
                        var moved = false
                        var multi = false
                        var longPressed = false
                        var lastPointerSend = 0L
                        val velocity = VelocityTracker().apply { addPosition(down.uptimeMillis, down.position) }
                        var pinchIds: Set<PointerId> = emptySet()
                        var lastCentroid = Offset.Zero
                        var lastDistance = 0f

                        fun movePointer(position: Offset): Boolean {
                            val id = currentDisplay?.id ?: return false
                            val g = state.geometry ?: return false
                            val (x, y) = g.normalized(state.transform, position.x, position.y) ?: return false
                            currentSend(RemoteCommand.MovePointerTo(id, x, y))
                            return true
                        }

                        while (true) {
                            val canLongPress = mode0 == WindowInteractionMode.CONTROL && !moved && !multi && !longPressed
                            val event = if (canLongPress) {
                                val remaining = LONG_PRESS_MS - (SystemClock.uptimeMillis() - downTime)
                                if (remaining <= 0) null else withTimeoutOrNull(remaining) { awaitPointerEvent() }
                            } else {
                                awaitPointerEvent()
                            }
                            if (event == null) {
                                // Touch and hold in Control mode: right-click where the finger is.
                                longPressed = true
                                if (movePointer(down.position)) {
                                    haptics.heavy()
                                    currentSend(RemoteCommand.Button(MouseButton.RIGHT, ButtonAction.CLICK))
                                }
                                continue
                            }
                            val changes = event.changes
                            val pressed = changes.filter { it.pressed }
                            if (pressed.isEmpty()) {
                                changes.forEach { it.consume() }
                                val up = changes.firstOrNull()
                                if (!moved && !multi && !longPressed) {
                                    val position = down.position
                                    if (mode0 == WindowInteractionMode.CONTROL) {
                                        if (movePointer(position)) {
                                            haptics.light()
                                            currentSend(RemoteCommand.Button(MouseButton.LEFT, ButtonAction.CLICK))
                                        } else {
                                            currentOnSingleTap()
                                        }
                                    } else {
                                        val now = up?.uptimeMillis ?: SystemClock.uptimeMillis()
                                        val isDouble = now - lastTapTime < DOUBLE_TAP_MS &&
                                            (position - lastTapPosition).getDistance() < DOUBLE_TAP_SLOP_DP * density
                                        if (isDouble) {
                                            pendingSingleTap?.cancel()
                                            lastTapTime = 0L
                                            state.toggleZoom(position)
                                        } else {
                                            lastTapTime = now
                                            lastTapPosition = position
                                            pendingSingleTap?.cancel()
                                            pendingSingleTap = scope.launch {
                                                delay(DOUBLE_TAP_MS)
                                                currentOnSingleTap()
                                            }
                                        }
                                    }
                                } else if (mode0 == WindowInteractionMode.VIEW && moved && !multi) {
                                    val v = velocity.calculateVelocity()
                                    state.fling(Offset(v.x, v.y))
                                }
                                break
                            }

                            if (pressed.size >= 2) {
                                val a = pressed[0]
                                val b = pressed[1]
                                val ids = setOf(a.id, b.id)
                                val centroid = (a.position + b.position) / 2f
                                val distance = (a.position - b.position).getDistance()
                                if (!multi || ids != pinchIds) {
                                    multi = true
                                    pinchIds = ids
                                } else if (lastDistance > 0f) {
                                    state.pinch(distance / lastDistance, centroid, centroid - lastCentroid)
                                }
                                lastCentroid = centroid
                                lastDistance = distance
                            } else {
                                val change = pressed.first()
                                if (multi) {
                                    // Back to one finger after a pinch: View mode keeps panning with it.
                                    if (mode0 == WindowInteractionMode.VIEW && change.previousPressed) {
                                        val delta = change.position - change.previousPosition
                                        state.pan(delta.x, delta.y)
                                    }
                                    // A finger landing again starts a fresh pinch.
                                    pinchIds = emptySet()
                                } else {
                                    if (!moved && (change.position - down.position).getDistance() > slop) moved = true
                                    velocity.addPosition(change.uptimeMillis, change.position)
                                    if (moved && !longPressed) {
                                        if (mode0 == WindowInteractionMode.VIEW) {
                                            if (change.previousPressed) {
                                                val delta = change.position - change.previousPosition
                                                state.pan(delta.x, delta.y)
                                            }
                                        } else {
                                            // About 60 updates a second is plenty for absolute positioning.
                                            val now = change.uptimeMillis
                                            if (lastPointerSend == 0L || now - lastPointerSend >= POINTER_INTERVAL_MS) {
                                                if (movePointer(change.position)) lastPointerSend = now
                                            }
                                        }
                                    }
                                }
                            }
                            changes.forEach { it.consume() }
                        }
                    }
                },
        )
    }
}

private const val LONG_PRESS_MS = 450L
private const val DOUBLE_TAP_MS = 280L
private const val DOUBLE_TAP_SLOP_DP = 40f
private const val POINTER_INTERVAL_MS = 16L

/** The decoder's render target. Reports its surface and keeps a snapshot of its last frame when it goes away. */
@SuppressLint("ViewConstructor")
private class WindowTextureView(context: Context) : TextureView(context), TextureView.SurfaceTextureListener {
    var onSurfaceReady: ((Surface) -> Unit)? = null
    var onSurfaceGone: (() -> Unit)? = null
    var onFirstFrame: (() -> Unit)? = null
    /** Width / height of the stream, so snapshots keep its shape. */
    var snapshotAspect = 16f / 10f

    private var surface: Surface? = null
    private var hasFrame = false
    private var detachSnapshot: Bitmap? = null
    private val matrixValues = FloatArray(4)
    private val transformMatrix = Matrix()

    init {
        isOpaque = false
        surfaceTextureListener = this
    }

    fun applyTransform(scaleX: Float, scaleY: Float, translateX: Float, translateY: Float) {
        if (matrixValues[0] == scaleX && matrixValues[1] == scaleY && matrixValues[2] == translateX && matrixValues[3] == translateY) return
        matrixValues[0] = scaleX
        matrixValues[1] = scaleY
        matrixValues[2] = translateX
        matrixValues[3] = translateY
        transformMatrix.setScale(scaleX, scaleY)
        transformMatrix.postTranslate(translateX, translateY)
        setTransform(transformMatrix)
    }

    /** The last frame at up to 1280 px wide, or null before the first frame. */
    fun snapshotBitmap(): Bitmap? {
        detachSnapshot?.let { return it }
        if (!hasFrame || !isAvailable) return null
        val width = 1280
        val height = (width / snapshotAspect.coerceAtLeast(0.1f)).toInt().coerceIn(1, 4096)
        return runCatching { getBitmap(width, height) }.getOrNull()
    }

    override fun onDetachedFromWindow() {
        // The hardware layer is torn down right after this; read the last frame while it still exists.
        detachSnapshot = snapshotBitmap()
        super.onDetachedFromWindow()
    }

    override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
        detachSnapshot = null
        hasFrame = false
        val created = Surface(texture)
        surface = created
        onSurfaceReady?.invoke(created)
    }

    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit

    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
        onSurfaceGone?.invoke()
        surface?.release()
        surface = null
        detachSnapshot = null
        return true
    }

    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) {
        if (!hasFrame) {
            hasFrame = true
            onFirstFrame?.invoke()
        }
    }
}
