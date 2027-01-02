package org.mozufu.pirc.files

import android.content.ContentResolver
import android.content.ContentValues
import android.net.Uri
import android.provider.MediaStore
import java.io.File
import java.io.IOException
import java.io.OutputStream

/** Where a file that arrives in parts goes. All calls are on one thread. */
interface SaveSink {
    fun write(bytes: ByteArray)

    /** The file is complete; returns the name it has, or null when there is none to tell. */
    fun finish(): String?

    /** Leaves nothing behind. */
    fun discard()
}

/** A document the user chose in the save picker. */
class DocumentSink(private val content: ContentAccess, private val uri: Uri, private val name: String) : SaveSink {
    private val output: OutputStream = try {
        content.write(uri) ?: throw IOException("No stream")
    } catch (e: Exception) {
        runCatching { content.delete(uri) }
        throw e
    }

    override fun write(bytes: ByteArray) = output.write(bytes)

    override fun finish(): String {
        output.close()
        val saved = runCatching { content.describe(uri).first }.getOrNull()
        return saved?.let { cleanFileName(it, name) } ?: name
    }

    override fun discard() {
        runCatching { output.close() }
        runCatching { content.delete(uri) }
    }
}

/** A file in the phone's Downloads, which other apps see once it is complete. */
class DownloadSink(private val resolver: ContentResolver, private val name: String, mimeType: String) : SaveSink {
    private val uri = checkNotNull(
        resolver.insert(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.IS_PENDING, 1)
            },
        ),
    ) { "Unable to create the download" }

    private val output: OutputStream = try {
        checkNotNull(resolver.openOutputStream(uri))
    } catch (e: Exception) {
        runCatching { resolver.delete(uri, null, null) }
        throw e
    }

    override fun write(bytes: ByteArray) = output.write(bytes)

    override fun finish(): String {
        output.close()
        resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        // MediaStore may rename the file ("notes (1).txt") when the name is taken.
        resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) return it.getString(0) ?: name
        }
        return name
    }

    override fun discard() {
        runCatching { output.close() }
        runCatching { resolver.delete(uri, null, null) }
    }
}

/** A file in the share cache, for the app the user picks; [file] is there once it is complete. */
class ShareSink(private val cache: ShareCache, private val name: String, val mimeType: String) : SaveSink {
    private var share: Long? = null
    var file: File? = null
        private set

    override fun write(bytes: ByteArray) {
        share = cache.append(share, bytes)
    }

    override fun finish(): String? {
        file = cache.finish(share ?: throw IllegalArgumentException("An empty file cannot be shared"), name)
        return null
    }

    override fun discard() {
        share?.let(cache::discard)
    }
}
