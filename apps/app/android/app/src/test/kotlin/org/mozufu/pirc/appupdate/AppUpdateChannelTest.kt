package org.mozufu.pirc.appupdate

import android.content.pm.PackageInstaller
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.mozufu.pirc.call
import org.mozufu.pirc.direct

class AppUpdateChannelTest {
    @get:Rule val folder = TemporaryFolder()

    private class Host(override val directory: File, var allowed: Boolean = true) : UpdateHost {
        val committed = mutableListOf<String>()
        var commitFails = false
        var settings = 0
        var busy = false

        override fun installing() = busy

        override fun canInstall() = allowed

        override fun openInstallSettings() {
            settings++
        }

        override fun commit(file: File) {
            check(file.isFile) { "the file exists while it is committed" }
            if (commitFails) throw IllegalStateException("refused")
            committed += file.name
        }
    }

    private fun channel(host: Host) = AppUpdateChannel(host, direct, direct)

    private fun updates() = folder.newFolder("updates")

    private fun apk(dir: File, name: String = "pirc-0.12.2.apk") = File(dir, name).apply { writeBytes(byteArrayOf(1, 2, 3)) }

    @Test fun theFolderAndThePermissionAreReported() {
        val dir = updates()
        val host = Host(dir, allowed = false)
        val channel = channel(host)
        assertEquals("appupdate", channel.name)
        assertEquals(dir.absolutePath, channel.call("directory").value)
        assertEquals(false, channel.call("canInstall").value)
        host.allowed = true
        assertEquals(true, channel.call("canInstall").value)
        assertNull(channel.call("openInstallSettings").errorCode)
        assertEquals(1, host.settings)
    }

    @Test fun whetherTheInstallerIsAtWorkIsReported() {
        val host = Host(updates())
        val channel = channel(host)
        assertEquals(false, channel.call("installing").value)
        host.busy = true
        assertEquals(true, channel.call("installing").value)
    }

    @Test fun aDownloadedUpdateGoesToTheInstallerAndIsDeleted() {
        val dir = updates()
        val host = Host(dir)
        val file = apk(dir)
        val answer = channel(host).call("install", mapOf("path" to file.absolutePath))
        assertNull(answer.errorCode)
        assertEquals(listOf("pirc-0.12.2.apk"), host.committed)
        assertFalse(file.exists())
    }

    @Test fun theFileIsDeletedWhenTheInstallerRefusesIt() {
        val dir = updates()
        val host = Host(dir).apply { commitFails = true }
        val file = apk(dir)
        val answer = channel(host).call("install", mapOf("path" to file.absolutePath))
        assertEquals("INSTALL", answer.errorCode)
        assertFalse(file.exists())
    }

    @Test fun nothingGoesToTheInstallerWhileInstallingIsNotAllowed() {
        val dir = updates()
        val host = Host(dir, allowed = false)
        val file = apk(dir)
        val answer = channel(host).call("install", mapOf("path" to file.absolutePath))
        assertEquals("NOT_ALLOWED", answer.errorCode)
        assertTrue(host.committed.isEmpty())
        // Dart still holds the verified download and continues once it is allowed.
        assertTrue(file.exists())
    }

    @Test fun onlyAnApkInsideTheUpdatesFolderIsTaken() {
        val dir = updates()
        val host = Host(dir)
        val outside = apk(folder.newFolder("elsewhere"))
        val inside = apk(dir)
        val notApk = apk(dir, "notes.txt")
        val empty = File(dir, "empty.apk").apply { writeBytes(ByteArray(0)) }
        val subfolder = File(dir, "sub").apply { mkdirs() }
        val sneaky = File(dir, "../elsewhere/pirc-0.12.2.apk")
        for (path in listOf(outside.absolutePath, notApk.absolutePath, empty.absolutePath, subfolder.absolutePath, sneaky.path, "", "missing.apk")) {
            assertEquals(path, "INVALID", channel(host).call("install", mapOf("path" to path)).errorCode)
        }
        assertEquals("INVALID", channel(host).call("install").errorCode)
        assertTrue(host.committed.isEmpty())
        assertTrue(outside.exists())
        assertTrue(inside.exists())
    }

    private class Messenger : BinaryMessenger {
        override fun send(channel: String, message: ByteBuffer?) {}

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {}

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {}
    }

    @Test fun whatAnEarlierRunLeftIsDeletedOnAttach() {
        val dir = updates()
        val left = apk(dir)
        val channel = channel(Host(dir))
        channel.attached(MethodChannel(Messenger(), "org.mozufu.pirc/appupdate"))
        assertFalse(left.exists())
        assertTrue(dir.isDirectory)
        channel.detach()
        assertNull(InstallResults.listener)
    }

    @Test fun theInstallersAnswersAreNamedForDart() {
        val signature = "INSTALL_FAILED_UPDATE_INCOMPATIBLE: Existing package org.mozufu.pirc signatures do not match newer version"
        assertEquals(InstallOutcome.CONFIRM, outcomeOf(PackageInstaller.STATUS_PENDING_USER_ACTION, null))
        assertEquals(InstallOutcome.SUCCESS, outcomeOf(PackageInstaller.STATUS_SUCCESS, null))
        assertEquals(InstallOutcome.CANCELLED, outcomeOf(PackageInstaller.STATUS_FAILURE_ABORTED, "INSTALL_CANCELED_BY_USER"))
        // The status code for a signature mismatch is not the same on every Android version.
        assertEquals(InstallOutcome.SIGNATURE, outcomeOf(PackageInstaller.STATUS_FAILURE_INCOMPATIBLE, signature))
        assertEquals(InstallOutcome.SIGNATURE, outcomeOf(PackageInstaller.STATUS_FAILURE_CONFLICT, signature))
        assertEquals(InstallOutcome.SIGNATURE, outcomeOf(PackageInstaller.STATUS_FAILURE, "signatures do not match"))
        assertEquals(InstallOutcome.INCOMPATIBLE, outcomeOf(PackageInstaller.STATUS_FAILURE_INCOMPATIBLE, "INSTALL_FAILED_OLDER_SDK"))
        assertEquals(InstallOutcome.STORAGE, outcomeOf(PackageInstaller.STATUS_FAILURE_STORAGE, null))
        assertEquals(InstallOutcome.FAILED, outcomeOf(PackageInstaller.STATUS_FAILURE_INVALID, "INSTALL_FAILED_INVALID_APK"))
        assertEquals(InstallOutcome.FAILED, outcomeOf(PackageInstaller.STATUS_FAILURE, null))
    }
}
