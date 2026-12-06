package com.nexoraonesolution.nexorakit.transfer

import android.content.ContentUris
import android.content.Context
import android.content.pm.ApplicationInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import com.nexoraonesolution.nexorakit.backup.BackupAndroidEngine
import com.nexoraonesolution.nexorakit.backup.BackupCrypto
import com.nexoraonesolution.nexorakit.backup.BackupEntryMeta
import com.nexoraonesolution.nexorakit.backup.BackupPartId
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.security.MessageDigest
import java.util.concurrent.CancellationException

data class TransferReceiveResult(
    val filesReceived: Int,
    val bytesReceived: Long,
)

object TransferAndroidEngine {

    fun getLocalWifiIpAddress(context: Context): String? {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        if (cm != null) {
            val active = cm.activeNetwork
            val caps = cm.getNetworkCapabilities(active)
            if (caps != null && (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))) {
                val lp = cm.getLinkProperties(active)
                val addr = lp?.linkAddresses?.firstOrNull { it.address is Inet4Address && !it.address.isLoopbackAddress }?.address?.hostAddress
                if (addr != null) return addr
            }
        }
        return try {
            NetworkInterface.getNetworkInterfaces()?.toList()
                ?.filter { it.isUp && !it.isLoopback }
                ?.flatMap { it.inetAddresses.toList() }
                ?.firstOrNull { it is Inet4Address && !it.isLoopbackAddress && it.isSiteLocalAddress }
                ?.hostAddress
        } catch (_: Exception) {
            null
        }
    }

    fun runReceiver(
        context: Context,
        sessionId: String = TransferPairing.generateSessionId(),
        keyBytes: ByteArray = TransferPairing.generateSessionKey(),
        isCancelled: () -> Boolean,
        onListening: (PairingInfo, String) -> Unit,
        onProgress: (TransferProgress) -> Unit,
    ): TransferReceiveResult {
        val ip = getLocalWifiIpAddress(context)
            ?: throw IllegalStateException("Connect both phones to the same Wi-Fi network first.")

        val staging = TransferStagingStore(File(context.cacheDir, "transfer/$sessionId"))
        var filesCount = 0
        var bytesCount = 0L

        ServerSocket(0).use { server ->
            server.soTimeout = 1000
            val info = PairingInfo(
                host = ip,
                port = server.localPort,
                keyBytes = keyBytes,
                sessionId = sessionId,
                deviceName = "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
            )
            onListening(info, TransferPairing.encode(info))

            var accepted: Socket? = null
            while (accepted == null) {
                if (isCancelled()) throw CancellationException("Transfer cancelled")
                try {
                    accepted = server.accept()
                } catch (_: java.net.SocketTimeoutException) {
                    // Poll cancellation flag
                }
            }

            accepted.use { sock ->
                val channel = EncryptedFrameChannel(
                    sock.getInputStream(),
                    sock.getOutputStream(),
                    keyBytes,
                    sendDirection = 2,
                    recvDirection = 1,
                )
                TransferProtocol.receiveEntries(
                    channel = channel,
                    expectedSessionId = sessionId,
                    staging = staging,
                    isCancelled = isCancelled,
                    onProgress = onProgress,
                    onFileVerified = { partId, entryPath, mimeType, file ->
                        val part = BackupPartId.fromId(partId)
                        if (part != null) {
                            val meta = BackupEntryMeta(entryPath, file.length(), "", mimeType)
                            FileInputStream(file).use { fis ->
                                BackupAndroidEngine.restoreVerifiedStream(context, part, meta, fis) {
                                    if (isCancelled()) throw CancellationException("Cancelled")
                                }
                            }
                        }
                        filesCount++
                        bytesCount += file.length()
                    },
                )
            }
        }
        staging.clear()
        return TransferReceiveResult(filesCount, bytesCount)
    }

    fun runSender(
        context: Context,
        pairing: PairingInfo,
        parts: Set<BackupPartId>,
        documentTreeUris: List<Uri>,
        isCancelled: () -> Boolean,
        onProgress: (TransferProgress) -> Unit,
    ): Int {
        val entries = collectTransferEntries(context, parts, documentTreeUris, isCancelled)
        Socket().use { sock ->
            sock.connect(InetSocketAddress(pairing.host, pairing.port), 10_000)
            val channel = EncryptedFrameChannel(
                sock.getInputStream(),
                sock.getOutputStream(),
                pairing.keyBytes,
                sendDirection = 1,
                recvDirection = 2,
            )
            TransferProtocol.sendEntries(
                channel = channel,
                sessionId = pairing.sessionId,
                deviceModel = "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
                entries = entries,
                isCancelled = isCancelled,
                onProgress = onProgress,
            )
        }
        return entries.size
    }

    private fun collectTransferEntries(
        context: Context,
        parts: Set<BackupPartId>,
        documentTreeUris: List<Uri>,
        isCancelled: () -> Boolean,
    ): List<TransferEntrySource> {
        val out = mutableListOf<TransferEntrySource>()
        val cr = context.contentResolver

        fun addBytesEntry(part: BackupPartId, path: String, mime: String, bytes: ByteArray) {
            if (bytes.isEmpty()) return
            out.add(
                TransferEntrySource(
                    partId = part.id,
                    entryPath = path,
                    sizeBytes = bytes.size.toLong(),
                    sha256 = BackupCrypto.sha256Hex(bytes),
                    mimeType = mime,
                    openAtOffset = { off -> ByteArrayInputStream(bytes).apply { skip(off) } },
                ),
            )
        }

        if (BackupPartId.CONTACTS in parts) {
            addBytesEntry(BackupPartId.CONTACTS, "contacts/contacts.vcf", "text/vcard", BackupAndroidEngine.exportContactsBytes(cr))
        }
        if (BackupPartId.CALENDARS in parts) {
            addBytesEntry(BackupPartId.CALENDARS, "calendars/events.ics", "text/calendar", BackupAndroidEngine.exportCalendarBytes(cr))
        }
        if (BackupPartId.SMS in parts) {
            addBytesEntry(BackupPartId.SMS, "sms/sms.jsonl", "application/x-ndjson", BackupAndroidEngine.exportSmsBytes(cr, isCancelled))
        }
        if (BackupPartId.CALL_LOG in parts) {
            addBytesEntry(BackupPartId.CALL_LOG, "calls/calls.jsonl", "application/x-ndjson", BackupAndroidEngine.exportCallLogBytes(cr, isCancelled))
        }
        if (BackupPartId.APP_LIST in parts) {
            addBytesEntry(BackupPartId.APP_LIST, "apps/apps.jsonl", "application/x-ndjson", BackupAndroidEngine.exportAppListBytes(context.packageManager))
        }

        val usedPaths = hashSetOf<String>()
        if (BackupPartId.PHOTOS in parts) {
            collectMediaEntries(cr, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, BackupPartId.PHOTOS, "photos", usedPaths, isCancelled, out)
        }
        if (BackupPartId.VIDEOS in parts) {
            collectMediaEntries(cr, MediaStore.Video.Media.EXTERNAL_CONTENT_URI, BackupPartId.VIDEOS, "videos", usedPaths, isCancelled, out)
        }
        if (BackupPartId.MUSIC in parts) {
            collectMediaEntries(cr, MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, BackupPartId.MUSIC, "music", usedPaths, isCancelled, out)
        }
        if (BackupPartId.DOCUMENTS in parts) {
            BackupAndroidEngine.collectDocumentTransferEntries(cr, documentTreeUris, usedPaths, isCancelled, out)
        }
        if (BackupPartId.USER_APKS in parts) {
            val pm = context.packageManager
            val apps = if (Build.VERSION.SDK_INT >= 33) {
                pm.getInstalledApplications(android.content.pm.PackageManager.ApplicationInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getInstalledApplications(0)
            }
            for (app in apps) {
                if (isCancelled()) throw CancellationException("Cancelled")
                if ((app.flags and ApplicationInfo.FLAG_SYSTEM) != 0 || app.sourceDir.isNullOrBlank()) continue
                val f = File(app.sourceDir)
                if (!f.canRead()) continue
                val safePkg = app.packageName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                out.add(
                    TransferEntrySource(
                        partId = BackupPartId.USER_APKS.id,
                        entryPath = "apks/$safePkg.apk",
                        sizeBytes = f.length(),
                        sha256 = TransferProtocol.fileSha256(f),
                        mimeType = "application/vnd.android.package-archive",
                        openAtOffset = { off -> FileInputStream(f).apply { skip(off) } },
                    ),
                )
            }
        }
        return out
    }

    private fun collectMediaEntries(
        cr: android.content.ContentResolver,
        collection: Uri,
        part: BackupPartId,
        folder: String,
        usedPaths: MutableSet<String>,
        isCancelled: () -> Boolean,
        out: MutableList<TransferEntrySource>,
    ) {
        val proj = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.MIME_TYPE,
        )
        cr.query(collection, proj, null, null, null)?.use { c ->
            val idCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val nameCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val mimeCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.MIME_TYPE)
            while (c.moveToNext()) {
                if (isCancelled()) throw CancellationException("Cancelled")
                val id = c.getLong(idCol)
                val name = c.getString(nameCol) ?: "item_$id"
                val mime = c.getString(mimeCol)
                val itemUri = ContentUris.withAppendedId(collection, id)
                val (size, sha) = measureUriSha256(cr, itemUri, isCancelled) ?: continue
                var candidate = "$folder/$name"
                var n = 2
                while (!usedPaths.add(candidate)) {
                    candidate = "$folder/${n++}_$name"
                }
                out.add(
                    TransferEntrySource(
                        partId = part.id,
                        entryPath = candidate,
                        sizeBytes = size,
                        sha256 = sha,
                        mimeType = mime,
                        openAtOffset = { off ->
                            (cr.openInputStream(itemUri) ?: ByteArrayInputStream(ByteArray(0))).apply {
                                var rem = off
                                while (rem > 0) {
                                    val skipped = skip(rem)
                                    if (skipped <= 0) break
                                    rem -= skipped
                                }
                            }
                        },
                    ),
                )
            }
        }
    }

    fun measureUriSha256(cr: android.content.ContentResolver, uri: Uri, isCancelled: () -> Boolean): Pair<Long, String>? {
        return try {
            val md = MessageDigest.getInstance("SHA-256")
            val buf = ByteArray(32 * 1024)
            var total = 0L
            cr.openInputStream(uri)?.use { s ->
                while (true) {
                    if (isCancelled()) throw CancellationException("Cancelled")
                    val n = s.read(buf)
                    if (n <= 0) break
                    md.update(buf, 0, n)
                    total += n
                }
            } ?: return null
            total to md.digest().joinToString("") { "%02x".format(it) }
        } catch (_: SecurityException) {
            null
        }
    }
}
