package com.nexoraonesolution.nexorakit.transfer

import com.nexoraonesolution.nexorakit.backup.BackupCrypto
import com.nexoraonesolution.nexorakit.backup.BackupJson
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

enum class FrameType(val code: Byte) {
    HELLO(1),
    RESUME_ACK(2),
    FILE_HEADER(3),
    FILE_CHUNK(4),
    FILE_DONE(5),
    TRANSFER_DONE(6),
    ERROR(7);

    companion object {
        fun fromCode(code: Byte): FrameType =
            entries.firstOrNull { it.code == code } ?: throw IOException("Unknown frame type: $code")
    }
}

data class TransferFrame(val type: FrameType, val payload: ByteArray) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is TransferFrame) return false
        return type == other.type && payload.contentEquals(other.payload)
    }

    override fun hashCode(): Int = 31 * type.hashCode() + payload.contentHashCode()
}

data class TransferEntrySource(
    val partId: String,
    val entryPath: String,
    val sizeBytes: Long,
    val sha256: String,
    val mimeType: String? = null,
    val openAtOffset: (Long) -> InputStream,
)

data class TransferProgress(
    val currentPart: String,
    val currentItem: String,
    val bytesTransferred: Long,
    val totalBytes: Long,
    val filesDone: Int,
    val totalFiles: Int,
)

/**
 * Encrypted, authenticated, sequence-checked frame channel using AES-256-GCM.
 */
class EncryptedFrameChannel(
    input: InputStream,
    output: OutputStream,
    keyBytes: ByteArray,
    private val sendDirection: Byte,
    private val recvDirection: Byte,
) {
    private val dis = DataInputStream(input)
    private val dos = DataOutputStream(output)
    private val key = SecretKeySpec(keyBytes, "AES")
    private var sendSeq = 0L
    private var recvSeq = 0L

    @Synchronized
    fun send(type: FrameType, payload: ByteArray = ByteArray(0)) {
        val seq = sendSeq++
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(BackupCrypto.GCM_TAG_BITS, nonce(sendDirection, seq)))
        cipher.updateAAD(aad(type.code, seq))
        val ct = cipher.doFinal(payload)
        dos.writeByte(type.code.toInt())
        dos.writeLong(seq)
        dos.writeInt(ct.size)
        dos.write(ct)
        dos.flush()
    }

    fun receive(): TransferFrame {
        val typeCode = dis.readByte()
        val type = FrameType.fromCode(typeCode)
        val seq = dis.readLong()
        val expected = recvSeq++
        if (seq != expected) {
            throw IOException("Out-of-order frame sequence: expected $expected, got $seq")
        }
        val ctLen = dis.readInt()
        if (ctLen < 16 || ctLen > 2 * 1024 * 1024) {
            throw IOException("Invalid frame length: $ctLen")
        }
        val ct = ByteArray(ctLen)
        dis.readFully(ct)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(BackupCrypto.GCM_TAG_BITS, nonce(recvDirection, seq)))
        cipher.updateAAD(aad(typeCode, seq))
        val pt = cipher.doFinal(ct)
        return TransferFrame(type, pt)
    }

    private fun nonce(dir: Byte, seq: Long): ByteArray {
        val n = ByteArray(12)
        n[0] = dir
        for (i in 0 until 8) {
            n[1 + i] = ((seq ushr (56 - i * 8)) and 0xFF).toByte()
        }
        return n
    }

    private fun aad(typeCode: Byte, seq: Long): ByteArray {
        val a = ByteArray(9)
        a[0] = typeCode
        for (i in 0 until 8) {
            a[1 + i] = ((seq ushr (56 - i * 8)) and 0xFF).toByte()
        }
        return a
    }
}

/**
 * Tracks completed entries and partial byte offsets in a staging directory so an
 * interrupted transfer can resume cleanly.
 */
class TransferStagingStore(private val sessionDir: File) {
    private val completedFile = File(sessionDir, "completed.txt")

    init {
        if (!sessionDir.exists()) sessionDir.mkdirs()
    }

    fun completedPaths(): Set<String> {
        if (!completedFile.exists()) return emptySet()
        return completedFile.readLines(Charsets.UTF_8).filter { it.isNotBlank() }.toSet()
    }

    fun partialBytesFor(entryPath: String): Long {
        val f = partFile(entryPath)
        return if (f.exists()) f.length() else 0L
    }

