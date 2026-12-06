package com.nexoraonesolution.nexorakit.ui.diagnostics

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.ToneGenerator
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.nfc.NfcAdapter
import android.os.BatteryManager
import android.os.Build
import android.telephony.TelephonyManager
import android.view.KeyEvent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.nexoraonesolution.nexorakit.checkup.Status
import com.nexoraonesolution.nexorakit.diagnostics.DiagnosticsRules
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import com.nexoraonesolution.nexorakit.ui.theme.StatusFail
import com.nexoraonesolution.nexorakit.ui.theme.StatusPass
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.Locale

@Composable
fun PassFailSkipRow(onDone: (Status, String) -> Unit, passDetail: String = "Working normally", failDetail: String = "Reported as not working") {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Button(
            onClick = { onDone(Status.PASS, passDetail) },
            colors = ButtonDefaults.buttonColors(containerColor = StatusPass),
            modifier = Modifier.weight(1f),
        ) { Text("Pass") }
        Button(
            onClick = { onDone(Status.FAIL, failDetail) },
            colors = ButtonDefaults.buttonColors(containerColor = StatusFail),
            modifier = Modifier.weight(1f),
        ) { Text("Fail") }
        OutlinedButton(onClick = { onDone(Status.UNKNOWN, "Skipped by user") }) { Text("Skip") }
    }
}

@Composable
private fun PermissionGate(
    permission: String,
    reason: String,
    onSkip: (String) -> Unit,
    content: @Composable () -> Unit,
) {
    val context = LocalContext.current
    var granted by remember(permission) {
        mutableStateOf(ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED)
    }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        granted = ok
    }
    if (granted) {
        content()
    } else {
        SectionCard("Permission needed") {
            Text(reason, style = MaterialTheme.typography.bodyMedium)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { launcher.launch(permission) }) { Text("Allow & start") }
                OutlinedButton(onClick = { onSkip("Skipped (permission not granted)") }) { Text("Skip") }
            }
        }
    }
}

@Composable
fun EarpieceTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    DisposableEffect(Unit) {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val prevMode = am?.mode ?: AudioManager.MODE_NORMAL
        val prevSpeaker = am?.isSpeakerphoneOn ?: true
        val gen = runCatching {
            am?.mode = AudioManager.MODE_IN_COMMUNICATION
            @Suppress("DEPRECATION")
            am?.isSpeakerphoneOn = false
            ToneGenerator(AudioManager.STREAM_VOICE_CALL, 70).also {
                it.startTone(ToneGenerator.TONE_CDMA_MED_L, 900)
            }
        }.getOrNull()
        onDispose {
            gen?.release()
            @Suppress("DEPRECATION")
            am?.isSpeakerphoneOn = prevSpeaker
            am?.mode = prevMode
        }
    }
    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard(title) {
            Text("Hold the phone to your ear. Did you hear the tone from the top earpiece?", style = MaterialTheme.typography.bodyMedium)
            PassFailSkipRow(onDone, "Earpiece tone heard clearly", "Earpiece silent or distorted")
        }
    }
}

@SuppressLint("MissingPermission")
@Composable
fun MicrophoneTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val scope = rememberCoroutineScope()
    var phase by remember { mutableStateOf("Ready to record 3 seconds of audio and play it back.") }
    var busy by remember { mutableStateOf(false) }
    var playedBack by remember { mutableStateOf(false) }

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        PermissionGate(
            permission = Manifest.permission.RECORD_AUDIO,
            reason = "Microphone access is needed only for this 3-second record-and-playback test.",
            onSkip = { onDone(Status.UNKNOWN, it) },
        ) {
            SectionCard(title) {
                Text(phase, style = MaterialTheme.typography.bodyMedium)
                Button(
                    enabled = !busy,
                    onClick = {
                        busy = true
                        phase = "Recording 3 seconds... speak into the mic."
                        scope.launch {
                            val ok = withContext(Dispatchers.IO) { recordAndPlayback3s() }
                            busy = false
                            playedBack = ok
                            phase = if (ok) "Playback finished. Did you hear your voice clearly?" else "Microphone hardware could not record."
                        }
                    },
                ) { Text(if (busy) "Working..." else "Record 3 s & play back") }
                if (playedBack) {
                    PassFailSkipRow(onDone, "3 s recorded and played back clearly", "Microphone recording failed or noisy")
                } else {
                    OutlinedButton(enabled = !busy, onClick = { onDone(Status.UNKNOWN, "Skipped by user") }) { Text("Skip") }
                }
            }
        }
    }
}

