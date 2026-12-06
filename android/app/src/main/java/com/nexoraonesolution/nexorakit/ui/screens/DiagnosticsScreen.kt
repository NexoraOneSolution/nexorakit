package com.nexoraonesolution.nexorakit.ui.screens

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.activity.compose.rememberLauncherForActivityResult as rememberPermissionLauncher
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Status
import com.nexoraonesolution.nexorakit.diagnostics.ActiveProbe
import com.nexoraonesolution.nexorakit.diagnostics.AutoChecks
import com.nexoraonesolution.nexorakit.diagnostics.AutoProbe
import com.nexoraonesolution.nexorakit.ui.components.ResultRow
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import com.nexoraonesolution.nexorakit.ui.diagnostics.BiometricsTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.BluetoothTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.CameraPreviewTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.ChargingTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.DiagnosticsReportCard
import com.nexoraonesolution.nexorakit.ui.diagnostics.EarpieceTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.GpsTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.HeadphoneJackTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.MicrophoneTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.NfcTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.SensorsTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.SimSignalTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.StorageSpeedTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.VolumeButtonsTest
import com.nexoraonesolution.nexorakit.ui.diagnostics.WifiTest
import com.nexoraonesolution.nexorakit.ui.theme.BrandOrange
import com.nexoraonesolution.nexorakit.ui.theme.StatusFail
import com.nexoraonesolution.nexorakit.ui.theme.StatusPass
import kotlinx.coroutines.launch

enum class HardwareTest(val title: String, val description: String, val fullScreen: Boolean) {
    SCREEN("Screen colours", "Shows solid colours so you can spot dead or stuck pixels and lines.", true),
    TOUCH("Touch screen", "Draw across the whole screen with one or more fingers to find dead areas.", true),
    VIBRATION("Vibration", "Runs the vibration motor.", false),
    SPEAKER("Speaker", "Plays a tone through the main speaker.", false),
    EARPIECE("Earpiece", "Plays a tone through the top earpiece speaker.", false),
    MICROPHONE("Microphone", "Records 3 seconds of audio and plays it back.", false),
    FLASH("Flashlight", "Turns the camera flash on and off.", false),
    CAMERA_BACK("Back camera", "Shows a live preview from the rear camera.", false),
    CAMERA_FRONT("Front camera", "Shows a live preview from the selfie camera.", false),
    SENSORS("Sensors", "Live readings from accelerometer, gyroscope, proximity, light, compass and barometer.", false),
    VOLUME_BUTTONS("Volume buttons", "Checks that Volume Up and Volume Down respond.", false),
    BIOMETRICS("Fingerprint & face", "Checks whether biometric hardware is available.", false),
    WIFI("Wi-Fi", "Checks your Wi-Fi connection.", false),
    BLUETOOTH("Bluetooth", "Checks the Bluetooth adapter.", false),
    GPS("GPS fix", "Checks satellite location fix.", false),
    NFC("NFC", "Checks NFC contactless hardware.", false),
    SIM_SIGNAL("SIM & signal", "Checks SIM card and cellular signal.", false),
    CHARGING("Charging & current", "Shows wired or wireless charger type and current in mA.", false),
    HEADPHONE_JACK("Headphone jack", "Detects wired or USB headset plug-in.", false),
    STORAGE_SPEED("Storage speed", "Measures read and write speed with a temporary 8 MB file.", false),
}

