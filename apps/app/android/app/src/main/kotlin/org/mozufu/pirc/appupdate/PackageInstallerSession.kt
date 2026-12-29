package org.mozufu.pirc.appupdate

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import java.io.File

/**
 * Why a `PackageInstaller` session rather than `ACTION_VIEW` of a FileProvider URI: the
 * bytes go straight from the app's private cache into the installer, so no other app is
 * ever given a URI or a read grant; `setAppPackageName` makes Android refuse an APK of
 * another package; and the session reports the outcome (a signature mismatch among them),
 * where a view intent says nothing. Android checks the signing certificate itself and
 * asks the user to confirm.
 */
internal object PackageInstallerSession {
    private const val ENTRY = "pirc.apk"

    fun commit(context: Context, file: File) {
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            // An update of this app only: the standard build's APK cannot replace the other flavor.
            setAppPackageName(context.packageName)
            setSize(file.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
            }
        }
        // A confirmation the user left stays behind as a session.
        installer.mySessions.filter { it.appPackageName == context.packageName }.forEach {
            runCatching { installer.abandonSession(it.sessionId) }
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite(ENTRY, 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out) }
                    session.fsync(out)
                }
                // Explicit, so the system can fill in the status extras of a mutable intent.
                val receiver = Intent(context, InstallResultReceiver::class.java).setPackage(context.packageName)
                val pending = PendingIntent.getBroadcast(
                    context,
                    id,
                    receiver,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
                )
                session.commit(pending.intentSender)
            }
        } catch (error: Exception) {
            runCatching { installer.abandonSession(id) }
            throw error
        }
    }
}

/** What the installer answered, as Dart's `InstallOutcome` names it. */
enum class InstallOutcome(val wire: String) {
    CONFIRM("confirm"),
    SUCCESS("success"),
    CANCELLED("cancelled"),
    SIGNATURE("signature"),
    INCOMPATIBLE("incompatible"),
    STORAGE("storage"),
    FAILED("failed"),
}

/**
 * The outcome of a session's result broadcast. A mismatching signing certificate has its own
 * outcome, found by the installer's message (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`: the
 * signatures do not match), because the status code for it differs between Android versions.
 */
internal fun outcomeOf(status: Int, message: String?): InstallOutcome {
    val signature = message != null &&
        (message.contains("UPDATE_INCOMPATIBLE", ignoreCase = true) || message.contains("signature", ignoreCase = true))
    return when {
        status == PackageInstaller.STATUS_PENDING_USER_ACTION -> InstallOutcome.CONFIRM
        status == PackageInstaller.STATUS_SUCCESS -> InstallOutcome.SUCCESS
        status == PackageInstaller.STATUS_FAILURE_ABORTED -> InstallOutcome.CANCELLED
        signature -> InstallOutcome.SIGNATURE
        status == PackageInstaller.STATUS_FAILURE_STORAGE -> InstallOutcome.STORAGE
        status == PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> InstallOutcome.INCOMPATIBLE
        else -> InstallOutcome.FAILED
    }
}

/** Where the receiver tells the channel; null while no engine is attached. */
internal object InstallResults {
    @Volatile
    var listener: ((InstallOutcome) -> Unit)? = null
}

/** Receives a session's result. Not exported: only the system's `PendingIntent` reaches it. */
class InstallResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            // The system's own confirmation screen; the user's tap there is the consent.
            @Suppress("DEPRECATION")
            val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            confirm?.let { context.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        }
        InstallResults.listener?.invoke(outcomeOf(status, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)))
    }
}
