package com.nexoraonesolution.nexorakit.storage

import android.content.Context
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Cleaner state that outlives the Cleaner tab: a scan keeps running when the user switches tabs,
 * and the results are still there when they come back. The last media scan is also kept in the
 * app's private storage, so the next app start shows it at once and refreshes it quietly.
 */
object CleanerSession {
    /** Scans run here, not in the screen's scope, so leaving the tab does not cancel them. */
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** Results older than this are re-scanned in the background when the tab opens. */
    const val STALE_AFTER_MS = 30 * 60 * 1000L

    var items by mutableStateOf<List<CleanerItem>>(emptyList())
    var selectedIds by mutableStateOf(emptySet<String>())
    var selectedFilter by mutableStateOf<CleanerCategory?>(null)
    var selectedTree by mutableStateOf<Uri?>(null)
    var selectedTreeCanWrite by mutableStateOf<Boolean?>(null)
    var scanRunning by mutableStateOf(false)
    var hasScanned by mutableStateOf(false)
    var scanError by mutableStateOf<String?>(null)
    var scanNote by mutableStateOf<String?>(null)
    var unreadablePhotos by mutableIntStateOf(0)
    var scanProgress by mutableStateOf<Pair<Int, Int>?>(null)
    var lastMediaScanAt by mutableLongStateOf(0L)
    var appStorage by mutableStateOf<List<AppStorageInfo>>(emptyList())
    var appStorageError by mutableStateOf<String?>(null)
    var appStorageNote by mutableStateOf<String?>(null)
    var loadingApps by mutableStateOf(false)

    private var restored = false
    private const val CACHE_FILE = "cleaner-last-scan.json"
    private const val CACHE_VERSION = 1

    /** Loads the last saved media scan once per app run. Returns true if something was restored. Call on IO. */
    fun restoreOnce(context: Context): Boolean {
        if (restored) return false
        restored = true
        if (hasScanned) return false
        val saved = runCatching { decode(File(context.filesDir, CACHE_FILE).readText()) }.getOrNull() ?: return false
        items = saved.items
        unreadablePhotos = saved.unreadablePhotos
        lastMediaScanAt = saved.scannedAt
        hasScanned = true
        return true
    }

    fun isStale(nowMillis: Long = System.currentTimeMillis()) =
        lastMediaScanAt == 0L || nowMillis - lastMediaScanAt > STALE_AFTER_MS

    /** Saves the media-scan part of the results (folder results need the folder permission each time). Call on IO. */
    fun save(context: Context) {
        val media = items.filter { it.source == CleanerSource.MEDIA_STORE }
        runCatching {
            File(context.filesDir, CACHE_FILE).writeText(encode(SavedScan(media, unreadablePhotos, lastMediaScanAt)))
        }
    }

    data class SavedScan(val items: List<CleanerItem>, val unreadablePhotos: Int, val scannedAt: Long)

    fun encode(scan: SavedScan): String = JSONObject()
        .put("v", CACHE_VERSION)
        .put("scannedAt", scan.scannedAt)
        .put("unreadablePhotos", scan.unreadablePhotos)
        .put("items", JSONArray().apply {
            scan.items.forEach { i ->
                put(
                    JSONObject()
                        .put("id", i.id)
                        .put("uri", i.uri)
                        .put("name", i.name)
                        .put("size", i.sizeBytes)
                        .put("modified", i.modifiedEpochSeconds)
                        .put("categories", JSONArray(i.categories.map { it.name }))
                        .put("source", i.source.name)
                        .put("keep", i.keepRecommended),
                )
            }
        })
        .toString()

    fun decode(text: String): SavedScan? {
        val o = JSONObject(text)
        if (o.optInt("v") != CACHE_VERSION) return null
        val arr = o.optJSONArray("items") ?: JSONArray()
        val items = (0 until arr.length()).mapNotNull { n ->
            val i = arr.optJSONObject(n) ?: return@mapNotNull null
            val cats = i.optJSONArray("categories") ?: JSONArray()
            CleanerItem(
                id = i.optString("id").ifEmpty { return@mapNotNull null },
                uri = i.optString("uri").ifEmpty { return@mapNotNull null },
                name = i.optString("name"),
                sizeBytes = i.optLong("size"),
                modifiedEpochSeconds = i.optLong("modified"),
                categories = (0 until cats.length()).mapNotNull { c ->
                    runCatching { CleanerCategory.valueOf(cats.getString(c)) }.getOrNull()
                }.toSet(),
                source = runCatching { CleanerSource.valueOf(i.optString("source")) }.getOrNull() ?: return@mapNotNull null,
                keepRecommended = i.optBoolean("keep"),
            )
        }
        return SavedScan(items, o.optInt("unreadablePhotos"), o.optLong("scannedAt"))
    }
}
