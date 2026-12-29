package org.mozufu.pirc.push

import android.content.Context
import android.os.PowerManager
import android.util.Log
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.mozufu.pirc.background.BackgroundClient
import org.mozufu.pirc.background.BackgroundConfig
import org.mozufu.pirc.notifications.CompactReads
import org.mozufu.pirc.notifications.NotificationRenderer
import org.mozufu.pirc.notifications.NotificationSpec
import org.mozufu.pirc.notifications.PushNote
import org.mozufu.pirc.notifications.PushReceipt
import org.mozufu.pirc.notifications.ReceiptStep
import org.mozufu.pirc.overlay.OverlayLauncher
import org.unifiedpush.android.connector.FailedReason
import org.unifiedpush.android.connector.PushService
import org.unifiedpush.android.connector.data.PushEndpoint
import org.unifiedpush.android.connector.data.PushMessage

/**
 * The connector's callbacks: endpoints for [PushRegistration], and pushes, which are shown
 * without the Flutter engine. The service is not exported; the connector's own receiver
 * takes the distributor's broadcasts and binds it with `PUSH_EVENT`.
 */
class PircPushService : PushService() {
    override fun onNewEndpoint(endpoint: PushEndpoint, instance: String) {
        val keys = endpoint.pubKeySet
        PushRegistration.get(applicationContext).onEndpoint(instance, endpoint.url, keys?.pubKey, keys?.auth)
    }

    override fun onMessage(message: PushMessage, instance: String) {
        // Only messages the connector decrypted with this registration's keys, while
        // that registration and pairing are current.
        if (!message.decrypted) return
        if (!PushRegistration.get(applicationContext).acceptsMessage(instance)) return
        val note = PushNote.parse(message.content) ?: return
        PushDelivery.deliver(applicationContext, note)
    }

    override fun onRegistrationFailed(reason: FailedReason, instance: String) =
        PushRegistration.get(applicationContext).fail(instance, reason.toString(), reason.isTemporary)

    override fun onUnregistered(instance: String) = PushRegistration.get(applicationContext).onUnregistered(instance)
}

/**
 * The reasons the connector says a later registration can get past. The others need the
 * user or are a refusal.
 */
internal val FailedReason.isTemporary: Boolean
    get() = this == FailedReason.NETWORK || this == FailedReason.INTERNAL_ERROR

/**
 * Reads the compact state and shows, updates or removes the notification, off the main
 * thread. A partial wake lock (at most [WAKE_TIMEOUT]) keeps the process running for the
 * read after the connector's binding ends, so a push is not lost to a sleeping phone.
 * Android may still freeze a process that has shown nothing after some seconds, so a read
 * that takes [LATE_AFTER] is met with a general notification, replaced when it answers.
 */
object PushDelivery {
    private val work = Executors.newSingleThreadExecutor()
    private val timer = Executors.newSingleThreadScheduledExecutor()

    /** The background client waits up to 40 s for a call; a push gets this much. */
    private const val WAKE_TIMEOUT = 45_000L

    internal const val LATE_AFTER = 5_000L

    fun deliver(context: Context, note: PushNote) {
        val app = context.applicationContext
        val wake = app.getSystemService(PowerManager::class.java)
            ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "pirc:push")
            ?.apply {
                setReferenceCounted(false)
                acquire(WAKE_TIMEOUT)
            }
        val release: () -> Unit = { runCatching { wake?.release() } }
        try {
            val target = BackgroundConfig.of(app).read() ?: return release()
            val client = BackgroundClient.create(app, target.gateway, target.clientId)
            show(app, note, target.pairingStamp, reads(client), done = release)
        } catch (error: Exception) {
            // A push is best effort; it must not stop the service.
            Log.w("PircPush", "Could not show a push: ${error.javaClass.simpleName}")
            release()
        }
    }

    /**
     * The part of [deliver] that reads and shows. The general notification is timed from
     * here, not from when the read starts: an earlier push may still be read.
     */
    internal fun show(
        app: Context,
        note: PushNote,
        pairingStamp: String,
        reads: CompactReads,
        lateAfter: Long = LATE_AFTER,
        done: () -> Unit = {},
    ) {
        val renderer = NotificationRenderer(app)
        val receipt = PushReceipt(reads, renderer::shownTags, shownTitle = renderer::shownTitle)
        val late = receipt.general(note)?.let { LateNotice(renderer, it) }
        val due = late?.let { timer.schedule({ runCatching { it.post() } }, lateAfter, TimeUnit.MILLISECONDS) }
        work.execute {
            try {
                val steps = receipt.plan(note)
                due?.cancel(false)
                renderer.apply(late?.settle(steps) ?: steps, pairingStamp)
                // Then, beside the notification, the quick-reply overlay when the read showed
                // a question with choices or a missed run. A failure here never touches the
                // notification, which is already posted.
                try {
                    OverlayLauncher.of(app).onReceipt(note, steps)
                } catch (error: RuntimeException) {
                    Log.w("PircPush", "Overlay not opened: ${error.javaClass.simpleName}")
                }
            } catch (error: Exception) {
                Log.w("PircPush", "Could not show a push: ${error.javaClass.simpleName}")
            } finally {
                done()
            }
        }
    }

    fun reads(client: BackgroundClient) = object : CompactReads {
        override fun interaction(sessionId: String, interactionId: String) = client.interaction(sessionId, interactionId)

        override fun scheduleRun(scheduleId: String, runId: String) = client.scheduleRun(scheduleId, runId)
    }
}

/** The general notification of one push: posted when the read is late, then settled. */
private class LateNotice(private val renderer: NotificationRenderer, private val spec: NotificationSpec) {
    private var settled = false
    private var posted = false

    @Synchronized fun post() {
        // One already on screen for this push says more.
        if (settled || spec.tag in renderer.shownTags()) return
        renderer.apply(listOf(ReceiptStep.Show(spec)))
        posted = true
    }

    /** [steps] as they replace the general notification, or remove it. */
    @Synchronized fun settle(steps: List<ReceiptStep>): List<ReceiptStep> {
        settled = true
        if (!posted) return steps
        var replaced = false
        val quiet = steps.map { step ->
            if (step is ReceiptStep.Show && step.spec.tag == spec.tag) {
                replaced = true
                ReceiptStep.Show(step.spec.copy(onlyAlertOnce = true))
            } else {
                step
            }
        }
        return if (replaced) quiet else listOf(ReceiptStep.Remove(spec.tag)) + quiet
    }
}
