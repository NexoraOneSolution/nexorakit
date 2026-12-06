package com.nexoraonesolution.nexorakit.backup

data class ContactRecord(
    val displayName: String,
    val phones: List<String> = emptyList(),
    val emails: List<String> = emptyList(),
)

data class CalendarEventRecord(
    val uid: String,
    val title: String,
    val description: String = "",
    val location: String = "",
    val startMillis: Long,
    val endMillis: Long,
    val allDay: Boolean = false,
)

data class SmsRecord(
    val address: String,
    val body: String,
    val dateMillis: Long,
    val type: Int,
    val read: Int,
)

data class CallLogRecord(
    val number: String,
    val dateMillis: Long,
    val durationSeconds: Long,
    val type: Int,
    val cachedName: String = "",
)

data class InstalledAppRecord(
    val packageName: String,
    val appName: String,
    val versionName: String,
    val versionCode: Long,
    val isUserApp: Boolean,
)

/**
 * Pure Kotlin serializers/parsers for Contacts (vCard 3.0), Calendars (iCalendar),
 * SMS (JSONL), Call Log (JSONL), and App List (JSONL).
 */
object BackupSerializers {

    fun toVCard(c: ContactRecord): String = buildString {
        appendLine("BEGIN:VCARD")
        appendLine("VERSION:3.0")
        appendLine("FN:${escapeV(c.displayName)}")
        c.phones.forEach { appendLine("TEL;TYPE=CELL:${it.trim()}") }
        c.emails.forEach { appendLine("EMAIL;TYPE=INTERNET:${it.trim()}") }
        appendLine("END:VCARD")
    }

    fun parseVCards(text: String): List<ContactRecord> {
        val out = mutableListOf<ContactRecord>()
        var name = ""
        val phones = mutableListOf<String>()
        val emails = mutableListOf<String>()
        var inCard = false
        for (rawLine in text.lineSequence()) {
            val line = rawLine.trim()
            when {
                line.equals("BEGIN:VCARD", ignoreCase = true) -> {
                    inCard = true
                    name = ""
                    phones.clear()
                    emails.clear()
                }
                line.equals("END:VCARD", ignoreCase = true) && inCard -> {
                    if (name.isNotEmpty() || phones.isNotEmpty() || emails.isNotEmpty()) {
                        out.add(ContactRecord(name.ifEmpty { phones.firstOrNull() ?: "Contact" }, phones.toList(), emails.toList()))
                    }
                    inCard = false
                }
                inCard && line.startsWith("FN:", ignoreCase = true) -> {
                    name = unescapeV(line.substring(3))
                }
                inCard && line.startsWith("TEL", ignoreCase = true) -> {
                    val idx = line.indexOf(':')
                    if (idx > 0 && idx + 1 < line.length) phones.add(line.substring(idx + 1).trim())
                }
                inCard && line.startsWith("EMAIL", ignoreCase = true) -> {
                    val idx = line.indexOf(':')
                    if (idx > 0 && idx + 1 < line.length) emails.add(line.substring(idx + 1).trim())
                }
            }
        }
        return out
    }

    fun toICalendar(events: List<CalendarEventRecord>): String = buildString {
        appendLine("BEGIN:VCALENDAR")
        appendLine("VERSION:2.0")
        appendLine("PRODID:-//NexoraOne Solution//NexoraOne Kit//EN")
        for (ev in events) {
            appendLine("BEGIN:VEVENT")
            appendLine("UID:${escapeV(ev.uid)}")
            appendLine("SUMMARY:${escapeV(ev.title)}")
            if (ev.description.isNotEmpty()) appendLine("DESCRIPTION:${escapeV(ev.description)}")
            if (ev.location.isNotEmpty()) appendLine("LOCATION:${escapeV(ev.location)}")
            appendLine("X-NEXORA-START-MS:${ev.startMillis}")
            appendLine("X-NEXORA-END-MS:${ev.endMillis}")
            appendLine("X-NEXORA-ALLDAY:${if (ev.allDay) 1 else 0}")
            appendLine("END:VEVENT")
        }
        appendLine("END:VCALENDAR")
    }