@Composable
fun DiagnosticsScreen(modifier: Modifier = Modifier, onFullScreen: (Boolean) -> Unit) {
    var running by rememberSaveable { mutableStateOf<HardwareTest?>(null) }
    val results = remember { mutableStateMapOf<HardwareTest, CheckResult>() }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var autoRunning by remember { mutableStateOf(false) }
    var autoDone by remember { mutableStateOf(false) }
    var autoStep by remember { mutableStateOf("") }
    // Hands-on tests still to do in a guided "test all" run, like Samsung Members.
    var guided by remember { mutableStateOf<List<HardwareTest>>(emptyList()) }

    fun startAutoRun() {
        autoRunning = true
        scope.launch {
            val app = context.applicationContext
            val found = runCatching {
                autoStep = "Reading sensors, network, battery and storage..."
                val facts = AutoProbe.read(app)
                val active = ActiveProbe.run(app, facts) { autoStep = it }
                AutoChecks.combine(facts, active)
            }.getOrDefault(emptyList())
            found.forEach { r ->
                val test = HardwareTest.entries.firstOrNull { it.name == r.testName } ?: return@forEach
                results[test] = CheckResult(test.name, test.title, r.status, r.detail)
            }
            autoStep = ""
            autoRunning = false
            autoDone = true
        }
    }

    // One prompt for both: the microphone listens to the speaker, the camera takes a test frame.
    val permissionLauncher = rememberPermissionLauncher(RequestMultiplePermissions()) { startAutoRun() }

    fun runAll() {
        permissionLauncher.launch(arrayOf(android.Manifest.permission.RECORD_AUDIO, android.Manifest.permission.CAMERA))
    }

    fun startTest(t: HardwareTest) {
        running = t
        onFullScreen(t.fullScreen)
    }

    fun finish(test: HardwareTest, status: Status, detail: String) {
        results[test] = CheckResult(test.name, test.title, status, detail)
        running = null
        onFullScreen(false)
        val next = guided.firstOrNull { it != test }
        guided = guided.filter { it != test }
        if (next != null) startTest(next)
    }

    val current = running
    if (current != null) {
        BackHandler { running = null; guided = emptyList(); onFullScreen(false) }
        when (current) {
            HardwareTest.SCREEN -> ScreenColourTest { s, d -> finish(current, s, d) }
            HardwareTest.TOUCH -> TouchTest { s, d -> finish(current, s, d) }
            HardwareTest.VIBRATION -> AskTest(modifier, current, "Did you feel the phone vibrate?", ::vibrate) { s, d -> finish(current, s, d) }
            HardwareTest.SPEAKER -> AskTest(modifier, current, "Did you hear the tones clearly, without crackling?", ::playTones) { s, d -> finish(current, s, d) }
            HardwareTest.EARPIECE -> EarpieceTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.MICROPHONE -> MicrophoneTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.FLASH -> FlashTest(modifier) { s, d -> finish(current, s, d) }
            HardwareTest.CAMERA_BACK -> CameraPreviewTest(modifier, current.title, front = false) { s, d -> finish(current, s, d) }
            HardwareTest.CAMERA_FRONT -> CameraPreviewTest(modifier, current.title, front = true) { s, d -> finish(current, s, d) }
            HardwareTest.SENSORS -> SensorsTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.VOLUME_BUTTONS -> VolumeButtonsTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.BIOMETRICS -> BiometricsTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.WIFI -> WifiTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.BLUETOOTH -> BluetoothTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.GPS -> GpsTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.NFC -> NfcTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.SIM_SIGNAL -> SimSignalTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.CHARGING -> ChargingTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.HEADPHONE_JACK -> HeadphoneJackTest(modifier, current.title) { s, d -> finish(current, s, d) }
            HardwareTest.STORAGE_SPEED -> StorageSpeedTest(modifier, current.title) { s, d -> finish(current, s, d) }
        }
        return
    }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BrandHeader("Hardware tests")
        SectionCard("Run all automatic tests") {
            Text(
                "The phone tests itself: the microphone listens to the speaker and earpiece, the motion sensor feels the " +
                    "vibration motor, each camera takes a test picture, and the flashlight, sensors, Wi-Fi, Bluetooth, GPS, NFC, " +
                    "SIM, charging, storage and fingerprint are checked. Takes about 15 seconds; you will hear short beeps. " +
                    "Nothing is recorded or saved.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (autoRunning) {
                LinearProgressIndicator(Modifier.fillMaxWidth())
                if (autoStep.isNotBlank()) Text(autoStep, style = MaterialTheme.typography.bodySmall)
            }
            Button(enabled = !autoRunning, onClick = { runAll() }) {
                Text(if (autoRunning) "Testing..." else if (autoDone) "Run all again" else "Run all tests")
            }
            if (autoDone) {
                val handsOn = HardwareTest.entries.filter { it.name in AutoChecks.HANDS_ON && !results.containsKey(it) }
                if (handsOn.isNotEmpty()) {
                    Text(
                        "Only you can check these: ${handsOn.joinToString(", ") { it.title.lowercase() }}. They run one after another.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedButton(onClick = {
                        guided = handsOn
                        startTest(handsOn.first())
                    }) { Text("Continue with ${handsOn.size} hands-on tests") }
                }
            }
        }
        if (results.isNotEmpty()) {
            val ok = results.values.count { it.status == Status.PASS }
            val check = results.values.count { it.status == Status.WARN }
            val bad = results.values.count { it.status == Status.FAIL }
            SectionCard("Results: $ok OK · $check to check · $bad problems") {
                HardwareTest.entries.mapNotNull { results[it] }.forEach { ResultRow(it) }
            }
        }
        DiagnosticsReportCard(HardwareTest.entries.mapNotNull { results[it] })
        HardwareTest.entries.forEach { t ->
            SectionCard(t.title) {
                Text(t.description, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Button(onClick = { guided = emptyList(); startTest(t) }) {
                    Text(if (results.containsKey(t)) "Test again" else "Start")
                }
            }
        }
    }
}

