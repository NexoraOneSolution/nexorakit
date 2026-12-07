package com.nexoraonesolution.nexorakit.pcbackup

import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.Base64
import java.util.Locale
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/** The PC did not answer at any address in the link: the link is stale or the network keeps the two apart. */
class PcUnreachableException(message: String, cause: Throwable?) : IOException(message, cause)

/**
 * A NexoraOne Kit PC that is ready to receive phone backups. It arrives as an `nxkpc://` link,
 * either from the QR code on the PC screen (Wi-Fi) or from the PC itself over a USB cable (adb).
 * The key never leaves those two channels; every request is signed with it.
 */
data class PcTarget(val hosts: List<String>, val port: Int, val key: ByteArray, val pcName: String) {
    override fun equals(other: Any?) = other is PcTarget && hosts == other.hosts && port == other.port &&
        key.contentEquals(other.key) && pcName == other.pcName
    override fun hashCode() = (hosts.hashCode() * 31 + port) * 31 + key.contentHashCode()
    val viaCable: Boolean get() = hosts.firstOrNull() == "127.0.0.1"
}

data class PcBackupFile(val name: String, val sizeBytes: Long, val modifiedEpochSeconds: Long)

enum class PcSaveMode(val wire: String) { NEW("new"), REPLACE("replace") }

object PcLinkCodec {
    const val SCHEME = "nxkpc"
    private val HOST = Regex("""^[0-9A-Za-z.:\-\[\]]{1,64}$""")

    /** Parses `nxkpc://pair?v=1&h=192.168.1.5,127.0.0.1&p=50123&k=<base64url>&n=<pc name>`. */
    fun parse(raw: String): PcTarget? {
        val text = raw.trim()
        if (!text.startsWith("$SCHEME://", ignoreCase = true)) return null
        val query = text.substringAfter('?', "")
        if (query.isEmpty()) return null
        val params = query.split('&').mapNotNull { part ->
            val k = part.substringBefore('=', "")
            if (k.isEmpty()) null else k to URLDecoder.decode(part.substringAfter('=', ""), "UTF-8")
        }.toMap()
        if (params["v"] != "1") return null
        val hosts = params["h"].orEmpty().split(',').map { it.trim() }.filter { it.isNotEmpty() && HOST.matches(it) }
        val port = params["p"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
        val key = runCatching { Base64.getUrlDecoder().decode(params["k"].orEmpty()) }.getOrNull() ?: return null
        if (hosts.isEmpty() || key.size != 32) return null
        val name = params["n"].orEmpty().take(64).ifBlank { "PC" }
        return PcTarget(hosts, port, key, name)
    }

    fun format(t: PcTarget): String =
        "$SCHEME://pair?v=1&h=${enc(t.hosts.joinToString(","))}&p=${t.port}" +
            "&k=${Base64.getUrlEncoder().withoutPadding().encodeToString(t.key)}&n=${enc(t.pcName)}"

    fun enc(s: String): String = URLEncoder.encode(s, "UTF-8").replace("+", "%20")
}

object PcAuth {
    /** HMAC-SHA256 over "METHOD\npath?query\nunix-seconds", hex. The PC checks it and the time. */
    fun sign(key: ByteArray, method: String, pathAndQuery: String, unixSeconds: Long): String {
        val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(key, "HmacSHA256")) }
        return mac.doFinal("$method\n$pathAndQuery\n$unixSeconds".toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
    }
}

object PcBackupNames {
    /** The folder name the PC files this phone's backups under. Same rule as the PC side. */
    private val RESERVED = Regex("""^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$""", RegexOption.IGNORE_CASE)

    fun deviceFolder(model: String): String {
        val clean = model.map { if (it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it in " ._-") it else '_' }
            .joinToString("").trim { it == ' ' || it == '.' }.take(60).trim { it == ' ' || it == '.' }
        return when {
            clean.isEmpty() -> "Phone"
            RESERVED.matches(clean.substringBefore('.')) -> "_$clean"
            else -> clean
        }
    }
}

