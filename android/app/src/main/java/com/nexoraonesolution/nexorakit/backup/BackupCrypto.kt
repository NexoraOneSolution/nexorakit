package com.nexoraonesolution.nexorakit.backup

import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

object BackupCrypto {
    const val PBKDF2_ITERATIONS = 600_000
    const val SALT_BYTES = 16
    const val KEY_BITS = 256
    const val GCM_TAG_BITS = 128
    const val NONCE_BYTES = 12
    const val CHUNK_SIZE = 64 * 1024

    val MAGIC = byteArrayOf('N'.code.toByte(), 'K'.code.toByte(), 'B'.code.toByte(), 'A'.code.toByte(), 'C'.code.toByte(), 'K'.code.toByte(), 'U'.code.toByte(), 'P'.code.toByte())
    const val FORMAT_VERSION: Short = 1

    private val rng = SecureRandom()

    fun randomBytes(count: Int): ByteArray = ByteArray(count).also { rng.nextBytes(it) }

    fun deriveKey(password: CharArray, salt: ByteArray, iterations: Int = PBKDF2_ITERATIONS): SecretKeySpec {
        require(password.isNotEmpty()) { "Password must not be empty" }
        require(salt.size == SALT_BYTES) { "Salt must be $SALT_BYTES bytes" }
        val spec = PBEKeySpec(password, salt, iterations, KEY_BITS)
        try {
            val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            val keyBytes = factory.generateSecret(spec).encoded
            return SecretKeySpec(keyBytes, "AES")
        } finally {
            spec.clearPassword()
        }
    }

    fun chunkNonce(baseNoncePrefix: ByteArray, chunkIndex: Long): ByteArray {
        require(baseNoncePrefix.size == 8) { "Nonce prefix must be 8 bytes" }
        val nonce = ByteArray(NONCE_BYTES)
        System.arraycopy(baseNoncePrefix, 0, nonce, 0, 8)
        nonce[8] = ((chunkIndex ushr 24) and 0xFF).toByte()
        nonce[9] = ((chunkIndex ushr 16) and 0xFF).toByte()
        nonce[10] = ((chunkIndex ushr 8) and 0xFF).toByte()
        nonce[11] = (chunkIndex and 0xFF).toByte()
        return nonce
    }

    fun chunkAad(chunkIndex: Long, isFinal: Boolean): ByteArray {
        val aad = ByteArray(9)
        for (b in 0 until 8) {
            aad[b] = ((chunkIndex ushr (56 - b * 8)) and 0xFF).toByte()
        }
        aad[8] = if (isFinal) 1 else 0
        return aad
    }

    fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
}
