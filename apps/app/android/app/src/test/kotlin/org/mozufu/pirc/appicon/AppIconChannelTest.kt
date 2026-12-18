package org.mozufu.pirc.appicon

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.mozufu.pirc.call

class AppIconChannelTest {
    /** The manifest's states: dark enabled, light not. Records each change in order. */
    private class Aliases(
        var dark: Boolean = true,
        var light: Boolean = false,
        var failOn: AppIcon? = null,
    ) : LauncherAliases {
        val changes = mutableListOf<String>()

        override fun isEnabled(icon: AppIcon) = if (icon == AppIcon.DARK) dark else light

        override fun setEnabled(icon: AppIcon, enabled: Boolean) {
            if (icon == failOn) throw SecurityException("no")
            changes += "${icon.wire}=$enabled"
            if (icon == AppIcon.DARK) dark = enabled else light = enabled
        }
    }

    private fun channel(aliases: Aliases) = AppIconChannel(AppIconSwitcher(aliases))

    private fun AppIconChannel.select(variant: String?) = call("select", mapOf("variant" to variant))

    @Test fun theManifestDefaultIsTheDarkIconAndThatIsAlreadyCurrent() {
        val aliases = Aliases()
        assertFalse(AppIconSwitcher(aliases).apply(AppIcon.DARK))
        assertTrue(aliases.changes.isEmpty())
    }

    @Test fun theTargetIsEnabledBeforeTheOtherIsDisabled() {
        val aliases = Aliases()
        assertTrue(AppIconSwitcher(aliases).apply(AppIcon.LIGHT))
        assertEquals(listOf("light=true", "dark=false"), aliases.changes)
        assertTrue(AppIconSwitcher(aliases).apply(AppIcon.DARK))
        assertEquals(listOf("light=true", "dark=false", "dark=true", "light=false"), aliases.changes)
    }

    @Test fun anAliasStateLeftHalfDoneIsRepaired() {
        val both = Aliases(dark = true, light = true)
        assertTrue(AppIconSwitcher(both).apply(AppIcon.LIGHT))
        assertEquals(listOf("dark=false"), both.changes)
        val none = Aliases(dark = false, light = false)
        assertTrue(AppIconSwitcher(none).apply(AppIcon.DARK))
        assertEquals(listOf("dark=true"), none.changes)
    }

    @Test fun aFailedDisableStillLeavesTheTargetEnabled() {
        val aliases = Aliases(failOn = AppIcon.DARK)
        val channel = channel(aliases)
        channel.select("light")
        channel.stopped()
        assertEquals(listOf("light=true"), aliases.changes)
        assertTrue(aliases.light)
    }

    @Test fun aChoiceMadeInFrontWaitsForTheActivityToStop() {
        val aliases = Aliases()
        val channel = channel(aliases)
        assertNull(channel.select("light").errorCode)
        assertTrue(aliases.changes.isEmpty())
        channel.stopped()
        assertEquals(listOf("light=true", "dark=false"), aliases.changes)
        // Nothing is left to apply the next time.
        channel.stopped()
        assertEquals(2, aliases.changes.size)
    }

    @Test fun onlyTheLastChoiceMadeInFrontCounts() {
        val aliases = Aliases()
        val channel = channel(aliases)
        channel.select("light")
        channel.select("dark")
        channel.stopped()
        assertTrue(aliases.changes.isEmpty())
    }

    @Test fun aChoiceMadeWhileStoppedAppliesAtOnce() {
        val aliases = Aliases()
        val channel = channel(aliases)
        channel.stopped()
        channel.select("light")
        assertEquals(listOf("light=true", "dark=false"), aliases.changes)
        channel.foreground()
        channel.select("dark")
        assertEquals(2, aliases.changes.size)
    }

    @Test fun anUnknownVariantOrMethodChangesNothing() {
        val aliases = Aliases()
        val channel = channel(aliases)
        assertEquals("BAD_ARGUMENT", channel.select("blue").errorCode)
        assertEquals("BAD_ARGUMENT", channel.select(null).errorCode)
        assertTrue(channel.call("current").notImplemented)
        channel.stopped()
        assertTrue(aliases.changes.isEmpty())
    }

    @Test fun theChannelIsNamedForTheFeature() {
        assertEquals("org.mozufu.pirc/appicon", org.mozufu.pirc.PlatformChannels.channelName(channel(Aliases()).name))
    }
}