/**
 * Talks to one PC. All calls block; run them on Dispatchers.IO.
 *
 * Wire format (one request per connection, plain TCP; the backup itself is already encrypted with
 * the user's password, and every request is signed with the key from the QR code):
 *   request:  NXK1 <METHOD> <path?query> <unix-seconds> <hmac-hex>\n
 *   upload:   then chunks of [4-byte big-endian length][bytes], ending with a 0 length
 *   reply:    OK <json>\n   or   ERR <message>\n
 *   download: OK {"size":N}\n then N bytes
 */
class PcLink(
    private val target: PcTarget,
    private val clock: () -> Long = { System.currentTimeMillis() / 1000 },
    /** Ties a socket to the phone's Wi-Fi before connecting, so a VPN cannot reroute the PC's local address. */
    private val bindToLan: (Socket) -> Unit = {},
) {
    private var host: String? = null

    /** Finds the first address that answers (cable first, then Wi-Fi). Returns the PC's name and this phone's backups there. */
    fun connect(device: String): Pair<String, List<PcBackupFile>> {
        var last: Exception? = null
        for (h in target.hosts) {
            try {
                host = h
                return hello(device)
            } catch (e: Exception) {
                host = null
                last = e
            }
        }
        throw PcUnreachableException(
            if (target.viaCable) {
                "Could not reach ${target.pcName} over the USB cable. Keep the cable plugged in, then press " +
                    "Connect by USB cable on the PC again."
            } else {
                "Could not reach ${target.pcName}. On the PC open Backup › Back up a phone to this PC and press " +
                    "Connect a phone (it stops after 30 minutes without a phone), then scan the new QR code. " +
                    "Both must be on the same Wi-Fi; if it still fails, the router may keep devices apart " +
                    "(guest Wi-Fi or AP isolation), so use a USB cable instead."
            },
            last,
        )
    }

    fun hello(device: String): Pair<String, List<PcBackupFile>> {
        val json = call("GET", "/v1/hello?device=${PcLinkCodec.enc(device)}") { _, input -> readReply(input) }
        val arr = json.optJSONArray("backups")
        val files = (0 until (arr?.length() ?: 0)).map { i ->
            val o = arr!!.getJSONObject(i)
            PcBackupFile(o.optString("name"), o.optLong("size"), o.optLong("modified"))
        }.sortedByDescending { it.modifiedEpochSeconds }
        return json.optString("pc", target.pcName) to files
    }

    /** Streams a backup to the PC. [write] produces the encrypted .nkbackup bytes. Returns the saved file name. */
    fun upload(
        device: String,
        mode: PcSaveMode,
        replaceName: String?,
        stamp: String,
        onBytes: (Long) -> Unit,
        write: (OutputStream) -> Unit,
    ): String {
        val q = buildString {
            append("/v1/backup?device=").append(PcLinkCodec.enc(device))
            append("&mode=").append(mode.wire)
            append("&stamp=").append(PcLinkCodec.enc(stamp))
            if (mode == PcSaveMode.REPLACE && replaceName != null) append("&replace=").append(PcLinkCodec.enc(replaceName))
        }
        return call("PUT", q, readTimeoutMs = 600_000) { out, input ->
            val chunked = ChunkedOutput(out) { onBytes(it) }
            // Only a backup that finished without error gets the end marker. If the engine fails or
            // is cancelled, the connection just closes and the PC throws the partial file away.
            write(chunked)
            chunked.finish()
            readReply(input).optString("saved")
        }
    }

    fun download(device: String, name: String, dest: File, onBytes: (Long, Long) -> Unit) {
        call("GET", "/v1/file?device=${PcLinkCodec.enc(device)}&name=${PcLinkCodec.enc(name)}") { _, input ->
            val total = readReply(input).optLong("size", -1L)
            if (total < 0) throw IOException("The PC did not say how big the backup is.")
            var done = 0L
            FileOutputStream(dest).use { out ->
                val buf = ByteArray(64 * 1024)
                while (done < total) {
                    val n = input.read(buf, 0, minOf(buf.size.toLong(), total - done).toInt())
                    if (n < 0) throw IOException("The download from the PC was cut off.")
                    out.write(buf, 0, n)
                    done += n
                    onBytes(done, total)
                }
            }
        }
    }

    private fun <T> call(
        method: String,
        pathAndQuery: String,
        readTimeoutMs: Int = 30_000,
        body: (OutputStream, java.io.InputStream) -> T,
    ): T {
        val h = host ?: throw IllegalStateException("Not connected")
        val now = clock()
        Socket().use { socket ->
            if (h != "127.0.0.1") bindToLan(socket)
            socket.connect(InetSocketAddress(h, target.port), 5_000)
            socket.soTimeout = readTimeoutMs
            val out = java.io.BufferedOutputStream(socket.getOutputStream(), 64 * 1024)
            val input = java.io.BufferedInputStream(socket.getInputStream(), 64 * 1024)
            val line = "NXK1 $method $pathAndQuery $now ${PcAuth.sign(target.key, method, pathAndQuery, now)}\n"
            out.write(line.toByteArray(Charsets.UTF_8))
            out.flush()
            return body(out, input)
        }
    }

    private fun readReply(input: java.io.InputStream): JSONObject {
        val line = readLine(input)
        return when {
            line.startsWith("OK ") -> JSONObject(line.removePrefix("OK "))
            line.startsWith("ERR ") -> {
                val msg = line.removePrefix("ERR ")
                throw IOException(
                    if (msg.startsWith("auth")) "The PC did not accept this phone. Scan the QR code on the PC again (it changes each time)."
                    else msg,
                )
            }
            else -> throw IOException("Unexpected answer from the PC.")
        }
    }

    private fun readLine(input: java.io.InputStream): String {
        val bytes = java.io.ByteArrayOutputStream()
        while (true) {
            val b = input.read()
            if (b < 0) throw IOException("The PC closed the connection.")
            if (b == '\n'.code) break
            if (bytes.size() > 64 * 1024) throw IOException("Answer from the PC is too long.")
            bytes.write(b)
        }
        return bytes.toString("UTF-8")
    }

    companion object {
        fun stampNow(): String = java.text.SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(java.util.Date())
    }
}