    fun parseICalendar(text: String): List<CalendarEventRecord> {
        val out = mutableListOf<CalendarEventRecord>()
        var inEvent = false
        var uid = ""
        var title = ""
        var desc = ""
        var loc = ""
        var startMs = 0L
        var endMs = 0L
        var allDay = false

        for (rawLine in text.lineSequence()) {
            val line = rawLine.trim()
            when {
                line.equals("BEGIN:VEVENT", ignoreCase = true) -> {
                    inEvent = true
                    uid = ""
                    title = ""
                    desc = ""
                    loc = ""
                    startMs = 0L
                    endMs = 0L
                    allDay = false
                }
                line.equals("END:VEVENT", ignoreCase = true) && inEvent -> {
                    out.add(CalendarEventRecord(uid, title, desc, loc, startMs, endMs, allDay))
                    inEvent = false
                }
                inEvent && line.startsWith("UID:") -> uid = unescapeV(line.substring(4))
                inEvent && line.startsWith("SUMMARY:") -> title = unescapeV(line.substring(8))
                inEvent && line.startsWith("DESCRIPTION:") -> desc = unescapeV(line.substring(12))
                inEvent && line.startsWith("LOCATION:") -> loc = unescapeV(line.substring(9))
                inEvent && line.startsWith("X-NEXORA-START-MS:") -> startMs = line.substring(18).toLongOrNull() ?: 0L
                inEvent && line.startsWith("X-NEXORA-END-MS:") -> endMs = line.substring(16).toLongOrNull() ?: 0L
                inEvent && line.startsWith("X-NEXORA-ALLDAY:") -> allDay = line.substring(16) == "1"
            }
        }
        return out
    }

    fun smsToJsonLine(s: SmsRecord): String = BackupJson.encodeFlatObject(
        mapOf(
            "address" to s.address,
            "body" to s.body,
            "dateMillis" to s.dateMillis,
            "type" to s.type,
            "read" to s.read,
        ),
    )

    fun smsFromJsonLine(line: String): SmsRecord {
        val m = BackupJson.decodeFlatObject(line)
        return SmsRecord(
            address = m["address"] as? String ?: "",
            body = m["body"] as? String ?: "",
            dateMillis = (m["dateMillis"] as? Number)?.toLong() ?: 0L,
            type = (m["type"] as? Number)?.toInt() ?: 1,
            read = (m["read"] as? Number)?.toInt() ?: 1,
        )
    }

    fun callLogToJsonLine(c: CallLogRecord): String = BackupJson.encodeFlatObject(
        mapOf(
            "number" to c.number,
            "dateMillis" to c.dateMillis,
            "durationSeconds" to c.durationSeconds,
            "type" to c.type,
            "cachedName" to c.cachedName,
        ),
    )

    fun callLogFromJsonLine(line: String): CallLogRecord {
        val m = BackupJson.decodeFlatObject(line)
        return CallLogRecord(
            number = m["number"] as? String ?: "",
            dateMillis = (m["dateMillis"] as? Number)?.toLong() ?: 0L,
            durationSeconds = (m["durationSeconds"] as? Number)?.toLong() ?: 0L,
            type = (m["type"] as? Number)?.toInt() ?: 1,
            cachedName = m["cachedName"] as? String ?: "",
        )
    }

    fun appToJsonLine(a: InstalledAppRecord): String = BackupJson.encodeFlatObject(
        mapOf(
            "packageName" to a.packageName,
            "appName" to a.appName,
            "versionName" to a.versionName,
            "versionCode" to a.versionCode,
            "isUserApp" to a.isUserApp,
        ),
    )

    private fun escapeV(s: String): String =
        s.replace("\\", "\\\\").replace("\n", "\\n").replace(",", "\\,").replace(";", "\\;")

    private fun unescapeV(s: String): String =
        s.replace("\\n", "\n").replace("\\,", ",").replace("\\;", ";").replace("\\\\", "\\")
}
