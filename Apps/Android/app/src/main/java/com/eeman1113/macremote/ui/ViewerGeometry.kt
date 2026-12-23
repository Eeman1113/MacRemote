package com.eeman1113.macremote.ui

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Zoom and pan of the Window viewer: [zoom] (1 = the whole display fits) and the top-left corner of the
 * zoomed content in view pixels.
 */
data class ViewerTransform(val zoom: Float = 1f, val left: Float = 0f, val top: Float = 0f) {
    val isZoomed: Boolean get() = zoom > 1.01f
}

/**
 * Pure math for the Window viewer: aspect-fit layout (no cropping), focal-point zoom, clamped panning,
 * the zoom limit and mapping a touch to a normalised point on the Mac display. All sizes are in pixels.
 */
class ViewerGeometry(
    val viewWidth: Float,
    val viewHeight: Float,
    /** The display's shape (its size in points). */
    aspectWidth: Float,
    aspectHeight: Float,
) {
    private val aspectW = if (aspectWidth > 0f) aspectWidth else 16f
    private val aspectH = if (aspectHeight > 0f) aspectHeight else 10f

    /** The content's size at zoom 1: as large as fits, keeping the display's aspect ratio. */
    val fittedWidth: Float
    val fittedHeight: Float

    init {
        val scale = if (viewWidth > 0f && viewHeight > 0f) min(viewWidth / aspectW, viewHeight / aspectH) else 0f
        fittedWidth = aspectW * scale
        fittedHeight = aspectH * scale
    }

    val isEmpty: Boolean get() = fittedWidth <= 0f || fittedHeight <= 0f

    /** Physical pixels used to show the whole display at zoom 1 (its long edge), for `WindowViewport`. */
    val viewerLongEdgePixels: Int get() = max(fittedWidth, fittedHeight).roundToInt()

    /** Allow zooming until one stream pixel covers about four screen pixels; beyond that there's nothing more to see. */
    fun maxZoom(sourcePixelWidth: Int): Float {
        if (fittedWidth <= 0f) return 3f
        val source = if (sourcePixelWidth > 0) sourcePixelWidth.toFloat() else aspectW * 2f
        return max(3f, min(12f, source / fittedWidth * 4f))
    }

    fun fit(): ViewerTransform = clamp(ViewerTransform(1f, 0f, 0f), 1f)

    /** Keeps the zoom within 1...[maxZoom] and the content on screen (centred along an axis where it's smaller than the view). */
    fun clamp(transform: ViewerTransform, maxZoom: Float): ViewerTransform {
        val zoom = transform.zoom.coerceIn(1f, max(1f, maxZoom))
        val width = fittedWidth * zoom
        val height = fittedHeight * zoom
        val left = if (width <= viewWidth) (viewWidth - width) / 2f else transform.left.coerceIn(viewWidth - width, 0f)
        val top = if (height <= viewHeight) (viewHeight - height) / 2f else transform.top.coerceIn(viewHeight - height, 0f)
        return ViewerTransform(zoom, left, top)
    }

    /** Zooms by [factor] keeping the content point under ([focusX], [focusY]) where it is. */
    fun zoomed(transform: ViewerTransform, factor: Float, focusX: Float, focusY: Float, maxZoom: Float): ViewerTransform {
        val zoom = (transform.zoom * factor).coerceIn(1f, max(1f, maxZoom))
        val applied = zoom / transform.zoom
        val left = focusX - (focusX - transform.left) * applied
        val top = focusY - (focusY - transform.top) * applied
        return clamp(ViewerTransform(zoom, left, top), maxZoom)
    }

    fun panned(transform: ViewerTransform, dx: Float, dy: Float, maxZoom: Float): ViewerTransform =
        clamp(transform.copy(left = transform.left + dx, top = transform.top + dy), maxZoom)

    /** Zooms to [zoom] with the content point ([u], [v]) (0...1 of the display) in the middle of the view. */
    fun centered(u: Float, v: Float, zoom: Float, maxZoom: Float): ViewerTransform {
        val z = zoom.coerceIn(1f, max(1f, maxZoom))
        return clamp(ViewerTransform(z, viewWidth / 2f - u * fittedWidth * z, viewHeight / 2f - v * fittedHeight * z), maxZoom)
    }

    /** The content point (0...1 of the display) at view position ([x], [y]), unclamped. */
    fun contentPoint(transform: ViewerTransform, x: Float, y: Float): Pair<Float, Float> {
        val width = fittedWidth * transform.zoom
        val height = fittedHeight * transform.zoom
        if (width <= 0f || height <= 0f) return 0.5f to 0.5f
        return (x - transform.left) / width to (y - transform.top) / height
    }

    /** A touch as 0...1 of the Mac display (zoom and pan included), or null if it's outside the picture. */
    fun normalized(transform: ViewerTransform, x: Float, y: Float): Pair<Double, Double>? {
        if (isEmpty) return null
        val (u, v) = contentPoint(transform, x, y)
        // Half a view pixel of tolerance absorbs float rounding at the picture's edges.
        val tolU = 0.5f / (fittedWidth * transform.zoom)
        val tolV = 0.5f / (fittedHeight * transform.zoom)
        if (u < -tolU || u > 1f + tolU || v < -tolV || v > 1f + tolV) return null
        return u.coerceIn(0f, 1f).toDouble() to v.coerceIn(0f, 1f).toDouble()
    }

    /** The content point at the middle of the view. */
    fun visibleCenter(transform: ViewerTransform): Pair<Float, Float> = contentPoint(transform, viewWidth / 2f, viewHeight / 2f)

    /**
     * TextureView matrix: the decoded buffer is stretched to the view's bounds by default; this scales it
     * to the zoomed content rectangle and moves it into place. Returns (scaleX, scaleY, translateX, translateY).
     */
    fun textureMatrix(transform: ViewerTransform): FloatArray {
        if (viewWidth <= 0f || viewHeight <= 0f) return floatArrayOf(1f, 1f, 0f, 0f)
        return floatArrayOf(
            fittedWidth * transform.zoom / viewWidth,
            fittedHeight * transform.zoom / viewHeight,
            transform.left,
            transform.top,
        )
    }

    /**
     * The same view after a size change (rotation, full screen) or a new display: re-fit, keeping the zoom
     * and the point being looked at when zoomed in.
     */
    fun refit(previous: ViewerGeometry?, transform: ViewerTransform, sourcePixelWidth: Int): ViewerTransform {
        if (previous == null || previous.isEmpty || !transform.isZoomed) return fit()
        val (u, v) = previous.visibleCenter(transform)
        val maxZoom = maxZoom(sourcePixelWidth)
        return centered(u, v, min(transform.zoom, maxZoom), maxZoom)
    }
}
