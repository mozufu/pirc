package org.mozufu.pirc.push

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mozufu.pirc.background.BackgroundClient
import org.mozufu.pirc.notifications.PushNote
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/** A push whose read the Gateway does not answer. */
@RunWith(RobolectricTestRunner::class)
class PushDeliveryTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val server = MockWebServer()

    /** Until it opens, the Gateway says nothing. */
    private val answer = CountDownLatch(1)
    private var state = "pending"

    @Before fun start() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                answer.await(30, TimeUnit.SECONDS)
                val body = JSONObject().put("state", state).put("epoch", "3")
                    .put("question", JSONObject().put("title", "Rerun only the failures?"))
                return MockResponse.Builder().code(200).body(body.toString()).build()
            }
        }
        server.start()
    }

    @After fun stop() {
        answer.countDown()
        server.close()
    }

    private val tag = PushNote.questionTag("s1", "3", "q1")

    private val note = PushNote.parse(
        JSONObject()
            .put("title", "Payroll is waiting for you")
            .put("body", "It needs your answer to go on.")
            .put("sessionName", "Payroll")
            .put("kind", "interaction_created")
            .put("sessionId", "s1")
            .put("interactionId", "q1")
            .put("interactionEpoch", "3")
            .put("category", "needs_you")
            .put("tag", tag)
            .toString().toByteArray(),
    )!!

    private val done = CountDownLatch(1)

    private fun deliver(lateAfter: Long) {
        val client = BackgroundClient(server.url("/"), "client-1", { "pirc_dev_token" })
        PushDelivery.show(context, note, "pairing-1", PushDelivery.reads(client), lateAfter) { done.countDown() }
    }

    private fun shown(): List<Notification> = manager.activeNotifications.filter { it.tag == tag }.map { it.notification }

    private fun Notification.title() = extras.getCharSequence(Notification.EXTRA_TITLE).toString()

    private fun Notification.text() = extras.getCharSequence(Notification.EXTRA_TEXT).toString()

    private fun awaitShown(): Notification {
        val end = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (shown().isEmpty()) {
            assertTrue("a notification while the Gateway is silent", System.nanoTime() < end)
            Thread.sleep(10)
        }
        return shown().single()
    }

    private fun finish() {
        answer.countDown()
        assertTrue(done.await(10, TimeUnit.SECONDS))
    }

    @Test fun aSilentGatewayGetsAGeneralNotificationThatTheStateReplaces() {
        assertEquals(5_000L, PushDelivery.LATE_AFTER)
        deliver(lateAfter = 50)
        val general = awaitShown()
        assertEquals("pirc", general.title())
        assertEquals("Something is waiting for you. Open pirc to see it.", general.text())
        assertEquals(null, general.actions)

        finish()
        val full = shown().single()
        assertEquals("Payroll is waiting for you", full.title())
        assertEquals("Rerun only the failures?", full.text())
        // The second one does not sound again.
        assertTrue(full.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0)
    }

    @Test fun theGeneralNotificationGoesWhenTheQuestionIsNoLongerOpen() {
        state = "answered"
        deliver(lateAfter = 50)
        awaitShown()
        finish()
        assertTrue(shown().isEmpty())
    }

    @Test fun aPromptAnswerShowsNothingGeneral() {
        answer.countDown()
        deliver(lateAfter = 60_000)
        assertTrue(done.await(10, TimeUnit.SECONDS))
        val full = shown().single()
        assertEquals("Rerun only the failures?", full.text())
        assertEquals(0, full.flags and Notification.FLAG_ONLY_ALERT_ONCE)
    }
}
