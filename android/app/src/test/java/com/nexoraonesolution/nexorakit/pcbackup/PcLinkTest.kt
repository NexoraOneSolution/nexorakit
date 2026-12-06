package com.nexoraonesolution.nexorakit.pcbackup

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream

class PcLinkTest {
    private val key = ByteArray(32) { it.toByte() }

    @Test
    fun parsesPcQrLinkAndRejectsOthers() {
        val t = PcLinkCodec.parse("nxkpc://pair?v=1&h=192.168.1.20,127.0.0.1&p=50123&k=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8&n=Office%20PC")!!
        assertEquals(listOf("192.168.1.20", "127.0.0.1"), t.hosts)
        assertEquals(50123, t.port)
        assertArrayEquals(key, t.key)
        assertEquals("Office PC", t.pcName)
        assertEquals(t, PcLinkCodec.parse(PcLinkCodec.format(t)))

        assertNull(PcLinkCodec.parse("https://example.com/?v=1&h=1.2.3.4&p=1&k=AAEC"))
        assertNull(PcLinkCodec.parse("nxkpc://pair?v=1&h=1.2.3.4&p=99999&k=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"))
        assertNull(PcLinkCodec.parse("nxkpc://pair?v=1&h=1.2.3.4&p=80&k=AAEC")) // key too short
        assertNull(PcLinkCodec.parse("nxkpc://pair?v=2&h=1.2.3.4&p=80&k=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"))
        assertNull(PcLinkCodec.parse("nxkpc://pair?v=1&h=evil host/;rm&p=80&k=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"))
        assertTrue(PcLinkCodec.parse("nxkpc://pair?v=1&h=127.0.0.1&p=80&k=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8")!!.viaCable)
    }

    @Test
    fun signatureMatchesTheSharedTestVector() {
        // Same vector is checked by the PC side (app/src-tauri/src/phone_backup.rs).
        assertEquals(
            "498e3fd8e4dbe2773c157f5584b4bf3477a0cb45803f4864dbf95101074b69f8",
            PcAuth.sign(key, "PUT", "/v1/backup?device=Pixel%208&mode=new&stamp=20261206-120000", 1_765_000_000L),
        )
    }

    @Test
    fun chunkedStreamOnlyEndsOnFinish() {
        val sink = ByteArrayOutputStream()
        val c = ChunkedOutput(sink)
        c.write(byteArrayOf(1, 2, 3))
        c.close() // the backup engine closes its stream even when it fails
        assertArrayEquals(byteArrayOf(0, 0, 0, 3, 1, 2, 3), sink.toByteArray())
        c.finish()
        assertArrayEquals(byteArrayOf(0, 0, 0, 3, 1, 2, 3, 0, 0, 0, 0), sink.toByteArray())
    }

    @Test
    fun deviceFolderIsSafe() {
        assertEquals("Samsung SM-S918B", PcBackupNames.deviceFolder("Samsung SM-S918B"))
        assertEquals("a_b_c", PcBackupNames.deviceFolder("""a/b\c"""))
        assertEquals("Phone", PcBackupNames.deviceFolder("  "))
        assertEquals("Phone", PcBackupNames.deviceFolder(".."))
        assertEquals("_CON", PcBackupNames.deviceFolder("con".uppercase()))
        assertEquals("_nul.txt", PcBackupNames.deviceFolder("nul.txt"))
        assertEquals("Galaxy _", PcBackupNames.deviceFolder("Galaxy é."))
    }

    @Test
    fun outsideLinksMustBeCableOnly() {
        val k = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
        assertTrue(PcLinkInbox.isCableOnly(PcLinkCodec.parse("nxkpc://pair?v=1&h=127.0.0.1&p=80&k=$k")!!))
        assertTrue(!PcLinkInbox.isCableOnly(PcLinkCodec.parse("nxkpc://pair?v=1&h=127.0.0.1,10.0.0.9&p=80&k=$k")!!))
    }
}