/**
 * Frames a stream as [4-byte length][bytes] chunks. close() only flushes; [finish] writes the
 * 0-length end marker, so an interrupted backup can never look complete to the PC.
 */
class ChunkedOutput(private val out: OutputStream, private val onBytes: (Long) -> Unit = {}) : OutputStream() {
    private val buf = ByteArray(64 * 1024)
    private var used = 0
    private var total = 0L
    private var closed = false

    override fun write(b: Int) {
        if (used == buf.size) flushChunk()
        buf[used++] = b.toByte()
    }

    override fun write(b: ByteArray, off: Int, len: Int) {
        var o = off
        var left = len
        while (left > 0) {
            if (used == buf.size) flushChunk()
            val n = minOf(left, buf.size - used)
            System.arraycopy(b, o, buf, used, n)
            used += n
            o += n
            left -= n
        }
    }

    override fun flush() {
        flushChunk()
        out.flush()
    }

    override fun close() {
        if (closed) return
        flush()
    }

    fun finish() {
        if (closed) return
        flushChunk()
        out.write(byteArrayOf(0, 0, 0, 0))
        out.flush()
        closed = true
    }

    private fun flushChunk() {
        if (used == 0) return
        out.write(byteArrayOf((used ushr 24).toByte(), (used ushr 16).toByte(), (used ushr 8).toByte(), used.toByte()))
        out.write(buf, 0, used)
        total += used
        used = 0
        onBytes(total)
    }
}
