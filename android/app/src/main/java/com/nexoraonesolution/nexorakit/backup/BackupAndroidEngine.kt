package com.nexoraonesolution.nexorakit.backup

import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.CalendarContract
import android.provider.CallLog
import android.provider.ContactsContract
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Telephony
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.CancellationException

data class RestoreOutcome(
    val restoredItems: Int,
    val skippedItems: Int,
    val restoredSms: Boolean,
    val restoredAppList: List<InstalledAppRecord>,
    val apksSavedLocation: String?,
)

object BackupAndroidEngine {

    fun runBackup(
        context: Context,
        destUri: Uri,
        password: CharArray,
        parts: Set<BackupPartId>,
        documentTreeUris: List<Uri>,
        isCancelled: () -> Boolean,
        onProgress: (BackupProgress) -> Unit,
    ): BackupSummary {
        // "wt": truncate, so a shorter backup written over an old file leaves no old bytes behind.
        val out = context.contentResolver.openOutputStream(destUri, "wt")
            ?: throw IllegalStateException("Could not open destination file for writing")
        return runBackupToStream(context, out, password, parts, documentTreeUris, isCancelled, onProgress)
    }

    /** Writes the encrypted backup to any stream: a file on this phone, or straight to a PC. Closes [outStream]. */
    fun runBackupToStream(
        context: Context,
        outStream: java.io.OutputStream,
        password: CharArray,
        parts: Set<BackupPartId>,
        documentTreeUris: List<Uri>,
        isCancelled: () -> Boolean,
        onProgress: (BackupProgress) -> Unit,
    ): BackupSummary {
        val checkCancel = { if (isCancelled()) throw CancellationException("Backup cancelled by user") }
        val cr = context.contentResolver
        val nowIso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }.format(Date())

        var bytesDone = 0L
        var itemsDone = 0
        var skipped = 0

        val manifest: BackupManifest
        outStream.use { rawOut ->
            BackupContainerWriter(
                out = rawOut,
                password = password,
                deviceModel = "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
                androidVersion = Build.VERSION.RELEASE ?: Build.VERSION.SDK_INT.toString(),
                createdAtIso = nowIso,
            ).use { writer ->
                fun report(part: BackupPartId, item: String) {
                    onProgress(BackupProgress(part.label, item, bytesDone, 0L, itemsDone))
                }

                if (BackupPartId.PHOTOS in parts) {
                    val res = writeMediaStorePart(
                        cr, writer, BackupPartId.PHOTOS,
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "photos",
                        checkCancel, { report(BackupPartId.PHOTOS, it) }, { bytesDone += it }, { itemsDone++ },
                    )
                    skipped += res
                }
                if (BackupPartId.VIDEOS in parts) {
                    val res = writeMediaStorePart(
                        cr, writer, BackupPartId.VIDEOS,
                        MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "videos",
                        checkCancel, { report(BackupPartId.VIDEOS, it) }, { bytesDone += it }, { itemsDone++ },
                    )
                    skipped += res
                }
                if (BackupPartId.MUSIC in parts) {
                    val res = writeMediaStorePart(
                        cr, writer, BackupPartId.MUSIC,
                        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, "music",
                        checkCancel, { report(BackupPartId.MUSIC, it) }, { bytesDone += it }, { itemsDone++ },
                    )
                    skipped += res
                }
                if (BackupPartId.DOCUMENTS in parts) {
                    skipped += writeDocumentsPart(
                        cr, writer, documentTreeUris,
                        checkCancel, { report(BackupPartId.DOCUMENTS, it) }, { bytesDone += it }, { itemsDone++ },
                    )
                }
                if (BackupPartId.CONTACTS in parts) {
                    checkCancel()
                    report(BackupPartId.CONTACTS, "Reading contacts...")
                    val vcf = readContactsVCard(cr)
                    if (vcf.isNotEmpty()) {
                        writer.writeEntry(BackupPartId.CONTACTS, "contacts/contacts.vcf", "text/vcard", { bytesDone += it }) { os ->
                            os.write(vcf.toByteArray(Charsets.UTF_8))
                        }
                        itemsDone++
                    }
                }
                if (BackupPartId.CALENDARS in parts) {
                    checkCancel()
                    report(BackupPartId.CALENDARS, "Reading calendars...")
                    val ics = readCalendarIcs(cr)
                    if (ics.isNotEmpty()) {
                        writer.writeEntry(BackupPartId.CALENDARS, "calendars/events.ics", "text/calendar", { bytesDone += it }) { os ->
                            os.write(ics.toByteArray(Charsets.UTF_8))
                        }
                        itemsDone++
                    }
                }
                if (BackupPartId.SMS in parts) {
                    checkCancel()
                    report(BackupPartId.SMS, "Reading SMS messages...")
                    writer.writeEntry(BackupPartId.SMS, "sms/sms.jsonl", "application/x-ndjson", { bytesDone += it }) { os ->
                        streamSmsJsonl(cr, checkCancel) { line ->
                            os.write((line + "\n").toByteArray(Charsets.UTF_8))
                            itemsDone++
                        }
                    }
                }
                if (BackupPartId.CALL_LOG in parts) {
                    checkCancel()
                    report(BackupPartId.CALL_LOG, "Reading call log...")
                    writer.writeEntry(BackupPartId.CALL_LOG, "calls/calls.jsonl", "application/x-ndjson", { bytesDone += it }) { os ->
                        streamCallLogJsonl(cr, checkCancel) { line ->
                            os.write((line + "\n").toByteArray(Charsets.UTF_8))
                            itemsDone++
                        }
                    }
                }
                if (BackupPartId.APP_LIST in parts) {
                    checkCancel()
                    report(BackupPartId.APP_LIST, "Listing installed apps...")
                    val apps = readInstalledApps(context.packageManager)
                    writer.writeEntry(BackupPartId.APP_LIST, "apps/apps.jsonl", "application/x-ndjson", { bytesDone += it }) { os ->
                        for (a in apps) {
                            os.write((BackupSerializers.appToJsonLine(a) + "\n").toByteArray(Charsets.UTF_8))
                            itemsDone++
                        }
                    }
                }
                if (BackupPartId.USER_APKS in parts) {
                    val pm = context.packageManager
                    val userApps = getInstalledPackagesCompat(pm).filter {
                        (it.flags and ApplicationInfo.FLAG_SYSTEM) == 0 && !it.sourceDir.isNullOrBlank()
                    }
                    for (app in userApps) {
                        checkCancel()
                        val apkFile = File(app.sourceDir)
                        if (!apkFile.canRead()) {
                            skipped++
                            continue
                        }
                        val safePkg = app.packageName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                        report(BackupPartId.USER_APKS, "$safePkg.apk")
                        try {
                            FileInputStream(apkFile).use { fis ->
                                writer.writeStreamEntry(
                                    part = BackupPartId.USER_APKS,
                                    entryPath = "apks/$safePkg.apk",
                                    input = fis,
                                    mimeType = "application/vnd.android.package-archive",
                                    checkCancelled = checkCancel,
                                    onBytes = { bytesDone += it },
                                )
                            }
                            itemsDone++
                        } catch (_: SecurityException) {
                            skipped++
                        }
                    }
                }
                manifest = writer.buildManifest()
            }
        }

