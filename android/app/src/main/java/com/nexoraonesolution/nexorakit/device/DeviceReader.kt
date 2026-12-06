package com.nexoraonesolution.nexorakit.device

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorManager
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.os.StatFs
import androidx.core.content.ContextCompat
import com.nexoraonesolution.nexorakit.checkup.BatteryHealth
import com.nexoraonesolution.nexorakit.checkup.DeviceSnapshot

data class BatteryReading(
    val percent: Int?,
    val health: BatteryHealth,
    val tempC: Float?,
    val voltageMv: Int?,
    val charging: Boolean,
    val plugged: String,
    val technology: String?,
    val cycles: Int?,
)

data class DeviceInfo(
    val name: String,
    val androidVersion: String,
    val sdkInt: Int,
    val securityPatch: String,
    val chip: String,
    val cpuCores: Int,
    val abis: String,
    val screen: String,
    val ramTotalBytes: Long,
    val ramAvailableBytes: Long,
    val lowMemory: Boolean,
    val storageTotalBytes: Long,
    val storageFreeBytes: Long,
    val thermalStatus: Int?,
    val battery: BatteryReading,
    val sensorCount: Int,
    val features: List<String>,
) {
    fun toSnapshot() = DeviceSnapshot(
        batteryHealth = battery.health,
        batteryTempC = battery.tempC,
        batteryCycles = battery.cycles,
        storageFreeBytes = storageFreeBytes,
        storageTotalBytes = storageTotalBytes,
        ramAvailableBytes = ramAvailableBytes,
        ramTotalBytes = ramTotalBytes,
        lowMemory = lowMemory,
        thermalStatus = thermalStatus,
        sdkInt = sdkInt,
    )
}

/** Reads the phone's details. Read-only and needs no permissions. */
object DeviceReader {

    fun read(context: Context): DeviceInfo {
        val am = context.getSystemService(ActivityManager::class.java)
        val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val stat = StatFs(Environment.getDataDirectory().path)
        val metrics = context.resources.displayMetrics
        val thermal = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            context.getSystemService(PowerManager::class.java)?.currentThermalStatus
        } else {
            null
        }
        val sensors = context.getSystemService(SensorManager::class.java)?.getSensorList(Sensor.TYPE_ALL).orEmpty()

        return DeviceInfo(
            name = deviceName(),
            androidVersion = Build.VERSION.RELEASE ?: "?",
            sdkInt = Build.VERSION.SDK_INT,
            securityPatch = Build.VERSION.SECURITY_PATCH ?: "",
            chip = chipName(),
            cpuCores = Runtime.getRuntime().availableProcessors(),
            abis = Build.SUPPORTED_ABIS.joinToString(", "),
            screen = "${metrics.widthPixels} × ${metrics.heightPixels} px, ${metrics.densityDpi} dpi",
            ramTotalBytes = mem.totalMem,
            ramAvailableBytes = mem.availMem,
            lowMemory = mem.lowMemory,
            storageTotalBytes = stat.totalBytes,
            storageFreeBytes = stat.availableBytes,
            thermalStatus = thermal,
            battery = readBattery(context),
            sensorCount = sensors.size,
            features = features(context.packageManager),
        )
    }

    fun readBattery(context: Context): BatteryReading {
        // ACTION_BATTERY_CHANGED is sticky: passing a null receiver just returns the last value.
        val i: Intent? = ContextCompat.registerReceiver(
            context, null, IntentFilter(Intent.ACTION_BATTERY_CHANGED), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        val level = i?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = i?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val status = i?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val pluggedCode = i?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
        val temp = i?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE) ?: Int.MIN_VALUE
        val volt = i?.getIntExtra(BatteryManager.EXTRA_VOLTAGE, -1) ?: -1
        val cycles = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            i?.getIntExtra(BatteryManager.EXTRA_CYCLE_COUNT, -1)?.takeIf { it >= 0 }
        } else {
            null
        }
        return BatteryReading(
            percent = if (level >= 0 && scale > 0) level * 100 / scale else null,
            health = mapHealth(i?.getIntExtra(BatteryManager.EXTRA_HEALTH, 0) ?: 0),
            tempC = if (temp != Int.MIN_VALUE) temp / 10f else null,
            voltageMv = volt.takeIf { it > 0 },
            charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL,
            plugged = when (pluggedCode) {
                BatteryManager.BATTERY_PLUGGED_AC -> "Charger"
                BatteryManager.BATTERY_PLUGGED_USB -> "USB"
                BatteryManager.BATTERY_PLUGGED_WIRELESS -> "Wireless"
                else -> "Not plugged in"
            },
            technology = i?.getStringExtra(BatteryManager.EXTRA_TECHNOLOGY),
            cycles = cycles,
        )
    }

    fun mapHealth(code: Int): BatteryHealth = when (code) {
        BatteryManager.BATTERY_HEALTH_GOOD -> BatteryHealth.GOOD
        BatteryManager.BATTERY_HEALTH_OVERHEAT -> BatteryHealth.OVERHEAT
        BatteryManager.BATTERY_HEALTH_DEAD -> BatteryHealth.DEAD
        BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> BatteryHealth.OVER_VOLTAGE
        BatteryManager.BATTERY_HEALTH_UNSPECIFIED_FAILURE -> BatteryHealth.FAILURE
        BatteryManager.BATTERY_HEALTH_COLD -> BatteryHealth.COLD
        else -> BatteryHealth.UNKNOWN
    }

    private fun deviceName(): String {
        val maker = Build.MANUFACTURER.orEmpty().replaceFirstChar { it.uppercase() }
        val model = Build.MODEL.orEmpty()
        return if (model.startsWith(maker, ignoreCase = true)) model else "$maker $model".trim()
    }

    private fun chipName(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && Build.SOC_MODEL != Build.UNKNOWN) {
            "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}".trim()
        } else {
            Build.HARDWARE.orEmpty()
        }

    private fun features(pm: PackageManager): List<String> = listOf(
        PackageManager.FEATURE_CAMERA_ANY to "Camera",
        PackageManager.FEATURE_CAMERA_FLASH to "Flash",
        PackageManager.FEATURE_FINGERPRINT to "Fingerprint",
        PackageManager.FEATURE_NFC to "NFC",
        PackageManager.FEATURE_BLUETOOTH to "Bluetooth",
        PackageManager.FEATURE_WIFI to "Wi-Fi",
        PackageManager.FEATURE_LOCATION_GPS to "GPS",
        PackageManager.FEATURE_TELEPHONY to "Mobile network",
        PackageManager.FEATURE_TOUCHSCREEN_MULTITOUCH to "Multi-touch",
    ).filter { pm.hasSystemFeature(it.first) }.map { it.second }
}
