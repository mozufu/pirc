package org.mozufu.pirc.files

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.UUID

class NoSpaceException : IOException("There is no room for the file")

/**
 * Copies of large files the user picked, in `cacheDir/picked/`. Dart gets the path and
 * reads a part at a time, so that a large file is never in memory whole. A copy, because
 * another app may take its file back before it is sent. What was picked lives as long as
 * the app's process: [prune] with nothing to keep removes the rest at the next start.
 */
class PickedFiles(
    cacheDir: File,
    private val free: () -> Long = { cacheDir.usableSpace },
    private val clock: () -> Long = System::currentTimeMillis,
) {
    val root = File(cacheDir, DIR)

    /** Copies [input], of [size] bytes when that is known, failing past [limit]. */
    fun copy(input: InputStream, size: Long?, limit: Long): File {
        if (free() < (size ?: 0) + MARGIN) throw NoSpaceException()
        check(root.isDirectory || root.mkdirs()) { "Could not create the folder" }
        val target = File(root, UUID.randomUUID().toString())
        try {
            FileOutputStream(target).use { output ->
                val buffer = ByteArray(256 * 1024)
                var total = 0L
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    if (total > limit) throw TooLargeException()
                    output.write(buffer, 0, count)
                }
            }
        } catch (e: Exception) {
            target.delete()
            throw if (e is IOException && e !is TooLargeException && free() < MARGIN) NoSpaceException() else e
        }
        return target
    }

    /** Removes the copies that no draft has any more; a new one is left alone for a while. */
    fun prune(keep: Set<String>, olderThanMillis: Long = UNUSED_MILLIS) {
        val now = clock()
        root.listFiles()?.forEach { file ->
            if (file.path !in keep && now - file.lastModified() >= olderThanMillis) file.delete()
        }
    }

    companion object {
        const val DIR = "picked"
        const val MARGIN = 32L * 1024 * 1024

        /** A message on its way may still be reading a file its draft has lost. */
        const val UNUSED_MILLIS = 60 * 60 * 1000L
    }
}
