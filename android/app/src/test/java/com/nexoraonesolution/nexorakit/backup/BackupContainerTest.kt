package com.nexoraonesolution.nexorakit.backup

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import javax.crypto.AEADBadTagException

class BackupContainerTest {

    // Use a lower iteration count in unit tests only for fast execution; format uses 600_000 by default.
    private val testIterations = 100_000

    @Test
    fun roundTripMultiChunkStreamingAndSelectiveRestore() {
        val out = ByteArrayOutputStream()
        val pw = "correct-horse-battery-staple".toCharArray()
        // 150 KB payload spans 3 AES-GCM chunks (64 KB each) to test multi-chunk nonce/AAD sequencing.
        val largeVideoBytes = ByteArray(150 * 1024) { (it % 251).toByte() }
        val contactText = BackupSerializers.toVCard(
            ContactRecord("Asha Patel", listOf("+919876543210"), listOf("asha@example.com")),
        )

        BackupContainerWriter(
            out = out,
            password = pw,
            deviceModel = "Pixel Test",
            androidVersion = "14",
            createdAtIso = "2026-12-06T10:00:00Z",
            iterations = testIterations,
        ).use { writer ->
            writer.writeStreamEntry(
                part = BackupPartId.VIDEOS,
                entryPath = "videos/clip.mp4",
                input = ByteArrayInputStream(largeVideoBytes),
                mimeType = "video/mp4",
            )
            writer.writeEntry(BackupPartId.CONTACTS, "contacts/contacts.vcf", "text/vcard") { s ->
                s.write(contactText.toByteArray(Charsets.UTF_8))
            }
        }

        val containerBytes = out.toByteArray()
        val manifest = BackupContainerReader.inspectAndVerify(
            openStream = { ByteArrayInputStream(containerBytes) },
            password = pw,
        )

        assertEquals(2, manifest.parts.size)
        assertEquals("videos", manifest.parts[0].id)
        assertEquals(largeVideoBytes.size.toLong(), manifest.parts[0].totalBytes)

        var restoredVideo: ByteArray? = null
        var restoredContactsCount = 0
        BackupContainerReader.streamEntries(
            openStream = { ByteArrayInputStream(containerBytes) },
            password = pw,
            manifest = manifest,
            selectedPartIds = setOf(BackupPartId.VIDEOS.id),
        ) { part, _, stream ->
            if (part.id == BackupPartId.VIDEOS.id) {
                restoredVideo = stream.readBytes()
            } else if (part.id == BackupPartId.CONTACTS.id) {
                restoredContactsCount++
            }
        }

        assertArrayEquals(largeVideoBytes, restoredVideo)
        assertEquals(0, restoredContactsCount)
    }

    @Test
    fun wrongPasswordIsRejected() {
        val bytes = createSampleContainer("secret-pass-1".toCharArray())
        try {
            BackupContainerReader.inspectAndVerify(
                openStream = { ByteArrayInputStream(bytes) },
                password = "wrong-password".toCharArray(),
            )
            fail("Expected AEADBadTagException for wrong password")
        } catch (expected: AEADBadTagException) {
            assertTrue(true)
        }
    }

    @Test
    fun tamperedFileIsRejected() {
        val bytes = createSampleContainer("secret-pass-2".toCharArray())
        val tampered = bytes.copyOf()
        // Flip a byte near the end inside the encrypted payload / tag.
        val idx = tampered.size - 10
        tampered[idx] = (tampered[idx].toInt() xor 0x55).toByte()

        try {
            BackupContainerReader.inspectAndVerify(
                openStream = { ByteArrayInputStream(tampered) },
                password = "secret-pass-2".toCharArray(),
            )
            fail("Expected exception for tampered file")
        } catch (expected: Exception) {
            assertTrue(expected is AEADBadTagException || expected is java.io.IOException)
        }
    }

    @Test
    fun truncatedFileIsRejected() {
        val bytes = createSampleContainer("secret-pass-3".toCharArray())
        val truncated = bytes.copyOf(bytes.size - 20)

        try {
            BackupContainerReader.inspectAndVerify(
                openStream = { ByteArrayInputStream(truncated) },
                password = "secret-pass-3".toCharArray(),
            )
            fail("Expected exception for truncated file")
        } catch (expected: Exception) {
            assertTrue(expected is java.io.IOException)
        }
    }

    @Test
    fun serializersRoundTripContactsCalendarsSmsAndCalls() {
        val vcard = BackupSerializers.toVCard(ContactRecord("Ravi, Jr.", listOf("12345"), listOf("r@e.com")))
        val contacts = BackupSerializers.parseVCards(vcard)
        assertEquals(1, contacts.size)
        assertEquals("Ravi, Jr.", contacts[0].displayName)
        assertEquals(listOf("12345"), contacts[0].phones)

        val ics = BackupSerializers.toICalendar(
            listOf(CalendarEventRecord("u1", "Standup", "Daily sync", "Room A", 1000L, 2000L, false)),
        )
        val events = BackupSerializers.parseICalendar(ics)
        assertEquals(1, events.size)
        assertEquals("Standup", events[0].title)
        assertEquals(1000L, events[0].startMillis)

        val sms = SmsRecord("+1555", "Hello\n\"world\"", 123456L, 1, 1)
        assertEquals(sms, BackupSerializers.smsFromJsonLine(BackupSerializers.smsToJsonLine(sms)))

        val call = CallLogRecord("+1555", 999L, 42L, 2, "Alex")
        assertEquals(call, BackupSerializers.callLogFromJsonLine(BackupSerializers.callLogToJsonLine(call)))
    }

    private fun createSampleContainer(password: CharArray): ByteArray {
        val out = ByteArrayOutputStream()
        BackupContainerWriter(
            out = out,
            password = password,
            deviceModel = "TestPhone",
            androidVersion = "15",
            createdAtIso = "2026-12-06T10:00:00Z",
            iterations = testIterations,
        ).use { writer ->
            writer.writeEntry(BackupPartId.APP_LIST, "apps/apps.jsonl", "application/x-ndjson") { s ->
                s.write("{\"packageName\":\"com.example\"}\n".toByteArray(Charsets.UTF_8))
            }
        }
        return out.toByteArray()
    }
}