    fun partFile(entryPath: String): File {
        val safe = entryPath.replace("..", "_").replace('\\', '/')
        val f = File(sessionDir, "parts/$safe.part")
        f.parentFile?.let { if (!it.exists()) it.mkdirs() }
        return f
    }

    fun finalFile(entryPath: String): File {
        val safe = entryPath.replace("..", "_").replace('\\', '/')
        val f = File(sessionDir, "done/$safe")
        f.parentFile?.let { if (!it.exists()) it.mkdirs() }
        return f
    }

    fun markCompleted(entryPath: String) {
        val part = partFile(entryPath)
        val dest = finalFile(entryPath)
        if (part.exists()) {
            if (dest.exists()) dest.delete()
            if (!part.renameTo(dest)) {
                part.copyTo(dest, overwrite = true)
                part.delete()
            }
        }
        completedFile.appendText(entryPath + "\n", Charsets.UTF_8)
    }

    fun clear() {
        sessionDir.deleteRecursively()
    }
}

object TransferProtocol {
    const val CHUNK_SIZE = 64 * 1024

    fun sendEntries(
        channel: EncryptedFrameChannel,
        sessionId: String,
        deviceModel: String,
        entries: List<TransferEntrySource>,
        isCancelled: () -> Boolean,
        onProgress: (TransferProgress) -> Unit,
    ) {
        val totalBytes = entries.sumOf { it.sizeBytes }
        val hello = BackupJson.encodeFlatObject(
            mapOf(
                "sessionId" to sessionId,
                "deviceModel" to deviceModel,
                "totalFiles" to entries.size,
                "totalBytes" to totalBytes,
            ),
        )
        channel.send(FrameType.HELLO, hello.toByteArray(Charsets.UTF_8))

        val ackFrame = channel.receive()
        if (ackFrame.type != FrameType.RESUME_ACK) {
            throw IOException("Expected RESUME_ACK, got ${ackFrame.type}")
        }
        val ackMap = BackupJson.decodeFlatObject(ackFrame.payload.toString(Charsets.UTF_8))
        val completedSet = (ackMap["completed"] as? String ?: "")
            .split('\n')
            .filter { it.isNotBlank() }
            .toSet()
        val partialPath = ackMap["partialPath"] as? String ?: ""
        val partialOffset = (ackMap["partialOffset"] as? Number)?.toLong() ?: 0L

        var bytesSent = 0L
        var filesDone = 0
        val buf = ByteArray(CHUNK_SIZE)

        for (entry in entries) {
            if (isCancelled()) throw InterruptedException("Transfer cancelled")
            if (entry.entryPath in completedSet) {
                bytesSent += entry.sizeBytes
                filesDone++
                onProgress(TransferProgress(entry.partId, entry.entryPath, bytesSent, totalBytes, filesDone, entries.size))
                continue
            }

            val resumeOffset = if (entry.entryPath == partialPath && partialOffset in 1 until entry.sizeBytes) {
                partialOffset
            } else {
                0L
            }

            val header = BackupJson.encodeFlatObject(
                mapOf(
                    "partId" to entry.partId,
                    "entryPath" to entry.entryPath,
                    "sizeBytes" to entry.sizeBytes,
                    "sha256" to entry.sha256,
                    "mimeType" to entry.mimeType,
                    "resumeOffset" to resumeOffset,
                ),
            )
            channel.send(FrameType.FILE_HEADER, header.toByteArray(Charsets.UTF_8))
            bytesSent += resumeOffset

            entry.openAtOffset(resumeOffset).use { input ->
                while (true) {
                    if (isCancelled()) throw InterruptedException("Transfer cancelled")
                    val n = input.read(buf)
                    if (n <= 0) break
                    val chunk = if (n == buf.size) buf else buf.copyOf(n)
                    channel.send(FrameType.FILE_CHUNK, chunk)
                    bytesSent += n
                    onProgress(TransferProgress(entry.partId, entry.entryPath, bytesSent, totalBytes, filesDone, entries.size))
                }
            }
            channel.send(FrameType.FILE_DONE)
            filesDone++
            onProgress(TransferProgress(entry.partId, entry.entryPath, bytesSent, totalBytes, filesDone, entries.size))
        }

        channel.send(FrameType.TRANSFER_DONE)
    }

