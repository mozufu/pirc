package org.mozufu.pirc.appupdate

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executor
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import org.mozufu.pirc.PlatformFeature
import org.mozufu.pirc.mainThreadExecutor

/** What the channel needs from the system; tests give a fake. */
interface UpdateHost {
    /** `cacheDir/updates/`, which exists: the app's private cache, served to no other app. */
    val directory: File

    /** "Install unknown apps" is allowed for this app. */
    fun canInstall(): Boolean

    /** Opens that setting for this app; throws [ActivityNotFoundException] when there is none. */
    fun openInstallSettings()

    /** Whether the installer is working on a session of this app. */
    fun installing(): Boolean

    /** Streams [file] into a package installer session for this app and commits it. */
    fun commit(file: File)
}

class ActivityUpdateHost(private val activity: Activity) : UpdateHost {
    override val directory: File = File(activity.cacheDir, DIR).apply { mkdirs() }

    override fun canInstall(): Boolean = activity.packageManager.canRequestPackageInstalls()

    override fun openInstallSettings() = activity.startActivity(
        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")),
    )

    override fun installing(): Boolean = activity.packageManager.packageInstaller.mySessions.any {
        it.appPackageName == activity.packageName && it.isActive
    }

    override fun commit(file: File) = PackageInstallerSession.commit(activity.applicationContext, file)

    companion object {
        const val DIR = "updates"
    }
}

/**
 * `org.mozufu.pirc/appupdate`: the app installs its own update (P70, plans/updates.md). Dart
 * downloads the APK into [UpdateHost.directory] and checks its size and SHA-256 against the
 * release file; only then does it call `install`. Nothing in the file is loaded or run here.
 * - `directory` → the folder to download into
 * - `canInstall` → whether "Install unknown apps" is allowed for the app
 * - `installing` → whether the installer is working on a session of this app
 * - `openInstallSettings`: opens that setting (error `UNAVAILABLE` when there is none)
 * - `install {path}`: streams the file (which must be a `.apk` directly inside the folder)
 *   into a `PackageInstaller` session for this app and deletes it. Errors: `INVALID` (not a
 *   downloaded update), `NOT_ALLOWED` ("Install unknown apps" is off), `INSTALL`.
 * - To Dart, `status {outcome}` for what the installer answers (see [InstallOutcome]).
 *
 * Whatever an earlier run left in the folder is deleted when the channel attaches.
 */
class AppUpdateChannel(
    private val host: UpdateHost,
    private val work: Executor,
    private val reply: Executor = mainThreadExecutor(),
    private val owned: ExecutorService? = null,
) : PlatformFeature {
    override val name = "appupdate"

    override fun attached(channel: MethodChannel) {
        InstallResults.listener = { outcome ->
            reply.execute { channel.invokeMethod("status", mapOf("outcome" to outcome.wire)) }
        }
        work.execute { runCatching { clean() } }
    }

    override fun detach() {
        InstallResults.listener = null
        owned?.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "directory" -> result.success(host.directory.apply { mkdirs() }.absolutePath)
            "canInstall" -> result.success(host.canInstall())
            "installing" -> result.success(host.installing())
            "openInstallSettings" -> try {
                host.openInstallSettings()
                result.success(null)
            } catch (_: ActivityNotFoundException) {
                result.error("UNAVAILABLE", "No settings screen answers", null)
            }
            "install" -> {
                val path = call.argument<String>("path")
                work.execute {
                    val outcome = runCatching { install(path) }
                    reply.execute {
                        outcome.fold(
                            onSuccess = { result.success(null) },
                            onFailure = {
                                val code = when (it) {
                                    is NotAllowedException -> "NOT_ALLOWED"
                                    is IllegalArgumentException -> "INVALID"
                                    else -> "INSTALL"
                                }
                                result.error(code, it.message ?: it.javaClass.simpleName, null)
                            },
                        )
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun install(path: String?) {
        val file = downloadedUpdate(path)
        if (!host.canInstall()) throw NotAllowedException()
        try {
            host.commit(file)
        } finally {
            // The installer has its own copy (or refused it); the download is not needed again.
            file.delete()
        }
    }

    /** The `.apk` named by [path] when it is a plain file directly inside the updates folder. */
    internal fun downloadedUpdate(path: String?): File {
        require(!path.isNullOrEmpty() && path.length <= MAX_PATH) { "path is required" }
        val file = File(path).canonicalFile
        require(file.parentFile == host.directory.canonicalFile) { "Not in the updates folder" }
        require(file.name.endsWith(".apk") && file.isFile && file.length() > 0) { "Not a downloaded update" }
        return file
    }

    private fun clean() {
        host.directory.listFiles()?.forEach { if (it.isFile) it.delete() }
    }

    companion object {
        private const val MAX_PATH = 4096

        fun create(activity: Activity): AppUpdateChannel {
            val work = Executors.newSingleThreadExecutor()
            return AppUpdateChannel(ActivityUpdateHost(activity), work, owned = work)
        }
    }
}

/** `NOT_ALLOWED`: the user has not allowed installing from this app. */
internal class NotAllowedException : IllegalStateException("Install unknown apps is off")