        return BackupSummary(
            totalParts = manifest.parts.size,
            totalItems = itemsDone,
            totalBytes = bytesDone,
            skippedItems = skipped,
        )
    }

    fun inspectBackup(
        context: Context,
        srcUri: Uri,
        password: CharArray,
        isCancelled: () -> Boolean,
    ): BackupManifest = BackupContainerReader.inspectAndVerify(
        openStream = {
            context.contentResolver.openInputStream(srcUri)
                ?: throw IllegalStateException("Could not open backup file")
        },
        password = password,
        checkCancelled = { if (isCancelled()) throw CancellationException("Inspection cancelled") },
    )

    fun runRestore(
        context: Context,
        srcUri: Uri,
        password: CharArray,
        manifest: BackupManifest,
        selectedPartIds: Set<String>,
        isCancelled: () -> Boolean,
        onProgress: (BackupProgress) -> Unit,
    ): RestoreOutcome {
        val checkCancel = { if (isCancelled()) throw CancellationException("Restore cancelled by user") }
        val cr = context.contentResolver
        val totalBytes = manifest.parts.filter { it.id in selectedPartIds }.sumOf { it.totalBytes }
        var bytesDone = 0L
        var restored = 0
        var skipped = 0
        var restoredSms = false
        val appList = mutableListOf<InstalledAppRecord>()
        var apksLocation: String? = null

        BackupContainerReader.streamEntries(
            openStream = {
                cr.openInputStream(srcUri)
                    ?: throw IllegalStateException("Could not open backup file")
            },
            password = password,
            manifest = manifest,
            selectedPartIds = selectedPartIds,
            checkCancelled = checkCancel,
        ) { partMeta, entryMeta, stream ->
            checkCancel()
            onProgress(BackupProgress(partMeta.label, entryMeta.path.substringAfterLast('/'), bytesDone, totalBytes, restored))
            when (BackupPartId.fromId(partMeta.id)) {
                BackupPartId.PHOTOS -> {
                    if (restoreMediaEntry(cr, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, Environment.DIRECTORY_PICTURES, entryMeta, stream, checkCancel)) restored++ else skipped++
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.VIDEOS -> {
                    if (restoreMediaEntry(cr, MediaStore.Video.Media.EXTERNAL_CONTENT_URI, Environment.DIRECTORY_MOVIES, entryMeta, stream, checkCancel)) restored++ else skipped++
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.MUSIC -> {
                    if (restoreMediaEntry(cr, MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, Environment.DIRECTORY_MUSIC, entryMeta, stream, checkCancel)) restored++ else skipped++
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.DOCUMENTS -> {
                    if (restoreDownloadEntry(context, "NexoraOneKit-Documents", entryMeta, stream, checkCancel)) restored++ else skipped++
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.USER_APKS -> {
                    if (restoreDownloadEntry(context, "NexoraOneKit-APKs", entryMeta, stream, checkCancel)) {
                        restored++
                        apksLocation = "Downloads/NexoraOneKit-APKs"
                    } else {
                        skipped++
                    }
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.CONTACTS -> {
                    val text = stream.bufferedReader(Charsets.UTF_8).readText()
                    val contacts = BackupSerializers.parseVCards(text)
                    for (c in contacts) {
                        checkCancel()
                        if (insertContact(cr, c)) restored++ else skipped++
                    }
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.CALENDARS -> {
                    val text = stream.bufferedReader(Charsets.UTF_8).readText()
                    val events = BackupSerializers.parseICalendar(text)
                    val calId = findPrimaryCalendarId(cr)
                    if (calId != null) {
                        for (ev in events) {
                            checkCancel()
                            if (insertCalendarEvent(cr, calId, ev)) restored++ else skipped++
                        }
                    } else {
                        skipped += events.size
                    }
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.SMS -> {
                    stream.bufferedReader(Charsets.UTF_8).forEachLine { line ->
                        checkCancel()
                        if (line.isNotBlank()) {
                            val sms = BackupSerializers.smsFromJsonLine(line)
                            if (insertSms(cr, sms)) {
                                restored++
                                restoredSms = true
                            } else {
                                skipped++
                            }
                        }
                    }
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.CALL_LOG -> {
                    stream.bufferedReader(Charsets.UTF_8).forEachLine { line ->
                        checkCancel()
                        if (line.isNotBlank()) {
                            val call = BackupSerializers.callLogFromJsonLine(line)
                            if (insertCallLog(cr, call)) restored++ else skipped++
                        }
                    }
                    bytesDone += entryMeta.sizeBytes
                }
                BackupPartId.APP_LIST -> {
                    stream.bufferedReader(Charsets.UTF_8).forEachLine { line ->
                        if (line.isNotBlank()) {
                            val m = BackupJson.decodeFlatObject(line)
                            appList.add(
                                InstalledAppRecord(
                                    packageName = m["packageName"] as? String ?: "",
                                    appName = m["appName"] as? String ?: "",
                                    versionName = m["versionName"] as? String ?: "",
                                    versionCode = (m["versionCode"] as? Number)?.toLong() ?: 0L,
                                    isUserApp = m["isUserApp"] as? Boolean ?: true,
                                ),
                            )
                            restored++
                        }
                    }
                    bytesDone += entryMeta.sizeBytes
                }
                null -> skipped++
            }
        }

        return RestoreOutcome(restored, skipped, restoredSms, appList, apksLocation)
    }

    private fun writeMediaStorePart(
        cr: ContentResolver,
        writer: BackupContainerWriter,
        part: BackupPartId,
        collection: Uri,
        folder: String,
        checkCancel: () -> Unit,
        onItem: (String) -> Unit,
        onBytes: (Long) -> Unit,
        onDone: () -> Unit,
    ): Int {
        var skipped = 0
        val usedPaths = hashSetOf<String>()
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.MIME_TYPE,
        )
        cr.query(collection, projection, null, null, null)?.use { cursor ->
            val idCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val nameCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val mimeCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.MIME_TYPE)
            while (cursor.moveToNext()) {
                checkCancel()
                val id = cursor.getLong(idCol)
                val rawName = cursor.getString(nameCol) ?: "item_$id"
                val mime = cursor.getString(mimeCol)
                val entryPath = uniqueEntryPath("$folder/$rawName", usedPaths)
                val itemUri = ContentUris.withAppendedId(collection, id)
                onItem(rawName)
                try {
                    val stream = cr.openInputStream(itemUri)
                    if (stream != null) {
                        stream.use { s ->
                            writer.writeStreamEntry(part, entryPath, s, mime, checkCancel, onBytes)
                        }
                        onDone()
                    } else {
                        skipped++
                    }
                } catch (_: SecurityException) {
                    skipped++
                }
            }
        }
        return skipped
    }

    private fun writeDocumentsPart(
        cr: ContentResolver,
        writer: BackupContainerWriter,
        treeUris: List<Uri>,
        checkCancel: () -> Unit,
        onItem: (String) -> Unit,
        onBytes: (Long) -> Unit,
        onDone: () -> Unit,
    ): Int {
        var skipped = 0
        val usedPaths = hashSetOf<String>()

        if (Build.VERSION.SDK_INT >= 29) {
            val downloads = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val proj = arrayOf(
                MediaStore.MediaColumns._ID,
                MediaStore.MediaColumns.DISPLAY_NAME,
                MediaStore.MediaColumns.MIME_TYPE,
            )
            cr.query(downloads, proj, null, null, null)?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                val nameCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
                val mimeCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.MIME_TYPE)
                while (cursor.moveToNext()) {
                    checkCancel()
                    val id = cursor.getLong(idCol)
                    val name = cursor.getString(nameCol) ?: "doc_$id"
                    val mime = cursor.getString(mimeCol)
                    val entryPath = uniqueEntryPath("documents/downloads/$name", usedPaths)
                    onItem(name)
                    try {
                        cr.openInputStream(ContentUris.withAppendedId(downloads, id))?.use { s ->
                            writer.writeStreamEntry(BackupPartId.DOCUMENTS, entryPath, s, mime, checkCancel, onBytes)
                            onDone()
                        } ?: run { skipped++ }
                    } catch (_: SecurityException) {
                        skipped++
                    }
                }
            }
        }

        for ((idx, treeUri) in treeUris.withIndex()) {
            val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
            skipped += walkDocumentTree(
                cr, writer, treeUri, rootDocId, "documents/folder_${idx + 1}", usedPaths,
                checkCancel, onItem, onBytes, onDone,
            )
        }
        return skipped
    }

    private fun walkDocumentTree(
        cr: ContentResolver,
        writer: BackupContainerWriter,
        treeUri: Uri,
        docId: String,
        prefix: String,
        usedPaths: MutableSet<String>,
        checkCancel: () -> Unit,
        onItem: (String) -> Unit,
        onBytes: (Long) -> Unit,
        onDone: () -> Unit,
    ): Int {
        var skipped = 0
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
        val proj = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        cr.query(childrenUri, proj, null, null, null)?.use { cursor ->
            val idCol = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameCol = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeCol = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_MIME_TYPE)
            while (cursor.moveToNext()) {
                checkCancel()
                val childId = cursor.getString(idCol)
                val name = cursor.getString(nameCol) ?: "file"
                val mime = cursor.getString(mimeCol) ?: "application/octet-stream"
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    skipped += walkDocumentTree(
                        cr, writer, treeUri, childId, "$prefix/$name", usedPaths,
                        checkCancel, onItem, onBytes, onDone,
                    )
                } else {
                    val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                    val entryPath = uniqueEntryPath("$prefix/$name", usedPaths)
                    onItem(name)
                    try {
                        cr.openInputStream(docUri)?.use { s ->
                            writer.writeStreamEntry(BackupPartId.DOCUMENTS, entryPath, s, mime, checkCancel, onBytes)
                            onDone()
                        } ?: run { skipped++ }
                    } catch (_: SecurityException) {
                        skipped++
                    }
                }
            }
        }
        return skipped
    }

    private fun readContactsVCard(cr: ContentResolver): String {
        val sb = StringBuilder()
        val proj = arrayOf(ContactsContract.Contacts._ID, ContactsContract.Contacts.DISPLAY_NAME_PRIMARY)
        cr.query(ContactsContract.Contacts.CONTENT_URI, proj, null, null, null)?.use { c ->
            val idCol = c.getColumnIndexOrThrow(ContactsContract.Contacts._ID)
            val nameCol = c.getColumnIndexOrThrow(ContactsContract.Contacts.DISPLAY_NAME_PRIMARY)
            while (c.moveToNext()) {
                val id = c.getLong(idCol)
                val name = c.getString(nameCol) ?: ""
                val phones = mutableListOf<String>()
                cr.query(
                    ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                    arrayOf(ContactsContract.CommonDataKinds.Phone.NUMBER),
                    "${ContactsContract.CommonDataKinds.Phone.CONTACT_ID} = ?",
                    arrayOf(id.toString()),
                    null,
                )?.use { p ->
                    val nCol = p.getColumnIndexOrThrow(ContactsContract.CommonDataKinds.Phone.NUMBER)
                    while (p.moveToNext()) p.getString(nCol)?.let(phones::add)
                }
                val emails = mutableListOf<String>()
                cr.query(
                    ContactsContract.CommonDataKinds.Email.CONTENT_URI,
                    arrayOf(ContactsContract.CommonDataKinds.Email.ADDRESS),
                    "${ContactsContract.CommonDataKinds.Email.CONTACT_ID} = ?",
                    arrayOf(id.toString()),
                    null,
                )?.use { e ->
                    val aCol = e.getColumnIndexOrThrow(ContactsContract.CommonDataKinds.Email.ADDRESS)
                    while (e.moveToNext()) e.getString(aCol)?.let(emails::add)
                }
                if (name.isNotEmpty() || phones.isNotEmpty() || emails.isNotEmpty()) {
                    sb.append(BackupSerializers.toVCard(ContactRecord(name, phones, emails)))
                }
            }
        }
        return sb.toString()
    }

    private fun readCalendarIcs(cr: ContentResolver): String {
        val events = mutableListOf<CalendarEventRecord>()
        val proj = arrayOf(
            CalendarContract.Events._ID,
            CalendarContract.Events.TITLE,
            CalendarContract.Events.DESCRIPTION,
            CalendarContract.Events.EVENT_LOCATION,
            CalendarContract.Events.DTSTART,
            CalendarContract.Events.DTEND,
            CalendarContract.Events.ALL_DAY,
        )
        cr.query(CalendarContract.Events.CONTENT_URI, proj, null, null, null)?.use { c ->
            val idCol = c.getColumnIndexOrThrow(CalendarContract.Events._ID)
            val titleCol = c.getColumnIndexOrThrow(CalendarContract.Events.TITLE)
            val descCol = c.getColumnIndexOrThrow(CalendarContract.Events.DESCRIPTION)
            val locCol = c.getColumnIndexOrThrow(CalendarContract.Events.EVENT_LOCATION)
            val startCol = c.getColumnIndexOrThrow(CalendarContract.Events.DTSTART)
            val endCol = c.getColumnIndexOrThrow(CalendarContract.Events.DTEND)
            val allDayCol = c.getColumnIndexOrThrow(CalendarContract.Events.ALL_DAY)
            while (c.moveToNext()) {
                val id = c.getLong(idCol)
                val start = c.getLong(startCol)
                val end = c.getLong(endCol).let { if (it > 0) it else start + 3600_000L }
                events.add(
                    CalendarEventRecord(
                        uid = "nexorakit-$id",
                        title = c.getString(titleCol) ?: "(Untitled)",
                        description = c.getString(descCol) ?: "",
                        location = c.getString(locCol) ?: "",
                        startMillis = start,
                        endMillis = end,
                        allDay = c.getInt(allDayCol) == 1,
                    ),
                )
            }
        }
        return if (events.isEmpty()) "" else BackupSerializers.toICalendar(events)
    }

    private fun streamSmsJsonl(cr: ContentResolver, checkCancel: () -> Unit, onLine: (String) -> Unit) {
        val proj = arrayOf(Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE, Telephony.Sms.TYPE, Telephony.Sms.READ)
        cr.query(Telephony.Sms.CONTENT_URI, proj, null, null, "${Telephony.Sms.DATE} ASC")?.use { c ->
            val addrCol = c.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
            val bodyCol = c.getColumnIndexOrThrow(Telephony.Sms.BODY)
            val dateCol = c.getColumnIndexOrThrow(Telephony.Sms.DATE)
            val typeCol = c.getColumnIndexOrThrow(Telephony.Sms.TYPE)
            val readCol = c.getColumnIndexOrThrow(Telephony.Sms.READ)
            while (c.moveToNext()) {
                checkCancel()
                val rec = SmsRecord(
                    address = c.getString(addrCol) ?: "",
                    body = c.getString(bodyCol) ?: "",
                    dateMillis = c.getLong(dateCol),
                    type = c.getInt(typeCol),
                    read = c.getInt(readCol),
                )
                onLine(BackupSerializers.smsToJsonLine(rec))
            }
        }
    }

    private fun streamCallLogJsonl(cr: ContentResolver, checkCancel: () -> Unit, onLine: (String) -> Unit) {
        val proj = arrayOf(CallLog.Calls.NUMBER, CallLog.Calls.DATE, CallLog.Calls.DURATION, CallLog.Calls.TYPE, CallLog.Calls.CACHED_NAME)
        cr.query(CallLog.Calls.CONTENT_URI, proj, null, null, "${CallLog.Calls.DATE} ASC")?.use { c ->
            val numCol = c.getColumnIndexOrThrow(CallLog.Calls.NUMBER)
            val dateCol = c.getColumnIndexOrThrow(CallLog.Calls.DATE)
            val durCol = c.getColumnIndexOrThrow(CallLog.Calls.DURATION)
            val typeCol = c.getColumnIndexOrThrow(CallLog.Calls.TYPE)
            val nameCol = c.getColumnIndexOrThrow(CallLog.Calls.CACHED_NAME)
            while (c.moveToNext()) {
                checkCancel()
                val rec = CallLogRecord(
                    number = c.getString(numCol) ?: "",
                    dateMillis = c.getLong(dateCol),
                    durationSeconds = c.getLong(durCol),
                    type = c.getInt(typeCol),
                    cachedName = c.getString(nameCol) ?: "",
                )
                onLine(BackupSerializers.callLogToJsonLine(rec))
            }
        }
    }

    private fun readInstalledApps(pm: PackageManager): List<InstalledAppRecord> =
        getInstalledPackagesCompat(pm).map { info ->
            val label = pm.getApplicationLabel(info).toString()
            val pkgInfo = if (Build.VERSION.SDK_INT >= 33) {
                pm.getPackageInfo(info.packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(info.packageName, 0)
            }
            val verCode = if (Build.VERSION.SDK_INT >= 28) pkgInfo.longVersionCode else @Suppress("DEPRECATION") pkgInfo.versionCode.toLong()
            InstalledAppRecord(
                packageName = info.packageName,
                appName = label,
                versionName = pkgInfo.versionName ?: "",
                versionCode = verCode,
                isUserApp = (info.flags and ApplicationInfo.FLAG_SYSTEM) == 0,
            )
        }.sortedBy { it.appName.lowercase(Locale.US) }

    private fun getInstalledPackagesCompat(pm: PackageManager): List<ApplicationInfo> =
        if (Build.VERSION.SDK_INT >= 33) {
            pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getInstalledApplications(0)
        }

    private fun restoreMediaEntry(
        cr: ContentResolver,
        collection: Uri,
        relDir: String,
        meta: BackupEntryMeta,
        stream: InputStream,
        checkCancel: () -> Unit,
    ): Boolean {
        val fileName = meta.path.substringAfterLast('/')
        val cv = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            if (meta.mimeType != null) put(MediaStore.MediaColumns.MIME_TYPE, meta.mimeType)
            if (Build.VERSION.SDK_INT >= 29) {
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$relDir/NexoraOneKit-Restore")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        }
        val uri = cr.insert(collection, cv) ?: return false
        return try {
            cr.openOutputStream(uri)?.use { out ->
                copyStreaming(stream, out, checkCancel)
            } ?: return false
            if (Build.VERSION.SDK_INT >= 29) {
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                cr.update(uri, done, null, null)
            }
            true
        } catch (_: Exception) {
            cr.delete(uri, null, null)
            false
        }
    }

    private fun restoreDownloadEntry(
        context: Context,
        subFolder: String,
        meta: BackupEntryMeta,
        stream: InputStream,
        checkCancel: () -> Unit,
    ): Boolean {
        val fileName = meta.path.substringAfterLast('/')
        return if (Build.VERSION.SDK_INT >= 29) {
            val cr = context.contentResolver
            val cv = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                if (meta.mimeType != null) put(MediaStore.MediaColumns.MIME_TYPE, meta.mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$subFolder")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv) ?: return false
            try {
                cr.openOutputStream(uri)?.use { copyStreaming(stream, it, checkCancel) } ?: return false
                cr.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
                true
            } catch (_: Exception) {
                cr.delete(uri, null, null)
                false
            }
        } else {
            val dir = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), subFolder)
            if (!dir.exists()) dir.mkdirs()
            val outFile = File(dir, fileName)
            outFile.outputStream().use { copyStreaming(stream, it, checkCancel) }
            true
        }
    }

    private fun insertContact(cr: ContentResolver, c: ContactRecord): Boolean = try {
        val rawUri = cr.insert(ContactsContract.RawContacts.CONTENT_URI, ContentValues()) ?: return false
        val rawId = ContentUris.parseId(rawUri)
        if (c.displayName.isNotEmpty()) {
            cr.insert(
                ContactsContract.Data.CONTENT_URI,
                ContentValues().apply {
                    put(ContactsContract.Data.RAW_CONTACT_ID, rawId)
                    put(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.StructuredName.CONTENT_ITEM_TYPE)
                    put(ContactsContract.CommonDataKinds.StructuredName.DISPLAY_NAME, c.displayName)
                },
            )
        }
        for (phone in c.phones) {
            cr.insert(
                ContactsContract.Data.CONTENT_URI,
                ContentValues().apply {
                    put(ContactsContract.Data.RAW_CONTACT_ID, rawId)
                    put(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.Phone.CONTENT_ITEM_TYPE)
                    put(ContactsContract.CommonDataKinds.Phone.NUMBER, phone)
                    put(ContactsContract.CommonDataKinds.Phone.TYPE, ContactsContract.CommonDataKinds.Phone.TYPE_MOBILE)
                },
            )
        }
        for (email in c.emails) {
            cr.insert(
                ContactsContract.Data.CONTENT_URI,
                ContentValues().apply {
                    put(ContactsContract.Data.RAW_CONTACT_ID, rawId)
                    put(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.Email.CONTENT_ITEM_TYPE)
                    put(ContactsContract.CommonDataKinds.Email.ADDRESS, email)
                    put(ContactsContract.CommonDataKinds.Email.TYPE, ContactsContract.CommonDataKinds.Email.TYPE_HOME)
                },
            )
        }
        true
    } catch (_: Exception) {
        false
    }

    private fun findPrimaryCalendarId(cr: ContentResolver): Long? {
        cr.query(
            CalendarContract.Calendars.CONTENT_URI,
            arrayOf(CalendarContract.Calendars._ID, CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL),
            null,
            null,
            null,
        )?.use { c ->
            val idCol = c.getColumnIndexOrThrow(CalendarContract.Calendars._ID)
            val lvlCol = c.getColumnIndexOrThrow(CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL)
            while (c.moveToNext()) {
                if (c.getInt(lvlCol) >= CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR) {
                    return c.getLong(idCol)
                }
            }
        }
        return null
    }

    private fun insertCalendarEvent(cr: ContentResolver, calendarId: Long, ev: CalendarEventRecord): Boolean = try {
        val cv = ContentValues().apply {
            put(CalendarContract.Events.CALENDAR_ID, calendarId)
            put(CalendarContract.Events.TITLE, ev.title)
            put(CalendarContract.Events.DESCRIPTION, ev.description)
            put(CalendarContract.Events.EVENT_LOCATION, ev.location)
            put(CalendarContract.Events.DTSTART, ev.startMillis)
            put(CalendarContract.Events.DTEND, ev.endMillis)
            put(CalendarContract.Events.ALL_DAY, if (ev.allDay) 1 else 0)
            put(CalendarContract.Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
        }
        cr.insert(CalendarContract.Events.CONTENT_URI, cv) != null
    } catch (_: Exception) {
        false
    }

    private fun insertSms(cr: ContentResolver, sms: SmsRecord): Boolean = try {
        val cv = ContentValues().apply {
            put(Telephony.Sms.ADDRESS, sms.address)
            put(Telephony.Sms.BODY, sms.body)
            put(Telephony.Sms.DATE, sms.dateMillis)
            put(Telephony.Sms.TYPE, sms.type)
            put(Telephony.Sms.READ, sms.read)
        }
        cr.insert(Telephony.Sms.CONTENT_URI, cv) != null
    } catch (_: Exception) {
        false
    }

    private fun insertCallLog(cr: ContentResolver, call: CallLogRecord): Boolean = try {
        val cv = ContentValues().apply {
            put(CallLog.Calls.NUMBER, call.number)
            put(CallLog.Calls.DATE, call.dateMillis)
            put(CallLog.Calls.DURATION, call.durationSeconds)
            put(CallLog.Calls.TYPE, call.type)
            if (call.cachedName.isNotEmpty()) put(CallLog.Calls.CACHED_NAME, call.cachedName)
        }
        cr.insert(CallLog.Calls.CONTENT_URI, cv) != null
    } catch (_: Exception) {
        false
    }

    private fun copyStreaming(input: InputStream, output: java.io.OutputStream, checkCancel: () -> Unit) {
        val buf = ByteArray(32 * 1024)
        while (true) {
            checkCancel()
            val n = input.read(buf)
            if (n <= 0) break
            output.write(buf, 0, n)
        }
    }

    internal fun exportContactsBytes(cr: ContentResolver): ByteArray =
        readContactsVCard(cr).toByteArray(Charsets.UTF_8)

    internal fun exportCalendarBytes(cr: ContentResolver): ByteArray =
        readCalendarIcs(cr).toByteArray(Charsets.UTF_8)

    internal fun exportSmsBytes(cr: ContentResolver, isCancelled: () -> Boolean): ByteArray {
        val sb = StringBuilder()
        streamSmsJsonl(cr, { if (isCancelled()) throw CancellationException("Cancelled") }) { line ->
            sb.append(line).append('\n')
        }
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    internal fun exportCallLogBytes(cr: ContentResolver, isCancelled: () -> Boolean): ByteArray {
        val sb = StringBuilder()
        streamCallLogJsonl(cr, { if (isCancelled()) throw CancellationException("Cancelled") }) { line ->
            sb.append(line).append('\n')
        }
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    internal fun exportAppListBytes(pm: PackageManager): ByteArray {
        val sb = StringBuilder()
        for (a in readInstalledApps(pm)) {
            sb.append(BackupSerializers.appToJsonLine(a)).append('\n')
        }
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    internal fun collectDocumentTransferEntries(
        cr: ContentResolver,
        treeUris: List<Uri>,
        usedPaths: MutableSet<String>,
        isCancelled: () -> Boolean,
        out: MutableList<com.nexoraonesolution.nexorakit.transfer.TransferEntrySource>,
    ) {
        if (Build.VERSION.SDK_INT >= 29) {
            val downloads = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val proj = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.MIME_TYPE)
            cr.query(downloads, proj, null, null, null)?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                val nameCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
                val mimeCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.MIME_TYPE)
                while (cursor.moveToNext()) {
                    if (isCancelled()) throw CancellationException("Cancelled")
                    val id = cursor.getLong(idCol)
                    val name = cursor.getString(nameCol) ?: "doc_$id"
                    val mime = cursor.getString(mimeCol)
                    val uri = ContentUris.withAppendedId(downloads, id)
                    val (size, sha) = com.nexoraonesolution.nexorakit.transfer.TransferAndroidEngine.measureUriSha256(cr, uri, isCancelled) ?: continue
                    val entryPath = uniqueEntryPath("documents/downloads/$name", usedPaths)
                    out.add(
                        com.nexoraonesolution.nexorakit.transfer.TransferEntrySource(
                            partId = BackupPartId.DOCUMENTS.id,
                            entryPath = entryPath,
                            sizeBytes = size,
                            sha256 = sha,
                            mimeType = mime,
                            openAtOffset = { off ->
                                (cr.openInputStream(uri) ?: java.io.ByteArrayInputStream(ByteArray(0))).apply {
                                    var rem = off
                                    while (rem > 0) {
                                        val s = skip(rem)
                                        if (s <= 0) break
                                        rem -= s
                                    }
                                }
                            },
                        ),
                    )
                }
            }
        }
        for ((idx, treeUri) in treeUris.withIndex()) {
            val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
            collectTreeTransferEntries(cr, treeUri, rootDocId, "documents/folder_${idx + 1}", usedPaths, isCancelled, out)
        }
    }

    private fun collectTreeTransferEntries(
        cr: ContentResolver,
        treeUri: Uri,
        docId: String,
        prefix: String,
        usedPaths: MutableSet<String>,
        isCancelled: () -> Boolean,
        out: MutableList<com.nexoraonesolution.nexorakit.transfer.TransferEntrySource>,
    ) {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
        val proj = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        cr.query(childrenUri, proj, null, null, null)?.use { cursor ->
            val idCol = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameCol = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeCol = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_MIME_TYPE)
            while (cursor.moveToNext()) {
                if (isCancelled()) throw CancellationException("Cancelled")
                val childId = cursor.getString(idCol)
                val name = cursor.getString(nameCol) ?: "file"
                val mime = cursor.getString(mimeCol) ?: "application/octet-stream"
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    collectTreeTransferEntries(cr, treeUri, childId, "$prefix/$name", usedPaths, isCancelled, out)
                } else {
                    val uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                    val (size, sha) = com.nexoraonesolution.nexorakit.transfer.TransferAndroidEngine.measureUriSha256(cr, uri, isCancelled) ?: continue
                    val entryPath = uniqueEntryPath("$prefix/$name", usedPaths)
                    out.add(
                        com.nexoraonesolution.nexorakit.transfer.TransferEntrySource(
                            partId = BackupPartId.DOCUMENTS.id,
                            entryPath = entryPath,
                            sizeBytes = size,
                            sha256 = sha,
                            mimeType = mime,
                            openAtOffset = { off ->
                                (cr.openInputStream(uri) ?: java.io.ByteArrayInputStream(ByteArray(0))).apply {
                                    var rem = off
                                    while (rem > 0) {
                                        val s = skip(rem)
                                        if (s <= 0) break
                                        rem -= s
                                    }
                                }
                            },
                        ),
                    )
                }
            }
        }
    }

    internal fun restoreVerifiedStream(
        context: Context,
        part: BackupPartId,
        meta: BackupEntryMeta,
        stream: InputStream,
        checkCancel: () -> Unit,
    ) {
        val cr = context.contentResolver
        when (part) {
            BackupPartId.PHOTOS -> restoreMediaEntry(cr, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, Environment.DIRECTORY_PICTURES, meta, stream, checkCancel)
            BackupPartId.VIDEOS -> restoreMediaEntry(cr, MediaStore.Video.Media.EXTERNAL_CONTENT_URI, Environment.DIRECTORY_MOVIES, meta, stream, checkCancel)
            BackupPartId.MUSIC -> restoreMediaEntry(cr, MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, Environment.DIRECTORY_MUSIC, meta, stream, checkCancel)
            BackupPartId.DOCUMENTS -> restoreDownloadEntry(context, "NexoraOneKit-Documents", meta, stream, checkCancel)
            BackupPartId.USER_APKS -> restoreDownloadEntry(context, "NexoraOneKit-APKs", meta, stream, checkCancel)
            BackupPartId.CONTACTS -> {
                val contacts = BackupSerializers.parseVCards(stream.bufferedReader(Charsets.UTF_8).readText())
                for (c in contacts) {
                    checkCancel()
                    insertContact(cr, c)
                }
            }
            BackupPartId.CALENDARS -> {
                val events = BackupSerializers.parseICalendar(stream.bufferedReader(Charsets.UTF_8).readText())
                val calId = findPrimaryCalendarId(cr) ?: return
                for (ev in events) {
                    checkCancel()
                    insertCalendarEvent(cr, calId, ev)
                }
            }
            BackupPartId.SMS -> {
                stream.bufferedReader(Charsets.UTF_8).forEachLine { line ->
                    checkCancel()
                    if (line.isNotBlank()) insertSms(cr, BackupSerializers.smsFromJsonLine(line))
                }
            }
            BackupPartId.CALL_LOG -> {
                stream.bufferedReader(Charsets.UTF_8).forEachLine { line ->
                    checkCancel()
                    if (line.isNotBlank()) insertCallLog(cr, BackupSerializers.callLogFromJsonLine(line))
                }
            }
            BackupPartId.APP_LIST -> Unit
        }
    }

    private fun uniqueEntryPath(candidate: String, used: MutableSet<String>): String {
        if (used.add(candidate)) return candidate
        val dot = candidate.lastIndexOf('.')
        val base = if (dot > candidate.lastIndexOf('/')) candidate.substring(0, dot) else candidate
        val ext = if (dot > candidate.lastIndexOf('/')) candidate.substring(dot) else ""
        var n = 2
        while (true) {
            val alt = "${base}_$n$ext"
            if (used.add(alt)) return alt
            n++
        }
    }
}
