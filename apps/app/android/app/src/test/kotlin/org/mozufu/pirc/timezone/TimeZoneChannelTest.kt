package org.mozufu.pirc.timezone

import org.junit.Assert.assertEquals
import org.junit.Test
import org.mozufu.pirc.call

class TimeZoneChannelTest {
    @Test
    fun answersTheNameOfTheDeviceZone() {
        assertEquals("America/New_York", TimeZoneChannel { "America/New_York" }.call("name").value)
    }
}
