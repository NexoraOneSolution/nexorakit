package com.nexoraonesolution.nexorakit.diagnostics

import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.location.LocationManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.nfc.NfcAdapter
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Vibrator
import android.os.VibratorManager
import android.telephony.TelephonyManager
import androidx.biometric.BiometricManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.Collections

/**
 * Reads everything the automatic test run needs. Asks for no permissions and shows nothing:
 * it only uses information Android gives every app. Takes about two seconds (sensor sampling
 * and an 8 MB storage test).
 */
object AutoProbe {
    private val SENSORS = listOf(
        Sensor.TYPE_ACCELEROMETER to "Accelerometer",
        Sensor.TYPE_GYROSCOPE to "Gyroscope",
        Sensor.TYPE_MAGNETIC_FIELD to "Compass",
        Sensor.TYPE_PROXIMITY to "Proximity",
        Sensor.TYPE_LIGHT to "Light",
        Sensor.TYPE_PRESSURE to "Barometer",
    )

    suspend fun read(context: Context): AutoFacts {
        val pm = context.packageManager
        val am = context.getSystemService(AudioManager::class.java)
        val outputs = runCatching { am?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty().map { it.type } }.getOrDefault(emptyList())
        val inputs = runCatching { am?.getDevices(AudioManager.GET_DEVICES_INPUTS).orEmpty().map { it.type } }.getOrDefault(emptyList())

        val cameras = runCatching {
            val cm = context.getSystemService(CameraManager::class.java)
            cm?.cameraIdList.orEmpty().map { cm!!.getCameraCharacteristics(it) }
        }.getOrDefault(emptyList())
        fun facing(f: Int) = cameras.any { it.get(CameraCharacteristics.LENS_FACING) == f }

        val sm = context.getSystemService(SensorManager::class.java)
        val present = SENSORS.associate { (type, name) -> name to (sm?.getDefaultSensor(type) != null) }
        val live = sampleSensors(sm)

        val caps = runCatching {
            val cm = context.getSystemService(ConnectivityManager::class.java)
            cm?.getNetworkCapabilities(cm.activeNetwork)
        }.getOrNull()

        val bluetooth = runCatching { context.getSystemService(BluetoothManager::class.java)?.adapter }.getOrNull()
        val lm = context.getSystemService(LocationManager::class.java)
        val tm = if (pm.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)) context.getSystemService(TelephonyManager::class.java) else null

        val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val plugged = when (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) {
            BatteryManager.BATTERY_PLUGGED_AC -> "AC"
            BatteryManager.BATTERY_PLUGGED_USB -> "USB"
            BatteryManager.BATTERY_PLUGGED_WIRELESS -> "Wireless"
            else -> "Unplugged"
        }
        val currentUa = context.getSystemService(BatteryManager::class.java)?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)
        val (write, read) = withContext(Dispatchers.IO) { storageSpeed(context.cacheDir) } ?: (null to null)

        return AutoFacts(
            vibrator = vibrator(context),
            speaker = AudioDeviceInfo.TYPE_BUILTIN_SPEAKER in outputs,
            earpiece = AudioDeviceInfo.TYPE_BUILTIN_EARPIECE in outputs,
            microphone = AudioDeviceInfo.TYPE_BUILTIN_MIC in inputs || pm.hasSystemFeature(PackageManager.FEATURE_MICROPHONE),
            flash = cameras.any { it.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true },
            backCamera = facing(CameraCharacteristics.LENS_FACING_BACK),
            frontCamera = facing(CameraCharacteristics.LENS_FACING_FRONT),
            sensorsPresent = present,
            sensorsLive = live,
            biometric = biometric(context),
            wifiConnected = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true,
            bluetoothOn = bluetooth?.let { runCatching { it.isEnabled }.getOrDefault(false) },
            gpsPresent = lm?.allProviders?.contains(LocationManager.GPS_PROVIDER) == true,
            locationOn = runCatching { lm?.isProviderEnabled(LocationManager.GPS_PROVIDER) == true }.getOrDefault(false),
            nfcOn = NfcAdapter.getDefaultAdapter(context)?.isEnabled,
            simReady = tm?.let { it.simState == TelephonyManager.SIM_STATE_READY },
            carrier = tm?.networkOperatorName.orEmpty(),
            signalLevel = if (Build.VERSION.SDK_INT >= 28) runCatching { tm?.signalStrength?.level }.getOrNull() else null,
            pluggedLabel = plugged,
            currentMa = currentUa?.takeIf { it != Int.MIN_VALUE && it != 0 }?.let { it / 1000 },
            wiredHeadset = outputs.any {
                it == AudioDeviceInfo.TYPE_WIRED_HEADSET || it == AudioDeviceInfo.TYPE_WIRED_HEADPHONES || it == AudioDeviceInfo.TYPE_USB_HEADSET
            },
            writeMbps = write,
            readMbps = read,
        )
    }

    /** Listens to the motion sensors for 1.5 s and returns the names that sent a reading. */
    private suspend fun sampleSensors(sm: SensorManager?): Set<String> {
        if (sm == null) return emptySet()
        val seen = Collections.synchronizedSet(mutableSetOf<String>())
        val handler = Handler(Looper.getMainLooper())
        val listeners = SENSORS.mapNotNull { (type, name) ->
            val sensor = sm.getDefaultSensor(type) ?: return@mapNotNull null
            object : SensorEventListener {
                override fun onSensorChanged(event: SensorEvent) { seen.add(name) }
                override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
            }.also { sm.registerListener(it, sensor, SensorManager.SENSOR_DELAY_UI, handler) }
        }
        delay(1500)
        listeners.forEach { sm.unregisterListener(it) }
        return seen.toSet()
    }

    private fun vibrator(context: Context): Boolean {
        val v: Vibrator? = if (Build.VERSION.SDK_INT >= 31) {
            context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Vibrator::class.java)
        }
        return v?.hasVibrator() == true
    }

    private fun biometric(context: Context): BiometricState =
        when (
            runCatching {
                BiometricManager.from(context).canAuthenticate(
                    BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.BIOMETRIC_WEAK,
                )
            }.getOrDefault(-1)
        ) {
            BiometricManager.BIOMETRIC_SUCCESS -> BiometricState.READY
            BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> BiometricState.NOT_ENROLLED
            BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE -> BiometricState.NONE
            BiometricManager.BIOMETRIC_ERROR_HW_UNAVAILABLE -> BiometricState.UNAVAILABLE
            else -> BiometricState.UNKNOWN
        }

    /** Writes and reads an 8 MB temporary file. Returns MB/s (write, read), or null if it failed. */
    private fun storageSpeed(cacheDir: File): Pair<Double, Double>? {
        val tmp = File(cacheDir, "nexora_auto_speed.bin")
        val buf = ByteArray(64 * 1024) { 0x5A }
        val total = 8 * 1024 * 1024
        return try {
            val w0 = System.nanoTime()
            FileOutputStream(tmp).use { out ->
                var written = 0
                while (written < total) { out.write(buf); written += buf.size }
                out.fd.sync()
            }
            val write = 8.0 / maxOf((System.nanoTime() - w0) / 1e9, 0.001)
            val r0 = System.nanoTime()
            FileInputStream(tmp).use { input -> while (input.read(buf) > 0) Unit }
            val read = 8.0 / maxOf((System.nanoTime() - r0) / 1e9, 0.001)
            write to read
        } catch (e: Exception) {
            null
        } finally {
            tmp.delete()
        }
    }
}
