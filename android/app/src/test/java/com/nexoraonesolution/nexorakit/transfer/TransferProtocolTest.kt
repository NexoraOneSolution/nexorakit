package com.nexoraonesolution.nexorakit.transfer

import com.nexoraonesolution.nexorakit.backup.BackupCrypto
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.file.Files
import java.util.concurrent.Executors

class TransferProtocolTest {

    @Test
    fun pairingEncodeDecodeAndQrMatrixRoundTrip() {
        val key = TransferPairing.generateSessionKey()
        val info = PairingInfo("192.168.1.42", 45678, key, "sess1234", "Pixel 9")
        val uri = TransferPairing.encode(info)
        val decoded = TransferPairing.decode(uri)
        assertEquals(info, decoded)

        val qr = TransferPairing.generateQrMatrix(uri, size = 48)
        assertTrue(qr.size >= 48)
        assertEquals(qr.size * qr.size, qr.bits.size)
        assertTrue(qr.bits.any { it })
    }

    @Test
    fun encryptedSocketTransferAndResumeAfterPartialFailure() {
        val tempRoot = Files.createTempDirectory("nk-transfer-test").toFile()
        try {
            val stagingDir = File(tempRoot, "staging")
            val staging = TransferStagingStore(stagingDir)

            val file1Bytes = "Hello contact vCard".toByteArray(Charsets.UTF_8)
            val file2Bytes = ByteArray(140 * 1024) { (it % 199).toByte() }

            // Pre-populate staging as if file1 completed and file2 was interrupted at 64 KB.
            val f1 = staging.partFile("contacts/contacts.vcf")
            f1.writeBytes(file1Bytes)
            staging.markCompleted("contacts/contacts.vcf")
            val f2Part = staging.partFile("videos/clip.mp4")
            f2Part.writeBytes(file2Bytes.copyOfRange(0, 64 * 1024))

            val key = TransferPairing.generateSessionKey()
            val sessionId = "sess-resume-1"
            val entries = listOf(
                TransferEntrySource(
                    partId = "contacts",
                    entryPath = "contacts/contacts.vcf",
                    sizeBytes = file1Bytes.size.toLong(),
                    sha256 = BackupCrypto.sha256Hex(file1Bytes),
                    openAtOffset = { off ->
                        ByteArrayInputStream(file1Bytes).apply { skip(off) }
                    },
                ),
                TransferEntrySource(
                    partId = "videos",
                    entryPath = "videos/clip.mp4",
                    sizeBytes = file2Bytes.size.toLong(),
                    sha256 = BackupCrypto.sha256Hex(file2Bytes),
                    openAtOffset = { off ->
                        ByteArrayInputStream(file2Bytes).apply { skip(off) }
                    },
                ),
            )

            val verifiedFiles = linkedMapOf<String, ByteArray>()
            val server = ServerSocket(0, 1, InetAddress.getLoopbackAddress())
            val pool = Executors.newSingleThreadExecutor()
            val serverFuture = pool.submit {
                server.accept().use { sock ->
                    val ch = EncryptedFrameChannel(sock.getInputStream(), sock.getOutputStream(), key, sendDirection = 2, recvDirection = 1)
                    TransferProtocol.receiveEntries(
                        channel = ch,
                        expectedSessionId = sessionId,
                        staging = staging,
                        isCancelled = { false },
                        onProgress = {},
                        onFileVerified = { _, path, _, file ->
                            verifiedFiles[path] = file.readBytes()
                        },
                    )
                }
            }

            Socket(InetAddress.getLoopbackAddress(), server.localPort).use { sock ->
                val ch = EncryptedFrameChannel(sock.getInputStream(), sock.getOutputStream(), key, sendDirection = 1, recvDirection = 2)
                TransferProtocol.sendEntries(
                    channel = ch,
                    sessionId = sessionId,
                    deviceModel = "OldPhone",
                    entries = entries,
                    isCancelled = { false },
                    onProgress = {},
                )
            }

            serverFuture.get()
            server.close()
            pool.shutdown()

            // file1 was skipped via RESUME_ACK; file2 resumed from 64 KB and verified full SHA-256.
            assertTrue(!verifiedFiles.containsKey("contacts/contacts.vcf"))
            assertArrayEquals(file2Bytes, verifiedFiles["videos/clip.mp4"])
        } finally {
            tempRoot.deleteRecursively()
        }
    }

    @Test
    fun wrongKeyIsRejectedByReceiver() {
        val tempRoot = Files.createTempDirectory("nk-transfer-wrongkey").toFile()
        try {
            val staging = TransferStagingStore(File(tempRoot, "staging"))
            val serverKey = TransferPairing.generateSessionKey()
            val wrongKey = TransferPairing.generateSessionKey()
            val server = ServerSocket(0, 1, InetAddress.getLoopbackAddress())
            val pool = Executors.newSingleThreadExecutor()
            val serverFuture = pool.submit<Throwable?> {
                try {
                    server.accept().use { sock ->
                        val ch = EncryptedFrameChannel(sock.getInputStream(), sock.getOutputStream(), serverKey, sendDirection = 2, recvDirection = 1)
                        TransferProtocol.receiveEntries(ch, "s1", staging, { false }, {}, { _, _, _, _ -> })
                    }
                    null
                } catch (t: Throwable) {
                    t
                }
            }

            try {
                Socket(InetAddress.getLoopbackAddress(), server.localPort).use { sock ->
                    val ch = EncryptedFrameChannel(sock.getInputStream(), sock.getOutputStream(), wrongKey, sendDirection = 1, recvDirection = 2)
                    TransferProtocol.sendEntries(ch, "s1", "Old", emptyList(), { false }, {})
                }
            } catch (_: Exception) {
                // Expected when server closes after auth failure
            }

            val err = serverFuture.get()
            server.close()
            pool.shutdown()
            if (err == null) fail("Expected receiver to reject wrong session key")
        } finally {
            tempRoot.deleteRecursively()
        }
    }
}