@SuppressLint("MissingPermission")
private fun recordAndPlayback3s(): Boolean {
    val rate = 16000
    val minBuf = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
    if (minBuf <= 0) return false
    val totalSamples = rate * 3
    val pcm = ShortArray(totalSamples)
    val recorder = AudioRecord(MediaRecorder.AudioSource.MIC, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, minBuf)
    if (recorder.state != AudioRecord.STATE_INITIALIZED) {
        recorder.release()
        return false
    }
    try {
        recorder.startRecording()
        var offset = 0
        while (offset < totalSamples) {
            val read = recorder.read(pcm, offset, minOf(1024, totalSamples - offset))
            if (read <= 0) break
            offset += read
        }
        recorder.stop()
    } finally {
        recorder.release()
    }

    val trackBuf = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
    val track = AudioTrack.Builder()
        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
        .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
        .setBufferSizeInBytes(maxOf(trackBuf, pcm.size * 2))
        .setTransferMode(AudioTrack.MODE_STATIC)
        .build()
    return try {
        track.write(pcm, 0, pcm.size)
        track.play()
        Thread.sleep(3100)
        true
    } finally {
        track.release()
    }
}

@Composable
fun CameraPreviewTest(modifier: Modifier, title: String, front: Boolean, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val selector = if (front) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
    var unavailable by remember { mutableStateOf(false) }

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        PermissionGate(
            permission = Manifest.permission.CAMERA,
            reason = "Camera access is needed only to show a live preview for this camera test.",
            onSkip = { onDone(Status.UNKNOWN, it) },
        ) {
            SectionCard(title) {
                if (unavailable) {
                    Text("This camera is not present on this device.", style = MaterialTheme.typography.bodyMedium)
                    OutlinedButton(onClick = { onDone(Status.UNKNOWN, "Not present on device") }) { Text("Skip") }
                } else {
                    AndroidView(
                        modifier = Modifier.fillMaxWidth().height(260.dp),
                        factory = { ctx ->
                            val view = PreviewView(ctx)
                            val future = ProcessCameraProvider.getInstance(ctx)
                            future.addListener(
                                {
                                    try {
                                        val provider = future.get()
                                        if (!provider.hasCamera(selector)) {
                                            unavailable = true
                                            return@addListener
                                        }
                                        val preview = Preview.Builder().build().also { it.surfaceProvider = view.surfaceProvider }
                                        provider.unbindAll()
                                        provider.bindToLifecycle(lifecycleOwner, selector, preview)
                                    } catch (_: Exception) {
                                        unavailable = true
                                    }
                                },
                                ContextCompat.getMainExecutor(ctx),
                            )
                            view
                        },
                    )
                    Text("Does the camera preview look clear and sharp?", style = MaterialTheme.typography.bodyMedium)
                    PassFailSkipRow(onDone, "${if (front) "Front" else "Back"} camera preview OK", "${if (front) "Front" else "Back"} camera blurry or blank")
                }
            }
        }
    }
}

