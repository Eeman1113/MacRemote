package com.eeman1113.macremote.ui

import com.eeman1113.macremote.protocol.KeyModifier
import com.eeman1113.macremote.protocol.MacKeyCode
import com.eeman1113.macremote.protocol.RemoteCommand
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max

/*
 * Pure gesture classification for the trackpad (no Android or Compose types, so it runs in JVM
 * unit tests). Every distance is in dp, every velocity in dp/s, every time in milliseconds, and
 * screen coordinates grow rightwards and downwards.
 */

/** macOS virtual key code for F11 (kVK_F11), which Show Desktop is bound to by default. */
const val MAC_KEY_F11 = 0x67

private val COMMAND = setOf(KeyModifier.COMMAND)
private val CONTROL_FN = setOf(KeyModifier.CONTROL, KeyModifier.FUNCTION)

/**
 * What a multi-finger gesture does on the Mac, as the keyboard shortcut macOS binds it to, so it
 * works with every host version. Arrow and F-keys carry Fn because real Mac keyboards set it on them.
 */
enum class TrackpadAction(val command: RemoteCommand) {
    ZOOM_IN(RemoteCommand.Key(MacKeyCode.code('=')!!, COMMAND)),
    ZOOM_OUT(RemoteCommand.Key(MacKeyCode.code('-')!!, COMMAND)),
    PAGE_BACK(RemoteCommand.Key(MacKeyCode.code('[')!!, COMMAND)),
    PAGE_FORWARD(RemoteCommand.Key(MacKeyCode.code(']')!!, COMMAND)),
    LOOK_UP(RemoteCommand.Key(MacKeyCode.code('d')!!, setOf(KeyModifier.CONTROL, KeyModifier.COMMAND))),
    MISSION_CONTROL(RemoteCommand.Key(MacKeyCode.UP, CONTROL_FN)),
    APP_EXPOSE(RemoteCommand.Key(MacKeyCode.DOWN, CONTROL_FN)),
    /** The Space to the right (fingers swipe left). */
    NEXT_SPACE(RemoteCommand.Key(MacKeyCode.RIGHT, CONTROL_FN)),
    /** The Space to the left (fingers swipe right). */
    PREVIOUS_SPACE(RemoteCommand.Key(MacKeyCode.LEFT, CONTROL_FN)),
    SHOW_DESKTOP(RemoteCommand.Key(MAC_KEY_F11, setOf(KeyModifier.FUNCTION))),
}

object GestureThresholds {
    /** Combined change that decides pinch versus scroll for two fingers. */
    const val PINCH_DECISION_DP = 12.0
    /** Finger-distance ratio per zoom step. */
    const val ZOOM_STEP_RATIO = 1.25

    const val PAGE_SWIPE_MIN_VELOCITY_DP_S = 900.0
    const val PAGE_SWIPE_MIN_TRAVEL_DP = 60.0
    /** At lift, horizontal travel must be at least this many times the vertical travel. */
    const val PAGE_SWIPE_AXIS_RATIO = 3.0
    /** While scrolling, past [PINCH_DECISION_DP] of travel, horizontal must stay at least this many times vertical. */
    const val PAGE_SWIPE_RUNNING_AXIS_RATIO = 2.0

    const val MULTI_SWIPE_DP = 50.0
    const val MULTI_SWIPE_AXIS_RATIO = 1.5
    const val MULTI_TAP_MAX_TRAVEL_DP = 12.0
    const val MULTI_TAP_MAX_MS = 450L
    /** Mean finger distance from the centroid must grow by this factor for Show Desktop. */
    const val SPREAD_RATIO = 1.4
}

/** Decides from the first few dp whether two fingers are pinching or scrolling. */
class TwoFingerClassifier {
    enum class Decision { UNDECIDED, PINCH, SCROLL }

    var decision = Decision.UNDECIDED
        private set
    var startDistance = 0.0
        private set
    private var startX = 0.0
    private var startY = 0.0

    /** Centroid travel since [reset], to hand to the scroll once it is decided. */
    var travelX = 0.0
        private set
    var travelY = 0.0
        private set

    /** Starts over from the given finger distance and centroid (also when the pair of fingers changes). */
    fun reset(distance: Double, centroidX: Double, centroidY: Double) {
        decision = Decision.UNDECIDED
        startDistance = distance
        startX = centroidX
        startY = centroidY
        travelX = 0.0
        travelY = 0.0
    }

    fun update(distance: Double, centroidX: Double, centroidY: Double): Decision {
        if (decision != Decision.UNDECIDED) return decision
        travelX = centroidX - startX
        travelY = centroidY - startY
        val distanceChange = abs(distance - startDistance)
        val centroidChange = hypot(travelX, travelY)
        val limit = GestureThresholds.PINCH_DECISION_DP
        if (distanceChange > limit || centroidChange > limit) {
            decision = if (distanceChange > centroidChange) Decision.PINCH else Decision.SCROLL
        }
        return decision
    }
}

/** Turns finger distance into zoom steps, one per [GestureThresholds.ZOOM_STEP_RATIO] of scale. */
class PinchZoomAccumulator {
    private var base = 0.0

    fun begin(distance: Double) {
        base = distance
    }

    /** Positive: that many zoom-in steps; negative: zoom-out steps; 0: none yet. */
    fun update(distance: Double): Int {
        if (base <= 0.0) {
            base = distance
            return 0
        }
        val ratio = GestureThresholds.ZOOM_STEP_RATIO
        var steps = 0
        while (distance / base >= ratio) {
            base *= ratio
            steps++
        }
        while (distance / base <= 1.0 / ratio) {
            base /= ratio
            steps--
        }
        return steps
    }
}

