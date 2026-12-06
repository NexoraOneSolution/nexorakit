package com.nexoraonesolution.nexorakit.backup

import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Streaming chunked AES-256-GCM output stream.
 *
 * File header:
 *   - Magic: 8 bytes ("NKBACKUP")
 *   - Version: 2 bytes (1)
 *   - Salt: 16 bytes
 *   - PBKDF2 iterations: 4 bytes
 *   - Nonce prefix: 8 bytes
 *
 * Followed by 1+ encrypted chunks:
 *   - isFinal: 1 byte (0 = more chunks follow, 1 = final chunk)
 *   - ciphertextLen: 4 bytes (includes 16-byte GCM tag)
 *   - ciphertext: ciphertextLen bytes, encrypted with nonce(prefix || index) and AAD(index || isFinal)
 */
class ChunkedAesGcmOutputStream(
    private val out: OutputStream,
    private val key: SecretKeySpec,
    salt: ByteArray,
    iterations: Int = BackupCrypto.PBKDF2_ITERATIONS,
) : OutputStream() {
    private val dos = DataOutputStream(out)
    private val noncePrefix = BackupCrypto.randomBytes(8)
    private val buffer = ByteArray(BackupCrypto.CHUNK_SIZE)
    private var bufLen = 0
    private var chunkIndex = 0L
    private var closed = false

    init {
        dos.write(BackupCrypto.MAGIC)
        dos.writeShort(BackupCrypto.FORMAT_VERSION.toInt())
        dos.write(salt)
        dos.writeInt(iterations)
        dos.write(noncePrefix)
    }

    override fun write(b: Int) {
        buffer[bufLen++] = b.toByte()
        if (bufLen == buffer.size) flushChunk(isFinal = false)
    }

    override fun write(b: ByteArray, off: Int, len: Int) {
        var offset = off
        var remaining = len
        while (remaining > 0) {
            val space = buffer.size - bufLen
            val take = minOf(space, remaining)
            System.arraycopy(b, offset, buffer, bufLen, take)
            bufLen += take
            offset += take
            remaining -= take
            if (bufLen == buffer.size) flushChunk(isFinal = false)
        }
    }

    override fun flush() {
        dos.flush()
    }

    override fun close() {
        if (closed) return
        closed = true
        flushChunk(isFinal = true)
        dos.flush()
        dos.close()
    }

    private fun flushChunk(isFinal: Boolean) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val nonce = BackupCrypto.chunkNonce(noncePrefix, chunkIndex)
        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(BackupCrypto.GCM_TAG_BITS, nonce))
        cipher.updateAAD(BackupCrypto.chunkAad(chunkIndex, isFinal))
        val ct = cipher.doFinal(buffer, 0, bufLen)
        dos.writeByte(if (isFinal) 1 else 0)
        dos.writeInt(ct.size)
        dos.write(ct)
        bufLen = 0
        chunkIndex++
    }
}

/**
 * Streaming chunked AES-256-GCM input stream. Rejects wrong passwords, tampering,
 * and truncated files (missing final chunk).
 */
class ChunkedAesGcmInputStream(
    input: InputStream,
    password: CharArray,
) : InputStream() {
    private val dis = DataInputStream(input)
    private val key: SecretKeySpec
    private val noncePrefix = ByteArray(8)
    private var chunk = ByteArray(0)
    private var pos = 0
    private var chunkIndex = 0L
    private var finished = false

    init {
        val magic = ByteArray(BackupCrypto.MAGIC.size)
        dis.readFully(magic)
        if (!magic.contentEquals(BackupCrypto.MAGIC)) {
            throw IOException("Not a valid .nkbackup file")
        }
        val version = dis.readShort()
        if (version != BackupCrypto.FORMAT_VERSION) {
            throw IOException("Unsupported backup version: $version")
        }
        val salt = ByteArray(BackupCrypto.SALT_BYTES)
        dis.readFully(salt)
        val iterations = dis.readInt()
        if (iterations < 100_000 || iterations > 5_000_000) {
            throw IOException("Invalid key derivation iterations: $iterations")
        }
        dis.readFully(noncePrefix)
        key = BackupCrypto.deriveKey(password, salt, iterations)
    }

    override fun read(): Int {
        val single = ByteArray(1)
        val n = read(single, 0, 1)
        return if (n == -1) -1 else (single[0].toInt() and 0xFF)
    }

    override fun read(b: ByteArray, off: Int, len: Int): Int {
        if (len == 0) return 0
        while (pos >= chunk.size) {
            if (finished) return -1
            readNextChunk()
        }
        val avail = minOf(len, chunk.size - pos)
        System.arraycopy(chunk, pos, b, off, avail)
        pos += avail
        return avail
    }

    override fun close() {
        dis.close()
    }

    private fun readNextChunk() {
        val flagByte = try {
            dis.readByte().toInt()
        } catch (e: EOFException) {
            throw EOFException("Backup file is truncated (missing final chunk)")
        }
        val isFinal = when (flagByte) {
            0 -> false
            1 -> true
            else -> throw IOException("Corrupt chunk flag: $flagByte")
        }
        val ctLen = dis.readInt()
        if (ctLen < 16 || ctLen > BackupCrypto.CHUNK_SIZE + 64) {
            throw IOException("Invalid chunk length: $ctLen")
        }
        val ct = ByteArray(ctLen)
        dis.readFully(ct)

        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val nonce = BackupCrypto.chunkNonce(noncePrefix, chunkIndex)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(BackupCrypto.GCM_TAG_BITS, nonce))
        cipher.updateAAD(BackupCrypto.chunkAad(chunkIndex, isFinal))
        chunk = cipher.doFinal(ct)
        pos = 0
        chunkIndex++
        if (isFinal) finished = true
    }
}