@Composable
fun SensorsTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val readings = remember { mutableStateMapOf<String, String>() }
    val sensorTypes = remember {
        listOf(
            Sensor.TYPE_ACCELEROMETER to "Accelerometer",
            Sensor.TYPE_GYROSCOPE to "Gyroscope",
            Sensor.TYPE_PROXIMITY to "Proximity",
            Sensor.TYPE_LIGHT to "Light",
            Sensor.TYPE_MAGNETIC_FIELD to "Compass",
            Sensor.TYPE_PRESSURE to "Barometer",
        )
    }

    DisposableEffect(Unit) {
        val sm = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val registered = mutableListOf<SensorEventListener>()
        sensorTypes.forEach { (type, name) ->
            val sensor = sm?.getDefaultSensor(type)
            if (sensor == null) {
                readings[name] = "Not present on this phone"
            } else {
                readings[name] = "Waiting for reading..."
                val listener = object : SensorEventListener {
                    override fun onSensorChanged(event: SensorEvent) {
                        readings[name] = event.values.take(3).joinToString(", ") { "%.2f".format(Locale.US, it) }
                    }

                    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
                }
                sm.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_UI)
                registered.add(listener)
            }
        }
        onDispose {
            registered.forEach { sm?.unregisterListener(it) }
        }
    }

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard(title) {
            sensorTypes.forEach { (_, name) ->
                Text("$name: ${readings[name] ?: "—"}", style = MaterialTheme.typography.bodyMedium)
            }
            PassFailSkipRow(onDone, "Sensors reporting live values", "One or more sensors stuck or missing")
        }
    }
}

@Composable
fun VolumeButtonsTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    var upPressed by remember { mutableStateOf(false) }
    var downPressed by remember { mutableStateOf(false) }
    val focusRequester = remember { FocusRequester() }

    LaunchedEffect(Unit) { focusRequester.requestFocus() }

    Column(
        modifier
            .fillMaxSize()
            .padding(16.dp)
            .focusRequester(focusRequester)
            .focusable()
            .onKeyEvent { ev ->
                if (ev.nativeKeyEvent.action == KeyEvent.ACTION_DOWN) {
                    when (ev.nativeKeyEvent.keyCode) {
                        KeyEvent.KEYCODE_VOLUME_UP -> { upPressed = true; true }
                        KeyEvent.KEYCODE_VOLUME_DOWN -> { downPressed = true; true }
                        else -> false
                    }
                } else false
            },
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SectionCard(title) {
            Text("Press both Volume Up and Volume Down buttons.", style = MaterialTheme.typography.bodyMedium)
            Text("Volume Up: ${if (upPressed) "Detected" else "Waiting..."}", style = MaterialTheme.typography.bodyMedium)
            Text("Volume Down: ${if (downPressed) "Detected" else "Waiting..."}", style = MaterialTheme.typography.bodyMedium)
            PassFailSkipRow(onDone, "Volume Up & Down detected", "Volume button did not respond")
        }
    }
}

@Composable
fun BiometricsTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val bm = remember { BiometricManager.from(context) }
    val code = remember {
        bm.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.BIOMETRIC_WEAK)
    }
    val (status, msg) = when (code) {
        BiometricManager.BIOMETRIC_SUCCESS -> Status.PASS to "Biometric hardware ready (fingerprint/face enrolled)"
        BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> Status.PASS to "Biometric hardware present (no fingerprint/face enrolled)"
        BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE -> Status.UNKNOWN to "No biometric hardware on this device"
        BiometricManager.BIOMETRIC_ERROR_HW_UNAVAILABLE -> Status.FAIL to "Biometric hardware currently unavailable"
        else -> Status.UNKNOWN to "Biometric status code $code"
    }
    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard(title) {
            Text(msg, style = MaterialTheme.typography.bodyMedium)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { onDone(status, msg) }) { Text("Save result") }
                OutlinedButton(onClick = { onDone(Status.UNKNOWN, "Skipped by user") }) { Text("Skip") }
            }
        }
    }
}

@Composable
fun WifiTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
    val connected = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
    val msg = if (connected) "Connected to Wi-Fi" else "Wi-Fi not currently connected"

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard(title) {
            Text(msg, style = MaterialTheme.typography.bodyMedium)
            PassFailSkipRow(onDone, msg, "Wi-Fi failed to connect")
        }
    }
}