/** Follows a two-finger scroll to decide, at lift, whether it was a swipe between pages. */
class ScrollSwipeTracker {
    var totalX = 0.0
        private set
    var totalY = 0.0
        private set
    var horizontalThroughout = true
        private set

    fun reset() {
        totalX = 0.0
        totalY = 0.0
        horizontalThroughout = true
    }

    fun add(dx: Double, dy: Double) {
        totalX += dx
        totalY += dy
        if (hypot(totalX, totalY) > GestureThresholds.PINCH_DECISION_DP &&
            abs(totalX) < GestureThresholds.PAGE_SWIPE_RUNNING_AXIS_RATIO * abs(totalY)
        ) {
            horizontalThroughout = false
        }
    }

    /** The page swipe this scroll makes when the fingers lift with [velocityX] (dp/s), if any. */
    fun pageSwipe(velocityX: Double): TrackpadAction? =
        classifyPageSwipe(velocityX, totalX, totalY, horizontalThroughout)

    companion object {
        fun classifyPageSwipe(velocityX: Double, dx: Double, dy: Double, horizontalThroughout: Boolean): TrackpadAction? {
            if (!horizontalThroughout) return null
            if (abs(velocityX) < GestureThresholds.PAGE_SWIPE_MIN_VELOCITY_DP_S) return null
            if (abs(dx) < GestureThresholds.PAGE_SWIPE_MIN_TRAVEL_DP) return null
            if (abs(dx) < GestureThresholds.PAGE_SWIPE_AXIS_RATIO * abs(dy)) return null
            if (velocityX * dx <= 0) return null // flicked back against the travel
            // Fingers moving right drag the previous page in, like Safari on a Mac.
            return if (dx > 0) TrackpadAction.PAGE_BACK else TrackpadAction.PAGE_FORWARD
        }
    }
}

/** One finger, in dp. [id] must stay the same while the finger is down. */
data class Finger(val id: Long, val x: Double, val y: Double)

/**
 * Three- and four-finger gestures: swipes (Mission Control, App Exposé, Spaces), four-finger
 * spread (Show Desktop) and three-finger tap (Look Up). Fires at most one action per gesture.
 */
class MultiFingerClassifier {
    var maxFingers = 0
        private set
    var fired: TrackpadAction? = null
        private set

    /** Centroid translation, summed from the fingers present in consecutive updates. */
    var translationX = 0.0
        private set
    var translationY = 0.0
        private set
    private var maxTravel = 0.0

    private var previous: Map<Long, Finger> = emptyMap()
    private var baseSpread = 0.0

    /** Feeds the fingers currently down; returns the action to perform now, if one fires. */
    fun update(fingers: List<Finger>): TrackpadAction? {
        if (fingers.isEmpty()) return null
        if (fingers.size > maxFingers) maxFingers = fingers.size

        var sumX = 0.0
        var sumY = 0.0
        var shared = 0
        for (finger in fingers) {
            val before = previous[finger.id] ?: continue
            sumX += finger.x - before.x
            sumY += finger.y - before.y
            shared++
        }
        if (shared > 0) {
            translationX += sumX / shared
            translationY += sumY / shared
        }
        val travel = hypot(translationX, translationY)
        maxTravel = max(maxTravel, travel)

        // Fingers landing or lifting change the spread on their own: measure from the new set.
        val sameFingers = fingers.size == previous.size && fingers.all { it.id in previous }
        if (!sameFingers) baseSpread = if (fingers.size >= 4) spread(fingers) else 0.0
        previous = fingers.associateBy { it.id }

        if (fired != null) return null
        val action = when {
            fingers.size >= 4 && baseSpread > 0.0 && travel < GestureThresholds.MULTI_SWIPE_DP &&
                spread(fingers) >= baseSpread * GestureThresholds.SPREAD_RATIO -> TrackpadAction.SHOW_DESKTOP
            else -> swipeDirection(translationX, translationY)
        }
        fired = action
        return action
    }

    /** Call when every finger has lifted, [durationMs] after the first one landed. */
    fun finish(durationMs: Long): TrackpadAction? {
        if (fired != null || maxFingers != 3) return null
        if (maxTravel >= GestureThresholds.MULTI_TAP_MAX_TRAVEL_DP || durationMs >= GestureThresholds.MULTI_TAP_MAX_MS) return null
        fired = TrackpadAction.LOOK_UP
        return TrackpadAction.LOOK_UP
    }

    companion object {
        /** The system action for a multi-finger translation, once it is far enough along one axis. */
        fun swipeDirection(dx: Double, dy: Double): TrackpadAction? {
            val horizontal = abs(dx) >= abs(dy)
            val major = if (horizontal) abs(dx) else abs(dy)
            val minor = if (horizontal) abs(dy) else abs(dx)
            if (major <= GestureThresholds.MULTI_SWIPE_DP || major < GestureThresholds.MULTI_SWIPE_AXIS_RATIO * minor) return null
            return if (horizontal) {
                if (dx < 0) TrackpadAction.NEXT_SPACE else TrackpadAction.PREVIOUS_SPACE
            } else {
                if (dy < 0) TrackpadAction.MISSION_CONTROL else TrackpadAction.APP_EXPOSE
            }
        }

        /** Mean distance of the fingers from their centroid. */
        fun spread(fingers: List<Finger>): Double {
            val cx = fingers.sumOf { it.x } / fingers.size
            val cy = fingers.sumOf { it.y } / fingers.size
            return fingers.sumOf { hypot(it.x - cx, it.y - cy) } / fingers.size
        }
    }
}
