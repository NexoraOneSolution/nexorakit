package com.nexoraonesolution.nexorakit.backup

/**
 * Minimal, dependency-free JSON serializer and parser for [BackupManifest] and structured records.
 * Pure Kotlin so it runs identically on the JVM (unit tests) and Android without org.json stubs.
 */
object BackupJson {

    fun escape(value: String): String = buildString(value.length + 8) {
        for (c in value) {
            when (c) {
                '\\' -> append("\\\\")
                '"' -> append("\\\"")
                '\b' -> append("\\b")
                '\u000C' -> append("\\f")
                '\n' -> append("\\n")
                '\r' -> append("\\r")
                '\t' -> append("\\t")
                else -> if (c < ' ') append("\\u%04x".format(c.code)) else append(c)
            }
        }
    }

    fun encodeManifest(m: BackupManifest): String = buildString {
        append("{\n")
        append("  \"version\": ").append(m.version).append(",\n")
        append("  \"createdAtIso\": \"").append(escape(m.createdAtIso)).append("\",\n")
        append("  \"deviceModel\": \"").append(escape(m.deviceModel)).append("\",\n")
        append("  \"androidVersion\": \"").append(escape(m.androidVersion)).append("\",\n")
        append("  \"parts\": [\n")
        m.parts.forEachIndexed { pIdx, p ->
            append("    {\n")
            append("      \"id\": \"").append(escape(p.id)).append("\",\n")
            append("      \"label\": \"").append(escape(p.label)).append("\",\n")
            append("      \"itemCount\": ").append(p.itemCount).append(",\n")
            append("      \"totalBytes\": ").append(p.totalBytes).append(",\n")
            append("      \"entries\": [\n")
            p.entries.forEachIndexed { eIdx, e ->
                append("        {\"path\": \"").append(escape(e.path)).append("\"")
                append(", \"sizeBytes\": ").append(e.sizeBytes)
                append(", \"sha256\": \"").append(escape(e.sha256)).append("\"")
                if (e.mimeType != null) {
                    append(", \"mimeType\": \"").append(escape(e.mimeType)).append("\"")
                }
                append("}")
                if (eIdx < p.entries.lastIndex) append(",")
                append("\n")
            }
            append("      ]\n")
            append("    }")
            if (pIdx < m.parts.lastIndex) append(",")
            append("\n")
        }
        append("  ]\n")
        append("}")
    }

    @Suppress("UNCHECKED_CAST")
    fun decodeManifest(json: String): BackupManifest {
        val root = Parser(json).parseObject()
        val version = (root["version"] as Number).toInt()
        val createdAtIso = root["createdAtIso"] as String
        val deviceModel = root["deviceModel"] as String
        val androidVersion = root["androidVersion"] as String
        val rawParts = root["parts"] as List<Map<String, Any?>>
        val parts = rawParts.map { p ->
            val rawEntries = p["entries"] as List<Map<String, Any?>>
            BackupPartMeta(
                id = p["id"] as String,
                label = p["label"] as String,
                itemCount = (p["itemCount"] as Number).toInt(),
                totalBytes = (p["totalBytes"] as Number).toLong(),
                entries = rawEntries.map { e ->
                    BackupEntryMeta(
                        path = e["path"] as String,
                        sizeBytes = (e["sizeBytes"] as Number).toLong(),
                        sha256 = e["sha256"] as String,
                        mimeType = e["mimeType"] as String?,
                    )
                },
            )
        }
        return BackupManifest(version, createdAtIso, deviceModel, androidVersion, parts)
    }

    fun encodeFlatObject(fields: Map<String, Any?>): String = buildString {
        append("{")
        var first = true
        for ((k, v) in fields) {
            if (!first) append(",")
            first = false
            append("\"").append(escape(k)).append("\":")
            when (v) {
                null -> append("null")
                is Boolean, is Int, is Long, is Double -> append(v.toString())
                else -> append("\"").append(escape(v.toString())).append("\"")
            }
        }
        append("}")
    }

    fun decodeFlatObject(json: String): Map<String, Any?> = Parser(json).parseObject()

    private class Parser(private val s: String) {
        private var i = 0

        fun parseObject(): Map<String, Any?> {
            skipWs()
            expect('{')
            val map = linkedMapOf<String, Any?>()
            skipWs()
            if (peek() == '}') {
                i++
                return map
            }
            while (true) {
                skipWs()
                val key = parseString()
                skipWs()
                expect(':')
                skipWs()
                map[key] = parseValue()
                skipWs()
                when (peek()) {
                    ',' -> i++
                    '}' -> {
                        i++
                        return map
                    }
                    else -> throw IllegalArgumentException("Expected ',' or '}' at $i")
                }
            }
        }

        private fun parseArray(): List<Any?> {
            expect('[')
            val list = mutableListOf<Any?>()
            skipWs()
            if (peek() == ']') {
                i++
                return list
            }
            while (true) {
                skipWs()
                list.add(parseValue())
                skipWs()
                when (peek()) {
                    ',' -> i++
                    ']' -> {
                        i++
                        return list
                    }
                    else -> throw IllegalArgumentException("Expected ',' or ']' at $i")
                }
            }
        }

        private fun parseValue(): Any? {
            skipWs()
            return when (val c = peek()) {
                '{' -> parseObject()
                '[' -> parseArray()
                '"' -> parseString()
                't' -> { expectLiteral("true"); true }
                'f' -> { expectLiteral("false"); false }
                'n' -> { expectLiteral("null"); null }
                '-', in '0'..'9' -> parseNumber()
                else -> throw IllegalArgumentException("Unexpected char '$c' at $i")
            }
        }

        private fun parseString(): String {
            expect('"')
            val sb = StringBuilder()
            while (i < s.length) {
                val c = s[i++]
                when (c) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        if (i >= s.length) throw IllegalArgumentException("Unterminated escape")
                        when (val esc = s[i++]) {
                            '"', '\\', '/' -> sb.append(esc)
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (i + 4 > s.length) throw IllegalArgumentException("Bad unicode escape")
                                sb.append(s.substring(i, i + 4).toInt(16).toChar())
                                i += 4
                            }
                            else -> throw IllegalArgumentException("Unknown escape \\$esc")
                        }
                    }
                    else -> sb.append(c)
                }
            }
            throw IllegalArgumentException("Unterminated string")
        }

        private fun parseNumber(): Number {
            val start = i
            if (s[i] == '-') i++
            while (i < s.length && s[i] in '0'..'9') i++
            var isDouble = false
            if (i < s.length && s[i] == '.') {
                isDouble = true
                i++
                while (i < s.length && s[i] in '0'..'9') i++
            }
            if (i < s.length && (s[i] == 'e' || s[i] == 'E')) {
                isDouble = true
                i++
                if (i < s.length && (s[i] == '+' || s[i] == '-')) i++
                while (i < s.length && s[i] in '0'..'9') i++
            }
            val raw = s.substring(start, i)
            return if (isDouble) raw.toDouble() else raw.toLong()
        }

        private fun expectLiteral(lit: String) {
            if (!s.startsWith(lit, i)) throw IllegalArgumentException("Expected $lit at $i")
            i += lit.length
        }

        private fun expect(c: Char) {
            if (i >= s.length || s[i] != c) throw IllegalArgumentException("Expected '$c' at $i")
            i++
        }

        private fun peek(): Char {
            if (i >= s.length) throw IllegalArgumentException("Unexpected end of JSON")
            return s[i]
        }

        private fun skipWs() {
            while (i < s.length && s[i].isWhitespace()) i++
        }
    }
}