@SuppressLint("MissingPermission")
@Composable
fun BluetoothTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (adapter == null) {
            SectionCard(title) {
                Text("No Bluetooth adapter on this device.", style = MaterialTheme.typography.bodyMedium)
                OutlinedButton(onClick = { onDone(Status.UNKNOWN, "Bluetooth not present") }) { Text("Skip") }
            }
        } else {
            val content: @Composable () -> Unit = {
                val enabled = adapter.isEnabled
                val msg = if (enabled) "Bluetooth adapter ready (${adapter.name ?: "Unnamed"})" else "Bluetooth adapter present (turned off)"
                SectionCard(title) {
                    Text(msg, style = MaterialTheme.typography.bodyMedium)
                    PassFailSkipRow(onDone, msg, "Bluetooth adapter error")
                }
            }
            if (Build.VERSION.SDK_INT >= 31) {
                PermissionGate(
                    permission = Manifest.permission.BLUETOOTH_CONNECT,
                    reason = "Bluetooth permission is needed only to read your Bluetooth adapter status.",
                    onSkip = { onDone(Status.UNKNOWN, it) },
                    content = content,
                )
            } else {
                content()
            }
        }
    }
}

@SuppressLint("MissingPermission")
@Composable
fun GpsTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    var fixText by remember { mutableStateOf("Waiting for GPS fix...") }

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        PermissionGate(
            permission = Manifest.permission.ACCESS_FINE_LOCATION,
            reason = "Location access is needed only to check whether GPS receives a satellite fix.",
            onSkip = { onDone(Status.UNKNOWN, it) },
        ) {
            DisposableEffect(Unit) {
                val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                val listener = LocationListener { loc ->
                    fixText = "Fix: %.5f, %.5f (±%.0f m)".format(Locale.US, loc.latitude, loc.longitude, loc.accuracy)
                }
                val hasGps = lm?.allProviders?.contains(LocationManager.GPS_PROVIDER) == true
                if (!hasGps) {
                    fixText = "No GPS receiver on this device."
                } else {
                    runCatching {
                        lm?.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, listener)
                    }
                }
                onDispose { lm?.removeUpdates(listener) }
            }
            SectionCard(title) {
                Text(fixText, style = MaterialTheme.typography.bodyMedium)
                PassFailSkipRow(onDone, fixText, "No GPS fix received")
            }
        }
    }
}

@Composable
fun NfcTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val nfc = NfcAdapter.getDefaultAdapter(context)
    val (status, msg) = when {
        nfc == null -> Status.UNKNOWN to "NFC not present on this device"
        nfc.isEnabled -> Status.PASS to "NFC hardware present and enabled"
        else -> Status.WARN to "NFC hardware present (currently turned off)"
    }
    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard(title) {
            Text(msg, style = MaterialTheme.typography.bodyMedium)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { onDone(status, msg) }) { Text("Save result") }
                OutlinedButton(onClick = { onDone(Status.UNKNOWN, "Skipped by user") }) { Text("Skip") }
            }
        }
    }
}

@SuppressLint("MissingPermission")
@Composable
fun SimSignalTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val tm = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (tm == null) {
            SectionCard(title) {
                Text("No cellular modem on this device.", style = MaterialTheme.typography.bodyMedium)
                OutlinedButton(onClick = { onDone(Status.UNKNOWN, "No cellular hardware") }) { Text("Skip") }
            }
        } else {
            PermissionGate(
                permission = Manifest.permission.READ_PHONE_STATE,
                reason = "Phone state permission is needed only to read your SIM and carrier status.",
                onSkip = { onDone(Status.UNKNOWN, it) },
            ) {
                val simReady = tm.simState == TelephonyManager.SIM_STATE_READY
                val carrier = tm.networkOperatorName.ifBlank { "No carrier" }
                val level = if (Build.VERSION.SDK_INT >= 28) tm.signalStrength?.level else null
                val msg = if (simReady) {
                    "SIM ready · $carrier" + (level?.let { " · Signal $it/4" } ?: "")
                } else {
                    "No active SIM (state ${tm.simState})"
                }
                SectionCard(title) {
                    Text(msg, style = MaterialTheme.typography.bodyMedium)
                    PassFailSkipRow(onDone, msg, "SIM or signal problem")
                }
            }
        }
    }
}