/**
 * Writes streaming entries into an encrypted `.nkbackup` container and appends `manifest.json`.
 */
class BackupContainerWriter(
    out: OutputStream,
    password: CharArray,
    private val deviceModel: String,
    private val androidVersion: String,
    private val createdAtIso: String,
    salt: ByteArray = BackupCrypto.randomBytes(BackupCrypto.SALT_BYTES),
    iterations: Int = BackupCrypto.PBKDF2_ITERATIONS,
) : AutoCloseable {
    private val key = BackupCrypto.deriveKey(password, salt, iterations)
    private val cryptoOut = ChunkedAesGcmOutputStream(out, key, salt, iterations)
    private val zipOut = ZipOutputStream(cryptoOut)
    private val parts = linkedMapOf<BackupPartId, MutableList<BackupEntryMeta>>()
    private val copyBuf = ByteArray(32 * 1024)
    private var closed = false

    fun writeEntry(
        part: BackupPartId,
        entryPath: String,
        mimeType: String? = null,
        onBytes: (Long) -> Unit = {},
        writer: (OutputStream) -> Unit,
    ) {
        zipOut.putNextEntry(ZipEntry(entryPath))
        val digest = MessageDigest.getInstance("SHA-256")
        var size = 0L
        val countingOut = object : OutputStream() {
            override fun write(b: Int) {
                val arr = byteArrayOf(b.toByte())
                write(arr, 0, 1)
            }

            override fun write(b: ByteArray, off: Int, len: Int) {
                zipOut.write(b, off, len)
                digest.update(b, off, len)
                size += len
                onBytes(len.toLong())
            }
        }
        writer(countingOut)
        zipOut.closeEntry()
        val sha = digest.digest().joinToString("") { "%02x".format(it) }
        parts.getOrPut(part) { mutableListOf() }.add(BackupEntryMeta(entryPath, size, sha, mimeType))
    }

    fun writeStreamEntry(
        part: BackupPartId,
        entryPath: String,
        input: InputStream,
        mimeType: String? = null,
        checkCancelled: () -> Unit = {},
        onBytes: (Long) -> Unit = {},
    ) {
        writeEntry(part, entryPath, mimeType, onBytes) { out ->
            while (true) {
                checkCancelled()
                val n = input.read(copyBuf)
                if (n <= 0) break
                out.write(copyBuf, 0, n)
            }
        }
    }

    fun buildManifest(): BackupManifest {
        val partList = parts.map { (part, entries) ->
            BackupPartMeta(
                id = part.id,
                label = part.label,
                itemCount = entries.size,
                totalBytes = entries.sumOf { it.sizeBytes },
                entries = entries,
            )
        }
        return BackupManifest(
            version = 1,
            createdAtIso = createdAtIso,
            deviceModel = deviceModel,
            androidVersion = androidVersion,
            parts = partList,
        )
    }

    override fun close() {
        if (closed) return
        closed = true
        val manifestJson = BackupJson.encodeManifest(buildManifest()).toByteArray(Charsets.UTF_8)
        zipOut.putNextEntry(ZipEntry(MANIFEST_ENTRY))
        zipOut.write(manifestJson)
        zipOut.closeEntry()
        zipOut.finish()
        zipOut.close()
    }

    companion object {
        const val MANIFEST_ENTRY = "manifest.json"
    }
}

object BackupContainerReader {

