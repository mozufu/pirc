package org.mozufu.pirc.refreshrate

import org.junit.Assert.assertEquals
import org.junit.Test
import org.mozufu.pirc.call

class RefreshRateChannelTest {
    private val modes = listOf(
        RateMode(1, 1080, 2400, 60.000004f),
        RateMode(2, 1080, 2400, 90f),
        RateMode(3, 1080, 2400, 120f),
        // Sharper, and as fast: a wish for a rate never changes the resolution.
        RateMode(4, 1440, 3200, 144f),
    )

    private class Window(var modes: List<RateMode>, var current: RateMode?) : RateWindow {
        val preferred = mutableListOf<Int>()

        override fun modes() = modes

        override fun current() = current

        override fun prefer(id: Int) {
            preferred += id
        }
    }

    @Test fun theModeIsTheOneOfThisResolutionWithTheRate() {
        assertEquals(1, modeFor(RefreshRate.SIXTY, modes, modes[2]))
        assertEquals(3, modeFor(RefreshRate.HIGHEST, modes, modes[0]))
        assertEquals(4, modeFor(RefreshRate.HIGHEST, modes, modes[3]))
    }

    @Test fun theSystemChoosesWhereNothingIsAskedOrNothingFits() {
        assertEquals(NO_PREFERENCE, modeFor(RefreshRate.SYSTEM, modes, modes[0]))
        assertEquals(NO_PREFERENCE, modeFor(RefreshRate.SIXTY, modes, modes[3]))
        assertEquals(NO_PREFERENCE, modeFor(RefreshRate.HIGHEST, emptyList(), null))
    }

    @Test fun aChoiceIsAskedForAtOnceAndAgainOnAnotherDisplay() {
        val window = Window(modes, modes[0])
        val channel = RefreshRateChannel(window)
        channel.foreground()
        assertEquals(emptyList<Int>(), window.preferred)
        channel.call("select", mapOf("rate" to "highest"))
        assertEquals(listOf(3), window.preferred)
        window.modes = listOf(RateMode(7, 2000, 2000, 120f))
        window.current = window.modes[0]
        channel.foreground()
        assertEquals(listOf(3, 7), window.preferred)
        channel.call("select", mapOf("rate" to "system"))
        assertEquals(listOf(3, 7, NO_PREFERENCE), window.preferred)
    }

    @Test fun anUnknownRateChangesNothing() {
        val window = Window(modes, modes[0])
        RefreshRateChannel(window).call("select", mapOf("rate" to "warp"))
        assertEquals(emptyList<Int>(), window.preferred)
    }
}