    fun receiveEntries(
        channel: EncryptedFrameChannel,
        expectedSessionId: String,
        staging: TransferStagingStore,
        isCancelled: () -> Boolean,
        onProgress: (TransferProgress) -> Unit,
        onFileVerified: (partId: String, entryPath: String, mimeType: String?, file: File) -> Unit,
    ) {
        val helloFrame = channel.receive()
        if (helloFrame.type != FrameType.HELLO) {
            throw IOException("Expected HELLO, got ${helloFrame.type}")
        }
        val helloMap = BackupJson.decodeFlatObject(helloFrame.payload.toString(Charsets.UTF_8))
        val sessionId = helloMap["sessionId"] as? String ?: ""
        if (sessionId != expectedSessionId) {
            throw IOException("Session ID mismatch")
        }
        val totalFiles = (helloMap["totalFiles"] as? Number)?.toInt() ?: 0
        val totalBytes = (helloMap["totalBytes"] as? Number)?.toLong() ?: 0L

        val completed = staging.completedPaths()
        val partsDir = File(staging.partFile("dummy").parentFile!!.path)
        var partialPath = ""
        var partialOffset = 0L
        val existingPart = partsDir.walkTopDown().firstOrNull { it.isFile && it.name.endsWith(".part") && it.length() > 0 }
        if (existingPart != null) {
            val rel = partsDir.toURI().relativize(existingPart.toURI()).path.removeSuffix(".part")
            if (rel !in completed) {
                partialPath = rel
                partialOffset = existingPart.length()
            }
        }

        val ackJson = BackupJson.encodeFlatObject(
            mapOf(
                "completed" to completed.joinToString("\n"),
                "partialPath" to partialPath,
                "partialOffset" to partialOffset,
            ),
        )
        channel.send(FrameType.RESUME_ACK, ackJson.toByteArray(Charsets.UTF_8))

        var bytesReceived = 0L
        var filesDone = completed.size

        while (true) {
            if (isCancelled()) throw InterruptedException("Transfer cancelled")
            val frame = channel.receive()
            when (frame.type) {
                FrameType.TRANSFER_DONE -> return
                FrameType.FILE_HEADER -> {
                    val hdr = BackupJson.decodeFlatObject(frame.payload.toString(Charsets.UTF_8))
                    val partId = hdr["partId"] as? String ?: ""
                    val entryPath = hdr["entryPath"] as? String ?: throw IOException("Missing entryPath")
                    val sizeBytes = (hdr["sizeBytes"] as? Number)?.toLong() ?: 0L
                    val expectedSha = hdr["sha256"] as? String ?: ""
                    val mimeType = hdr["mimeType"] as? String
                    val resumeOffset = (hdr["resumeOffset"] as? Number)?.toLong() ?: 0L

                    val partFile = staging.partFile(entryPath)
                    if (resumeOffset == 0L && partFile.exists()) {
                        partFile.delete()
                    }
                    bytesReceived += resumeOffset

                    FileOutputStream(partFile, resumeOffset > 0L).use { fos ->
                        while (true) {
                            if (isCancelled()) throw InterruptedException("Transfer cancelled")
                            val next = channel.receive()
                            if (next.type == FrameType.FILE_CHUNK) {
                                fos.write(next.payload)
                                bytesReceived += next.payload.size
                                onProgress(TransferProgress(partId, entryPath, bytesReceived, totalBytes, filesDone, totalFiles))
                            } else if (next.type == FrameType.FILE_DONE) {
                                break
                            } else {
                                throw IOException("Unexpected frame ${next.type} during file transfer")
                            }
                        }
                    }

                    // Verify full file size and SHA-256 (including any resumed prefix).
                    if (partFile.length() != sizeBytes) {
                        throw IOException("Size mismatch for $entryPath: expected $sizeBytes, got ${partFile.length()}")
                    }
                    val actualSha = fileSha256(partFile)
                    if (!actualSha.equals(expectedSha, ignoreCase = true)) {
                        partFile.delete()
                        throw IOException("SHA-256 mismatch for $entryPath")
                    }

                    staging.markCompleted(entryPath)
                    val verifiedFile = staging.finalFile(entryPath)
                    onFileVerified(partId, entryPath, mimeType, verifiedFile)
                    filesDone++
                    onProgress(TransferProgress(partId, entryPath, bytesReceived, totalBytes, filesDone, totalFiles))
                }
                else -> throw IOException("Unexpected frame: ${frame.type}")
            }
        }
    }

    fun fileSha256(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(32 * 1024)
        FileInputStream(file).use { fis ->
            while (true) {
                val n = fis.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }
}
