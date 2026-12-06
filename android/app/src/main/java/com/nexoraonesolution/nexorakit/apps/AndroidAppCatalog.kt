package com.nexoraonesolution.nexorakit.apps

import com.nexoraonesolution.nexorakit.backup.BackupJson
import java.util.Locale

data class AndroidCatalogApp(
    val id: String,
    val name: String,
    val category: String,
    val description: String,
    val playId: String,
    val fdroidId: String,
    val officialApkUrl: String,
    val signingCertSha256: String,
    val officialDomain: String,
    val license: String,
) {
    val isNotOnPlayStore: Boolean get() = playId.isBlank()
    val packageId: String get() = fdroidId.ifBlank { playId }
}

object AndroidAppCatalog {

    fun parseJson(json: String): List<AndroidCatalogApp> {
        val trimmed = json.trim()
        require(trimmed.startsWith("[") && trimmed.endsWith("]")) { "Expected JSON array" }
        val inner = trimmed.substring(1, trimmed.length - 1).trim()
        if (inner.isEmpty()) return emptyList()

        val objects = splitTopLevelObjects(inner)
        return objects.map { objStr ->
            val m = BackupJson.decodeFlatObject(objStr)
            AndroidCatalogApp(
                id = m["id"] as? String ?: "",
                name = m["name"] as? String ?: "",
                category = m["category"] as? String ?: "",
                description = m["description"] as? String ?: "",
                playId = m["playId"] as? String ?: "",
                fdroidId = m["fdroidId"] as? String ?: "",
                officialApkUrl = m["officialApkUrl"] as? String ?: "",
                signingCertSha256 = m["signingCertSha256"] as? String ?: "",
                officialDomain = m["officialDomain"] as? String ?: "",
                license = m["license"] as? String ?: "",
            )
        }
    }

    fun filter(
        apps: List<AndroidCatalogApp>,
        query: String,
        category: String?,
        notOnPlayOnly: Boolean,
        installedPackages: Set<String>,
        installedOnly: Boolean,
    ): List<AndroidCatalogApp> {
        val q = query.trim().lowercase(Locale.US)
        return apps.filter { app ->
            if (notOnPlayOnly && !app.isNotOnPlayStore) return@filter false
            if (installedOnly && app.playId !in installedPackages && app.fdroidId !in installedPackages) return@filter false
            if (category != null && app.category != category) return@filter false
            if (q.isNotEmpty()) {
                val hay = "${app.name} ${app.description} ${app.category} ${app.fdroidId} ${app.playId}".lowercase(Locale.US)
                if (q !in hay) return@filter false
            }
            true
        }
    }

    fun verifySigningCertSha256(actualHex: String, expectedHex: String): Boolean {
        val expected = expectedHex.trim().lowercase(Locale.US)
        if (expected.isEmpty()) return true
        val actual = actualHex.trim().lowercase(Locale.US)
        return actual.length == 64 && actual == expected
    }

    fun isDirectApkUrl(url: String): Boolean =
        url.startsWith("https://", ignoreCase = true) &&
            url.substringBefore('?').lowercase(Locale.US).endsWith(".apk")

    private fun splitTopLevelObjects(content: String): List<String> {
        val out = mutableListOf<String>()
        var depth = 0
        var inString = false
        var escaped = false
        var start = -1
        for (i in content.indices) {
            val c = content[i]
            if (escaped) {
                escaped = false
                continue
            }
            if (c == '\\' && inString) {
                escaped = true
                continue
            }
            if (c == '"') {
                inString = !inString
                continue
            }
            if (inString) continue
            when (c) {
                '{' -> {
                    if (depth == 0) start = i
                    depth++
                }
                '}' -> {
                    depth--
                    if (depth == 0 && start >= 0) {
                        out.add(content.substring(start, i + 1))
                        start = -1
                    }
                }
            }
        }
        return out
    }
}
