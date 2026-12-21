package com.eeman1113.macremote

import com.eeman1113.macremote.protocol.KeyModifier
import com.eeman1113.macremote.protocol.MacKeyCode
import com.eeman1113.macremote.protocol.RemoteCommand
import com.eeman1113.macremote.ui.Finger
import com.eeman1113.macremote.ui.MAC_KEY_F11
import com.eeman1113.macremote.ui.MultiFingerClassifier
import com.eeman1113.macremote.ui.PinchZoomAccumulator
import com.eeman1113.macremote.ui.ScrollSwipeTracker
import com.eeman1113.macremote.ui.TrackpadAction
import com.eeman1113.macremote.ui.TwoFingerClassifier
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GestureClassifierTest {

    // region Commands

    @Test
    fun actionsMapToMacShortcuts() {
        val cmd = setOf(KeyModifier.COMMAND)
        val ctrlFn = setOf(KeyModifier.CONTROL, KeyModifier.FUNCTION)
        assertEquals(RemoteCommand.Key(MacKeyCode.code('=')!!, cmd), TrackpadAction.ZOOM_IN.command)
        assertEquals(RemoteCommand.Key(MacKeyCode.code('-')!!, cmd), TrackpadAction.ZOOM_OUT.command)
        assertEquals(RemoteCommand.Key(MacKeyCode.code('[')!!, cmd), TrackpadAction.PAGE_BACK.command)
        assertEquals(RemoteCommand.Key(MacKeyCode.code(']')!!, cmd), TrackpadAction.PAGE_FORWARD.command)
        assertEquals(RemoteCommand.Key(MacKeyCode.code('d')!!, setOf(KeyModifier.CONTROL, KeyModifier.COMMAND)), TrackpadAction.LOOK_UP.command)
        assertEquals(RemoteCommand.Key(MacKeyCode.UP, ctrlFn), TrackpadAction.MISSION_CONTROL.command)
        assertEquals(RemoteCommand.Key(MacKeyCode.DOWN, ctrlFn), TrackpadAction.APP_EXPOSE.command)
        assertEquals(RemoteCommand.Key(MacKeyCode.RIGHT, ctrlFn), TrackpadAction.NEXT_SPACE.command)
        assertEquals(RemoteCommand.Key(MacKeyCode.LEFT, ctrlFn), TrackpadAction.PREVIOUS_SPACE.command)
        assertEquals(RemoteCommand.Key(0x67, setOf(KeyModifier.FUNCTION)), TrackpadAction.SHOW_DESKTOP.command)
        assertEquals(0x67, MAC_KEY_F11)
    }

    // endregion

    // region Pinch vs scroll

    @Test
    fun fingersSpreadingIsPinch() {
        val c = TwoFingerClassifier()
        c.reset(distance = 100.0, centroidX = 200.0, centroidY = 300.0)
        assertEquals(TwoFingerClassifier.Decision.UNDECIDED, c.update(108.0, 201.0, 300.0))
        assertEquals(TwoFingerClassifier.Decision.PINCH, c.update(113.0, 202.0, 300.0))
        // Stays pinch for the rest of the gesture, even if the fingers then travel.
        assertEquals(TwoFingerClassifier.Decision.PINCH, c.update(113.0, 260.0, 300.0))
    }

    @Test
    fun fingersMovingTogetherIsScroll() {
        val c = TwoFingerClassifier()
        c.reset(100.0, 200.0, 300.0)
        assertEquals(TwoFingerClassifier.Decision.UNDECIDED, c.update(101.0, 200.0, 292.0))
        assertEquals(TwoFingerClassifier.Decision.SCROLL, c.update(102.0, 200.0, 287.0))
        assertEquals(-13.0, c.travelY, 1e-9)
        assertEquals(TwoFingerClassifier.Decision.SCROLL, c.update(160.0, 200.0, 287.0))
    }

    @Test
    fun resetStartsTheDecisionOver() {
        val c = TwoFingerClassifier()
        c.reset(100.0, 0.0, 0.0)
        c.update(100.0, 20.0, 0.0)
        c.reset(80.0, 20.0, 0.0)
        assertEquals(TwoFingerClassifier.Decision.UNDECIDED, c.decision)
        assertEquals(TwoFingerClassifier.Decision.PINCH, c.update(60.0, 20.0, 0.0))
    }

    @Test
    fun pinchStepsPerQuarterScale() {
        val z = PinchZoomAccumulator()
        z.begin(100.0)
        assertEquals(0, z.update(120.0))
        assertEquals(1, z.update(125.0))
        assertEquals(0, z.update(150.0)) // next step at 156.25
        assertEquals(1, z.update(157.0))
        assertEquals(2, z.update(250.0)) // 195.3, 244.1
        z.begin(100.0)
        assertEquals(0, z.update(81.0))
        assertEquals(-1, z.update(80.0))
        assertEquals(-2, z.update(50.0)) // 64, 51.2
        // Reversing direction zooms back in relative to the last step.
        assertEquals(1, z.update(64.5))
    }

    // endregion

    // region Swipe between pages

    private fun scroll(vararg steps: Pair<Double, Double>) = ScrollSwipeTracker().apply {
        reset()
        steps.forEach { (dx, dy) -> add(dx, dy) }
    }

    @Test
    fun fastHorizontalFlingSwipesPages() {
        val right = scroll(*Array(8) { 10.0 to 0.5 })
        assertEquals(TrackpadAction.PAGE_BACK, right.pageSwipe(velocityX = 1200.0))
        val left = scroll(*Array(8) { -10.0 to -0.5 })
        assertEquals(TrackpadAction.PAGE_FORWARD, left.pageSwipe(velocityX = -1200.0))
    }

    @Test
    fun pageSwipeNeedsSpeedTravelAndStraightness() {
        val horizontal = scroll(*Array(8) { 10.0 to 0.0 })
        assertNull("too slow", horizontal.pageSwipe(899.0))
        assertNull("velocity against the travel", horizontal.pageSwipe(-1500.0))
        assertNull("too short", scroll(*Array(5) { 10.0 to 0.0 }).pageSwipe(1500.0))
        assertNull("too diagonal at the end", scroll(*Array(8) { 10.0 to 4.0 }).pageSwipe(1500.0))
        // Scrolled vertically first, then flicked sideways: still a scroll, not a page swipe.
        val bent = scroll(0.0 to 30.0, 100.0 to 0.0, 100.0 to 0.0, 100.0 to 0.0)
        assertTrue(kotlin.math.abs(bent.totalX) >= 3 * kotlin.math.abs(bent.totalY))
        assertNull(bent.pageSwipe(1500.0))
    }

    // endregion

    // region Multi-finger

    private fun fingers(count: Int, dx: Double = 0.0, dy: Double = 0.0, spread: Double = 1.0): List<Finger> =
        (0 until count).map { i ->
            val angle = 2 * Math.PI * i / count
            Finger(i.toLong(), 200 + dx + 40 * spread * kotlin.math.cos(angle), 300 + dy + 40 * spread * kotlin.math.sin(angle))
        }

    private fun swipe(count: Int, dx: Double, dy: Double): TrackpadAction? {
        val m = MultiFingerClassifier()
        m.update(fingers(count))
        var result: TrackpadAction? = null
        for (step in 1..10) {
            m.update(fingers(count, dx * step / 10, dy * step / 10))?.let {
                assertNull("fires only once", result)
                result = it
            }
        }
        return result
    }

    @Test
    fun threeAndFourFingerSwipes() {
        for (count in 3..4) {
            assertEquals(TrackpadAction.MISSION_CONTROL, swipe(count, 5.0, -80.0))
            assertEquals(TrackpadAction.APP_EXPOSE, swipe(count, -5.0, 80.0))
            assertEquals(TrackpadAction.NEXT_SPACE, swipe(count, -80.0, 10.0))
            assertEquals(TrackpadAction.PREVIOUS_SPACE, swipe(count, 80.0, -10.0))
        }
    }

    @Test
    fun swipeNeedsDistanceAndDominantAxis() {
        assertNull(swipe(3, 0.0, -49.0))
        assertNull("diagonal", swipe(3, 60.0, -50.0))
        assertNull(MultiFingerClassifier.swipeDirection(50.0, 0.0))
        assertEquals(TrackpadAction.PREVIOUS_SPACE, MultiFingerClassifier.swipeDirection(51.0, 34.0))
        assertNull(MultiFingerClassifier.swipeDirection(51.0, 35.0))
    }

    @Test
    fun swipeFiresOnceThenIgnoresMovement() {
        val m = MultiFingerClassifier()
        m.update(fingers(3))
        assertEquals(TrackpadAction.MISSION_CONTROL, m.update(fingers(3, 0.0, -60.0)))
        assertNull(m.update(fingers(3, 0.0, -200.0)))
        assertNull(m.update(fingers(3, 200.0, -200.0)))
        assertNull("no tap after a swipe", m.finish(200))
    }

    @Test
    fun fingerLandingDoesNotReadAsTranslation() {
        val m = MultiFingerClassifier()
        m.update(fingers(3).take(2))
        // The third finger lands far away: the centroid jumps, but nothing moved.
        assertNull(m.update(fingers(3).take(2) + Finger(2, 500.0, 300.0)))
        assertEquals(0.0, m.translationX, 1e-9)
        assertEquals(TrackpadAction.LOOK_UP, m.finish(200))
    }

    @Test
    fun threeFingerTap() {
        val m = MultiFingerClassifier()
        m.update(fingers(3))
        m.update(fingers(3, 5.0, 5.0))
        assertEquals(TrackpadAction.LOOK_UP, m.finish(300))
    }

    @Test
    fun tapThresholds() {
        MultiFingerClassifier().apply {
            update(fingers(3)); update(fingers(3, 12.0, 0.0))
            assertNull("moved 12 dp", finish(200))
        }
        MultiFingerClassifier().apply {
            update(fingers(3)); update(fingers(3, 11.0, 0.0))
            assertEquals(TrackpadAction.LOOK_UP, finish(449))
        }
        MultiFingerClassifier().apply {
            update(fingers(3))
            assertNull("held too long", finish(450))
        }
        MultiFingerClassifier().apply {
            // Moved away and came back: the furthest travel counts.
            update(fingers(3)); update(fingers(3, 30.0, 0.0)); update(fingers(3))
            assertNull(finish(200))
        }
        MultiFingerClassifier().apply {
            update(fingers(4))
            assertNull("four-finger tap does nothing", finish(200))
        }
    }

    @Test
    fun fourFingerSpreadShowsDesktop() {
        val m = MultiFingerClassifier()
        m.update(fingers(4))
        assertNull(m.update(fingers(4, spread = 1.3)))
        assertEquals(TrackpadAction.SHOW_DESKTOP, m.update(fingers(4, spread = 1.45)))
        assertNull(m.update(fingers(4, spread = 2.0)))
        assertNull(m.finish(200))
    }

    @Test
    fun threeFingerSpreadIsNotShowDesktop() {
        val m = MultiFingerClassifier()
        m.update(fingers(3))
        assertNull(m.update(fingers(3, spread = 2.0)))
    }

    @Test
    fun spreadBaselineStartsWhenFourthFingerLands() {
        val m = MultiFingerClassifier()
        m.update(fingers(3, spread = 0.5))
        // Fourth finger lands with the others already wide apart: that is the baseline, not a spread.
        assertNull(m.update(fingers(4, spread = 1.0)))
        assertEquals(TrackpadAction.SHOW_DESKTOP, m.update(fingers(4, spread = 1.5)))
    }

    // endregion
}
