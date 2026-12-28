package org.mozufu.pirc.credentials

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import java.security.KeyStore
import java.security.UnrecoverableKeyException
import java.util.Base64
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The device token. Read and save touch the Keystore, which can take 100 ms or more
 * on first use: call them off the main thread. [read] throws when the Keystore fails;
 * the token is then kept, unless the same failure that reading again cannot fix lasts.
 */
interface CredentialStore {
    fun read(): String?
    fun save(token: String)
    fun delete()

    /** Whether the saved token was given up as unreadable since the last save. */
    fun wasLost(): Boolean
}

/**
 * Keeps the device token encrypted with a non-exportable AES-GCM key in the Android
 * Keystore (alias `pirc-device-token`). The app opts out of backups, so the ciphertext
 * never leaves the phone either. [key] returns the key, making it on first use.
 *
 * The IV and the ciphertext are kept as one value, so a read never pairs the IV of one
 * save with the ciphertext of another. Writes lock [prefs], which Android shares between
 * all stores of one process.
 */
class KeystoreCredentialStore(
    private val prefs: SharedPreferences,
    private val now: () -> Long = System::currentTimeMillis,
    private val key: () -> SecretKey,
) : CredentialStore {
    override fun read(): String? {
        val stored = prefs.getString(SEALED, null) ?: return null
        return try {
            // One byte of IV length, the IV, then the ciphertext with its tag.
            val bytes = Base64.getDecoder().decode(stored)
            val ivLength = bytes.firstOrNull()?.toInt() ?: 0
            require(ivLength in 1 until bytes.size) { "Bad IV length" }
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, bytes, 1, ivLength))
            val token = String(
                cipher.doFinal(bytes, 1 + ivLength, bytes.size - 1 - ivLength),
                Charsets.UTF_8,
            )
            forgetFailures()
            token
        } catch (error: Exception) {
            if (!error.isPermanent() || !failedForLong()) throw error
            // A lost or invalidated key, or a damaged value, cannot be recovered: the
            // user pairs again. A token saved meanwhile is kept.
            synchronized(prefs) {
                if (prefs.getString(SEALED, null) == stored) {
                    prefs.edit().remove(SEALED).remove(FAILING_SINCE).remove(FAILED_AT)
                        .putBoolean(LOST, true).commit()
                }
            }
            null
        }
    }

    /**
     * Notes a failure that looks permanent, and says whether such failures have gone on
     * for a minute. Android answers the same way while its key service is down for a
     * moment, so one failure, or several close together, delete nothing.
     */
    private fun failedForLong(): Boolean = synchronized(prefs) {
        val time = now()
        val since = prefs.getLong(FAILING_SINCE, 0)
        val last = prefs.getLong(FAILED_AT, 0)
        // A first failure, one long after the last, or a clock set back: counted anew.
        val anew = since == 0L || time < last || time - last > FAILURES_APART_MS
        prefs.edit().putLong(FAILING_SINCE, if (anew) time else since)
            .putLong(FAILED_AT, time).commit()
        !anew && time - since >= GIVE_UP_AFTER_MS
    }

    private fun forgetFailures() {
        if (prefs.contains(FAILING_SINCE)) {
            prefs.edit().remove(FAILING_SINCE).remove(FAILED_AT).apply()
        }
    }

    override fun wasLost(): Boolean = prefs.getBoolean(LOST, false)

    override fun save(token: String) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val sealed = cipher.doFinal(token.toByteArray(Charsets.UTF_8))
        val iv = cipher.iv
        val bytes = byteArrayOf(iv.size.toByte()) + iv + sealed
        val saved = synchronized(prefs) {
            prefs.edit().putString(SEALED, Base64.getEncoder().encodeToString(bytes))
                .remove(FAILING_SINCE).remove(FAILED_AT).remove(LOST).commit()
        }
        check(saved) { "The token could not be saved" }
    }

    override fun delete() {
        synchronized(prefs) {
            prefs.edit().remove(SEALED).remove(FAILING_SINCE).remove(FAILED_AT).remove(LOST)
                .commit()
        }
    }

    companion object {
        const val ALIAS = "pirc-device-token"
        private const val PREFS = "credentials"
        private const val KEYSTORE = "AndroidKeyStore"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val TAG_BITS = 128
        private const val SEALED = "sealed"
        private const val FAILING_SINCE = "failingSince"
        private const val FAILED_AT = "failedAt"
        private const val LOST = "lost"

        /** How long failures that look permanent go on before the token is given up. */
        private const val GIVE_UP_AFTER_MS = 60_000L

        /** Failures further apart than this are not one run of failures. */
        private const val FAILURES_APART_MS = 10 * 60_000L

        /** Failures that reading again cannot fix. */
        private fun Exception.isPermanent() = this is AEADBadTagException ||
            this is KeyPermanentlyInvalidatedException ||
            this is UnrecoverableKeyException ||
            this is IllegalArgumentException

        fun create(context: Context) = KeystoreCredentialStore(
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE),
            key = ::keystoreKey,
        )

        private fun keystoreKey(): SecretKey {
            val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
            (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
            generator.init(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build(),
            )
            return generator.generateKey()
        }
    }
}