@Composable
fun ChargingTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val bm = context.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
    val sticky = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    val plugged = when (sticky?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) {
        BatteryManager.BATTERY_PLUGGED_AC -> "AC"
        BatteryManager.BATTERY_PLUGGED_USB -> "USB"
        BatteryManager.BATTERY_PLUGGED_WIRELESS -> "Wireless"
        else -> "Unplugged"
    }
    val currentUa = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)
    val currentMa = currentUa?.takeIf { it != Int.MIN_VALUE }?.let { it / 1000 }
    val (status, msg) = DiagnosticsRules.evaluateCharging(plugged, currentMa)

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard(title) {
            Text(msg, style = MaterialTheme.typography.bodyMedium)
            PassFailSkipRow(onDone, msg, "Charger not detected")
        }
    }
}

@Composable
fun HeadphoneJackTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    var wired by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        while (true) {
            val devs = am?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
            wired = devs.any {
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                    it.type == AudioDeviceInfo.TYPE_USB_HEADSET
            }
            delay(600)
        }
    }

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard(title) {
            Text(
                if (wired) "Wired / USB headset detected." else "Plug in wired headphones to test detection (or Skip if your phone has no jack).",
                style = MaterialTheme.typography.bodyMedium,
            )
            PassFailSkipRow(onDone, if (wired) "Wired headset detected" else "Tested", "Headphone jack did not detect headset")
        }
    }
}

@Composable
fun StorageSpeedTest(modifier: Modifier, title: String, onDone: (Status, String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var running by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<Pair<Status, String>?>(null) }

    Column(modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SectionCard(title) {
            Text("Writes and reads a temporary 8 MB file in cacheDir, then deletes it.", style = MaterialTheme.typography.bodyMedium)
            Button(
                enabled = !running,
                onClick = {
                    running = true
                    scope.launch {
                        val res = withContext(Dispatchers.IO) { benchmarkStorage(context.cacheDir) }
                        running = false
                        result = res
                    }
                },
            ) { Text(if (running) "Benchmarking..." else "Run speed test") }

            if (result != null) {
                val (s, msg) = result!!
                Text(msg, style = MaterialTheme.typography.bodyMedium)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { onDone(s, msg) }) { Text("Save result") }
                    OutlinedButton(onClick = { onDone(Status.UNKNOWN, "Skipped by user") }) { Text("Skip") }
                }
            } else {
                OutlinedButton(enabled = !running, onClick = { onDone(Status.UNKNOWN, "Skipped by user") }) { Text("Skip") }
            }
        }
    }
}

private fun benchmarkStorage(cacheDir: File): Pair<Status, String> {
    val tmp = File(cacheDir, "nexora_speed_test.bin")
    val bytes = 8 * 1024 * 1024
    val buf = ByteArray(64 * 1024) { 0x5A }
    return try {
        val wStart = System.nanoTime()
        FileOutputStream(tmp).use { out ->
            var written = 0
            while (written < bytes) {
                out.write(buf)
                written += buf.size
            }
            out.fd.sync()
        }
        val wSec = (System.nanoTime() - wStart) / 1_000_000_000.0
        val writeMbps = 8.0 / maxOf(wSec, 0.001)

        val rStart = System.nanoTime()
        FileInputStream(tmp).use { input ->
            while (input.read(buf) > 0) { /* read */ }
        }
        val rSec = (System.nanoTime() - rStart) / 1_000_000_000.0
        val readMbps = 8.0 / maxOf(rSec, 0.001)

        DiagnosticsRules.evaluateStorageSpeed(writeMbps, readMbps)
    } finally {
        tmp.delete()
    }
}