    /**
     * Streams the entire encrypted `.nkbackup` container, verifying AES-GCM authentication tags,
     * reading `manifest.json`, and verifying the SHA-256 hash and byte size of every entry.
     */
    fun inspectAndVerify(
        openStream: () -> InputStream,
        password: CharArray,
        checkCancelled: () -> Unit = {},
    ): BackupManifest {
        val actualHashes = linkedMapOf<String, Pair<Long, String>>()
        var manifest: BackupManifest? = null
        val buf = ByteArray(32 * 1024)

        openStream().use { raw ->
            ChunkedAesGcmInputStream(raw, password).use { dec ->
                ZipInputStream(dec).use { zis ->
                    while (true) {
                        checkCancelled()
                        val entry = zis.nextEntry ?: break
                        if (entry.name == BackupContainerWriter.MANIFEST_ENTRY) {
                            val baos = ByteArrayOutputStream()
                            while (true) {
                                val n = zis.read(buf)
                                if (n <= 0) break
                                baos.write(buf, 0, n)
                            }
                            manifest = BackupJson.decodeManifest(baos.toString(Charsets.UTF_8.name()))
                        } else {
                            val digest = MessageDigest.getInstance("SHA-256")
                            var total = 0L
                            while (true) {
                                checkCancelled()
                                val n = zis.read(buf)
                                if (n <= 0) break
                                digest.update(buf, 0, n)
                                total += n
                            }
                            val hex = digest.digest().joinToString("") { "%02x".format(it) }
                            actualHashes[entry.name] = total to hex
                        }
                        zis.closeEntry()
                    }
                    // Drain any trailing bytes so the final GCM chunk tag is always verified.
                    val drain = ByteArray(64)
                    while (dec.read(drain) != -1) { /* verify EOF */ }
                }
            }
        }

        val mf = manifest ?: throw IOException("Backup is missing manifest.json")
        for (part in mf.parts) {
            for (entry in part.entries) {
                val actual = actualHashes[entry.path]
                    ?: throw IOException("Missing backup entry: ${entry.path}")
                if (actual.first != entry.sizeBytes || !actual.second.equals(entry.sha256, ignoreCase = true)) {
                    throw IOException("SHA-256 mismatch for ${entry.path}")
                }
            }
        }
        return mf
    }

    /**
     * Streams only entries belonging to [selectedPartIds], re-verifying SHA-256 hashes on the fly.
     */
    fun streamEntries(
        openStream: () -> InputStream,
        password: CharArray,
        manifest: BackupManifest,
        selectedPartIds: Set<String>,
        checkCancelled: () -> Unit = {},
        onEntry: (BackupPartMeta, BackupEntryMeta, InputStream) -> Unit,
    ) {
        val wanted = mutableMapOf<String, Pair<BackupPartMeta, BackupEntryMeta>>()
        for (part in manifest.parts) {
            if (part.id in selectedPartIds) {
                for (e in part.entries) wanted[e.path] = part to e
            }
        }
        if (wanted.isEmpty()) return

        openStream().use { raw ->
            ChunkedAesGcmInputStream(raw, password).use { dec ->
                ZipInputStream(dec).use { zis ->
                    while (true) {
                        checkCancelled()
                        val entry = zis.nextEntry ?: break
                        val target = wanted[entry.name]
                        if (target != null) {
                            val (part, meta) = target
                            val digest = MessageDigest.getInstance("SHA-256")
                            var total = 0L
                            val verifyingStream = object : FilterInputStream(zis) {
                                override fun read(): Int {
                                    val b = super.read()
                                    if (b != -1) {
                                        digest.update(b.toByte())
                                        total++
                                    }
                                    return b
                                }

                                override fun read(b: ByteArray, off: Int, len: Int): Int {
                                    val n = super.read(b, off, len)
                                    if (n > 0) {
                                        digest.update(b, off, n)
                                        total += n
                                    }
                                    return n
                                }

                                override fun close() {
                                    // Do not close ZipInputStream; caller finishes reading this entry.
                                }
                            }
                            onEntry(part, meta, verifyingStream)
                            // Drain remaining bytes if consumer stopped early.
                            val skipBuf = ByteArray(4096)
                            while (verifyingStream.read(skipBuf) > 0) { /* drain */ }
                            val hex = digest.digest().joinToString("") { "%02x".format(it) }
                            if (total != meta.sizeBytes || !hex.equals(meta.sha256, ignoreCase = true)) {
                                throw IOException("SHA-256 mismatch while restoring ${meta.path}")
                            }
                        }
                        zis.closeEntry()
                    }
                }
            }
        }
    }
}
