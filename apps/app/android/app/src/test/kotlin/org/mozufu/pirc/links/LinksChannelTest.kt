package org.mozufu.pirc.links

import android.content.ActivityNotFoundException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mozufu.pirc.call
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class LinksChannelTest {
    @Test fun onlyWebAddressesOpenInTheBrowser() {
        val opened = mutableListOf<String>()
        val channel = LinksChannel(openUrl = { opened += it })
        assertNull(channel.call("openBrowser", mapOf("url" to "https://gateway.test/?pair=p1")).errorCode)
        assertEquals("INVALID", channel.call("openBrowser", mapOf("url" to "javascript:alert(1)")).errorCode)
        assertEquals("INVALID", channel.call("openBrowser", mapOf("url" to "file:///sdcard/x")).errorCode)
        assertEquals("INVALID", channel.call("openBrowser", mapOf("url" to "https:///nohost")).errorCode)
        assertEquals("INVALID", channel.call("openBrowser").errorCode)
        assertEquals(listOf("https://gateway.test/?pair=p1"), opened)

        val none = LinksChannel(openUrl = { throw ActivityNotFoundException() })
        assertEquals("NO_BROWSER", none.call("openBrowser", mapOf("url" to "http://gateway.test/")).errorCode)
        assertTrue(channel.call("other").notImplemented)
    }
}