@Composable
private fun PassFailButtons(passText: String, failText: String, onResult: (Status, String) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Button(
            onClick = { onResult(Status.PASS, "Working.") },
            colors = ButtonDefaults.buttonColors(containerColor = StatusPass),
        ) { Text(passText) }
        Button(
            onClick = { onResult(Status.FAIL, "You reported a problem.") },
            colors = ButtonDefaults.buttonColors(containerColor = StatusFail),
        ) { Text(failText) }
    }
}

/** A test that runs an action, then asks the user what happened. */
@Composable
private fun AskTest(
    modifier: Modifier,
    test: HardwareTest,
    question: String,
    action: (Context) -> Boolean,
    onResult: (Status, String) -> Unit,
) {
    val context = LocalContext.current
    var available by remember { mutableStateOf(true) }
    LaunchedEffect(Unit) { available = action(context) }

    Column(
        modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(test.title, style = MaterialTheme.typography.headlineSmall)
        if (!available) {
            Text("This phone does not have this part.", textAlign = TextAlign.Center)
            Button(onClick = { onResult(Status.UNKNOWN, "Not on this phone.") }) { Text("Back") }
            return@Column
        }
        Text(question, textAlign = TextAlign.Center)
        OutlinedButton(onClick = { action(context) }) { Text("Play again") }
        PassFailButtons("Yes", "No", onResult)
    }
}

private fun vibrate(context: Context): Boolean {
    val v: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        context.getSystemService(VibratorManager::class.java)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        context.getSystemService(Vibrator::class.java)
    }
    if (v == null || !v.hasVibrator()) return false
    v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 400, 200, 400, 200, 800), -1))
    return true
}

private fun playTones(context: Context): Boolean {
    val am = context.getSystemService(AudioManager::class.java)
    if (am != null && am.getStreamVolume(AudioManager.STREAM_MUSIC) == 0) {
        am.setStreamVolume(AudioManager.STREAM_MUSIC, am.getStreamMaxVolume(AudioManager.STREAM_MUSIC) / 2, 0)
    }
    return try {
        val tg = ToneGenerator(AudioManager.STREAM_MUSIC, 90)
        tg.startTone(ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD, 1500)
        // Release after the tone ends.
        android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ tg.release() }, 2000)
        true
    } catch (e: RuntimeException) {
        false
    }
}

