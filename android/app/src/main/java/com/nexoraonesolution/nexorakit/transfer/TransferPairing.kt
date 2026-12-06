package com.nexoraonesolution.nexorakit.transfer

import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.nexoraonesolution.nexorakit.backup.BackupCrypto
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.Base64

data class PairingInfo(
    val host: String,
    val port: Int,
    val keyBytes: ByteArray,
    val sessionId: String,
    val deviceName: String,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is PairingInfo) return false
        return host == other.host &&
            port == other.port &&
            keyBytes.contentEquals(other.keyBytes) &&
            sessionId == other.sessionId &&
            deviceName == other.deviceName
    }

    override fun hashCode(): Int {
        var result = host.hashCode()
        result = 31 * result + port
        result = 31 * result + keyBytes.contentHashCode()
        result = 31 * result + sessionId.hashCode()
        result = 31 * result + deviceName.hashCode()
        return result
    }
}

data class QrMatrix(val size: Int, val bits: BooleanArray) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is QrMatrix) return false
        return size == other.size && bits.contentEquals(other.bits)
    }

    override fun hashCode(): Int = 31 * size + bits.contentHashCode()
}

object TransferPairing {
    private const val SCHEME = "nexorakit://transfer"

    fun generateSessionKey(): ByteArray = BackupCrypto.randomBytes(32)

    fun generateSessionId(): String =
        BackupCrypto.randomBytes(8).joinToString("") { "%02x".format(it) }

    fun encode(info: PairingInfo): String {
        require(info.host.isNotBlank()) { "Host must not be blank" }
        require(info.port in 1..65535) { "Port must be 1..65535" }
        require(info.keyBytes.size == 32) { "Session key must be 32 bytes" }
        require(info.sessionId.isNotBlank()) { "Session ID must not be blank" }

        val keyB64 = Base64.getUrlEncoder().withoutPadding().encodeToString(info.keyBytes)
        val enc = { s: String -> URLEncoder.encode(s, "UTF-8") }
        return "$SCHEME?v=1&host=${enc(info.host)}&port=${info.port}&key=${enc(keyB64)}&session=${enc(info.sessionId)}&name=${enc(info.deviceName)}"
    }

    fun decode(raw: String): PairingInfo {
        val trimmed = raw.trim()
        require(trimmed.startsWith("$SCHEME?")) { "Not a NexoraOne Kit transfer QR code" }
        val query = trimmed.substringAfter('?')
        val params = linkedMapOf<String, String>()
        for (pair in query.split('&')) {
            val eq = pair.indexOf('=')
            if (eq > 0) {
                val k = URLDecoder.decode(pair.substring(0, eq), "UTF-8")
                val v = URLDecoder.decode(pair.substring(eq + 1), "UTF-8")
                params[k] = v
            }
        }
        val version = params["v"]?.toIntOrNull()
        require(version == 1) { "Unsupported transfer QR version: ${params["v"]}" }
        val host = params["host"]?.takeIf { it.isNotBlank() } ?: throw IllegalArgumentException("Missing host")
        val port = params["port"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: throw IllegalArgumentException("Invalid port")
        val keyRaw = params["key"] ?: throw IllegalArgumentException("Missing key")
        val keyBytes = Base64.getUrlDecoder().decode(keyRaw)
        require(keyBytes.size == 32) { "Invalid session key length" }
        val session = params["session"]?.takeIf { it.isNotBlank() } ?: throw IllegalArgumentException("Missing session")
        val name = params["name"] ?: "Phone"
        return PairingInfo(host, port, keyBytes, session, name)
    }

    fun generateQrMatrix(payload: String, size: Int = 64): QrMatrix {
        val hints = mapOf(EncodeHintType.MARGIN to 1)
        val matrix = QRCodeWriter().encode(payload, BarcodeFormat.QR_CODE, size, size, hints)
        val w = matrix.width
        val h = matrix.height
        val bits = BooleanArray(w * h)
        for (y in 0 until h) {
            for (x in 0 until w) {
                bits[y * w + x] = matrix.get(x, y)
            }
        }
        return QrMatrix(w, bits)
    }
}