@Composable
private fun FlashTest(modifier: Modifier, onResult: (Status, String) -> Unit) {
    val context = LocalContext.current
    val cm = remember { context.getSystemService(CameraManager::class.java) }
    val cameraId = remember {
        cm?.cameraIdList?.firstOrNull { id ->
            cm.getCameraCharacteristics(id).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
        }
    }
    var on by remember { mutableStateOf(false) }

    fun set(value: Boolean) {
        if (cameraId == null) return
        try {
            cm?.setTorchMode(cameraId, value)
            on = value
        } catch (e: Exception) {
            on = false
        }
    }

    DisposableEffect(Unit) {
        set(true)
        onDispose { set(false) }
    }

    if (cameraId == null) {
        AskTestUnavailable(modifier, HardwareTest.FLASH, onResult)
        return
    }
    Column(
        modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(HardwareTest.FLASH.title, style = MaterialTheme.typography.headlineSmall)
        Text(if (on) "The flashlight should be ON now." else "The flashlight should be OFF now.")
        OutlinedButton(onClick = { set(!on) }) { Text(if (on) "Turn off" else "Turn on") }
        Text("Did the flashlight turn on and off?", textAlign = TextAlign.Center)
        PassFailButtons("Yes", "No") { s, d -> set(false); onResult(s, d) }
    }
}

@Composable
private fun AskTestUnavailable(modifier: Modifier, test: HardwareTest, onResult: (Status, String) -> Unit) {
    Column(
        modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(test.title, style = MaterialTheme.typography.headlineSmall)
        Text("This phone does not have this part.")
        Button(onClick = { onResult(Status.UNKNOWN, "Not on this phone.") }) { Text("Back") }
    }
}

private val testColours = listOf(
    Color.Red, Color.Green, Color.Blue, Color.White, Color.Black, Color(0xFF808080),
)

@Composable
private fun ScreenColourTest(onResult: (Status, String) -> Unit) {
    var index by remember { mutableIntStateOf(0) }
    if (index < testColours.size) {
        Box(
            Modifier.fillMaxSize().background(testColours[index]).clickable { index++ },
            contentAlignment = Alignment.BottomCenter,
        ) {
            if (index == 0) {
                Text(
                    "Look for dots or lines that stay a different colour. Tap to change colour.",
                    color = Color.White,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(32.dp),
                )
            }
        }
        return
    }
    Column(
        Modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("Did every colour look even, with no dots, lines or patches?", textAlign = TextAlign.Center)
        OutlinedButton(onClick = { index = 0 }) { Text("Show again") }
        PassFailButtons("Yes, screen is fine", "No, I saw marks", onResult)
    }
}

@Composable
private fun TouchTest(onResult: (Status, String) -> Unit) {
    val points = remember { mutableStateListOf<Offset>() }
    var maxFingers by remember { mutableIntStateOf(0) }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        Canvas(
            Modifier.fillMaxSize().pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        val event = awaitPointerEvent()
                        val down = event.changes.filter { it.pressed }
                        if (down.size > maxFingers) maxFingers = down.size
                        down.forEach { points.add(it.position) }
                        event.changes.forEach { it.consume() }
                    }
                }
            },
        ) {
            points.forEach { drawCircle(BrandOrange, radius = 18f, center = it) }
        }
        Column(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                "Paint the whole screen. Gaps that will not fill show dead areas. Most fingers at once: $maxFingers",
                color = Color.White,
                textAlign = TextAlign.Center,
            )
            Row {
                OutlinedButton(onClick = { points.clear(); maxFingers = 0 }) { Text("Clear", color = Color.White) }
                Spacer(Modifier.width(8.dp))
                PassFailButtons("Works", "Dead areas") { s, d ->
                    onResult(s, if (s == Status.PASS) "Working. Up to $maxFingers fingers at once." else d)
                }
            }
        }
    }
}
