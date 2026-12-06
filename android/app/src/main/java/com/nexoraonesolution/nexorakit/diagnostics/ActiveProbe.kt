package com.nexoraonesolution.nexorakit.diagnostics

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.ImageReader
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.Collections
import kotlin.math.PI
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Tests that make the phone check itself: the microphone listens to the speaker, the motion
 * sensor feels the vibration motor, the camera takes a real frame. Nothing is saved or sent.
 */
object ActiveProbe {
    private const val RATE = 44_100
    private const val SPEAKER_HZ = 1_000.0
    private const val EARPIECE_HZ = 1_500.0

    /** Called with a short "what is happening" line before each step. */
    suspend fun run(context: Context, facts: AutoFacts, onStep: (String) -> Unit): ActiveFacts {
        val micAllowed = granted(context, Manifest.permission.RECORD_AUDIO)
        val cameraAllowed = granted(context, Manifest.permission.CAMERA)
        var result = ActiveFacts(micAllowed = micAllowed, cameraAllowed = cameraAllowed)

        if (facts.vibrator) {
            onStep("Testing vibration...")
            result = result.copy(vibrationRatio = runCatching { vibrationRatio(context) }.getOrNull())
        }
        if (micAllowed && (facts.speaker || facts.microphone) && !facts.wiredHeadset) {
            onStep("Testing speaker and microphone (short beep)...")
            val (tone, rms) = runCatching { toneLoop(context, earpiece = false) }.getOrDefault(null to null)
            result = result.copy(speakerTone = tone, micRms = rms)
            if (facts.earpiece && rms != 0.0) {
                onStep("Testing earpiece...")
                result = result.copy(earpieceTone = runCatching { toneLoop(context, earpiece = true).first }.getOrNull())
            }
        }
        if (facts.flash) {
            onStep("Testing flashlight...")
            result = result.copy(torchConfirmed = runCatching { torch(context) }.getOrDefault(false))
        }
        if (cameraAllowed) {
            if (facts.backCamera) {
                onStep("Testing back camera...")
                val r = frame(context, CameraCharacteristics.LENS_FACING_BACK)
                result = result.copy(backFrame = r.first, backCameraError = r.second)
            }
            if (facts.frontCamera) {
                onStep("Testing front camera...")
                val r = frame(context, CameraCharacteristics.LENS_FACING_FRONT)
                result = result.copy(frontFrame = r.first, frontCameraError = r.second)
            }
        }
        return result
    }

    private fun granted(context: Context, permission: String) =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    // ---- Vibration: the accelerometer feels the motor -------------------------------------

    private suspend fun vibrationRatio(context: Context): Double? {
        val sm = context.getSystemService(SensorManager::class.java) ?: return null
        val accel = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return null
        val vibrator: Vibrator = (
            if (Build.VERSION.SDK_INT >= 31) {
                context.getSystemService(VibratorManager::class.java)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                context.getSystemService(Vibrator::class.java)
            }
            ) ?: return null

        val samples = Collections.synchronizedList(mutableListOf<Double>())
        val listener = object : SensorEventListener {
            override fun onSensorChanged(e: SensorEvent) {
                samples.add(sqrt((e.values[0] * e.values[0] + e.values[1] * e.values[1] + e.values[2] * e.values[2]).toDouble()))
            }
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
        }
        sm.registerListener(listener, accel, SensorManager.SENSOR_DELAY_FASTEST, Handler(Looper.getMainLooper()))
        try {
            delay(500)
            val baseline = synchronized(samples) { samples.toList().also { samples.clear() } }
            vibrator.vibrate(VibrationEffect.createOneShot(600, if (vibrator.hasAmplitudeControl()) 255 else VibrationEffect.DEFAULT_AMPLITUDE))
            delay(150)
            synchronized(samples) { samples.clear() }
            delay(400)
            val active = synchronized(samples) { samples.toList() }
            val base = SignalMath.stdDev(baseline).coerceAtLeast(0.005)
            if (active.size < 5) return null
            return SignalMath.stdDev(active) / base
        } finally {
            sm.unregisterListener(listener)
            vibrator.cancel()
        }
    }

    // ---- Speaker / earpiece -> microphone ----------------------------------------------------

    /** Plays a tone and records it. Returns (tone-to-noise ratio, recording loudness). */
    @SuppressLint("MissingPermission") // Checked by the caller.
    private suspend fun toneLoop(context: Context, earpiece: Boolean): Pair<Double?, Double?> = withContext(Dispatchers.IO) {
        val am = context.getSystemService(AudioManager::class.java) ?: return@withContext null to null
        val freq = if (earpiece) EARPIECE_HZ else SPEAKER_HZ
        val minBuf = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (minBuf <= 0) return@withContext null to null
        val total = RATE * 13 / 10 // 1.3 s
        val pcm = ShortArray(total)
        val stream = if (earpiece) AudioManager.STREAM_VOICE_CALL else AudioManager.STREAM_MUSIC
        val oldVolume = am.getStreamVolume(stream)
        val oldMode = am.mode
        val recorder = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(minBuf, RATE))
        var track: AudioTrack? = null
        try {
            runCatching { am.setStreamVolume(stream, (am.getStreamMaxVolume(stream) * 0.7).toInt().coerceAtLeast(1), 0) }
            if (earpiece) routeToEarpiece(am)
            if (recorder.state != AudioRecord.STATE_INITIALIZED) return@withContext null to null
            recorder.startRecording()
            track = toneTrack(freq, 0.9, earpiece)
            var read = 0
            var started = false
            while (read < total) {
                val n = recorder.read(pcm, read, minOf(2048, total - read))
                if (n <= 0) break
                read += n
                if (!started && read > RATE / 5) {
                    track.play()
                    started = true
                }
            }
            // Skip the first 0.25 s (before the tone) so the ratio measures the tone itself.
            val skip = RATE / 4
            val part = pcm.copyOfRange(skip.coerceAtMost(read), read)
            SignalMath.toneToNoise(part, part.size, RATE, freq) to SignalMath.rms(pcm, read)
        } finally {
            runCatching { track?.stop() }
            track?.release()
            runCatching { recorder.stop() }
            recorder.release()
            if (earpiece) restoreRoute(am, oldMode)
            runCatching { am.setStreamVolume(stream, oldVolume, 0) }
        }
    }

    private fun toneTrack(freq: Double, seconds: Double, earpiece: Boolean): AudioTrack {
        val n = (RATE * seconds).toInt()
        val data = ShortArray(n) { i ->
            val fade = minOf(1.0, i / 800.0, (n - i) / 800.0)
            (sin(2 * PI * freq * i / RATE) * 0.8 * fade * Short.MAX_VALUE).toInt().toShort()
        }
        val attrs = AudioAttributes.Builder()
            .setUsage(if (earpiece) AudioAttributes.USAGE_VOICE_COMMUNICATION else AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val format = AudioFormat.Builder().setSampleRate(RATE).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build()
        return AudioTrack(attrs, format, n * 2, AudioTrack.MODE_STATIC, AudioManager.AUDIO_SESSION_ID_GENERATE).apply { write(data, 0, n) }
    }

    private fun routeToEarpiece(am: AudioManager) {
        am.mode = AudioManager.MODE_IN_COMMUNICATION
        if (Build.VERSION.SDK_INT >= 31) {
            am.availableCommunicationDevices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }?.let { am.setCommunicationDevice(it) }
        } else {
            @Suppress("DEPRECATION")
            am.isSpeakerphoneOn = false
        }
    }

    private fun restoreRoute(am: AudioManager, oldMode: Int) {
        if (Build.VERSION.SDK_INT >= 31) runCatching { am.clearCommunicationDevice() }
        am.mode = oldMode
    }

    // ---- Flashlight ---------------------------------------------------------------------------

    private suspend fun torch(context: Context): Boolean {
        val cm = context.getSystemService(CameraManager::class.java) ?: return false
        val id = cm.cameraIdList.firstOrNull { cm.getCameraCharacteristics(it).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true } ?: return false
        val on = CompletableDeferred<Boolean>()
        val cb = object : CameraManager.TorchCallback() {
            override fun onTorchModeChanged(cameraId: String, enabled: Boolean) {
                if (cameraId == id && enabled) on.complete(true)
            }
            override fun onTorchModeUnavailable(cameraId: String) {
                if (cameraId == id) on.complete(false)
            }
        }
        cm.registerTorchCallback(cb, Handler(Looper.getMainLooper()))
        return try {
            cm.setTorchMode(id, true)
            val ok = withTimeoutOrNull(1_500) { on.await() } ?: false
            delay(300)
            ok
        } finally {
            runCatching { cm.setTorchMode(id, false) }
            cm.unregisterTorchCallback(cb)
        }
    }

    // ---- Cameras: take one small frame -------------------------------------------------------

    /** Returns (brightness mean and spread) or an error message. */
    @SuppressLint("MissingPermission") // Checked by the caller.
    private suspend fun frame(context: Context, facing: Int): Pair<Pair<Double, Double>?, String?> {
        val cm = context.getSystemService(CameraManager::class.java) ?: return null to "camera service unavailable"
        val id = runCatching {
            cm.cameraIdList.firstOrNull { cm.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == facing }
        }.getOrNull() ?: return null to "camera not found"
        val thread = HandlerThread("nxk-cam").apply { start() }
        val handler = Handler(thread.looper)
        val reader = ImageReader.newInstance(320, 240, ImageFormat.YUV_420_888, 3)
        var device: CameraDevice? = null
        var session: CameraCaptureSession? = null
        val result = CompletableDeferred<Pair<Pair<Double, Double>?, String?>>()
        var frames = 0
        reader.setOnImageAvailableListener({ r ->
            val img = r.acquireLatestImage() ?: return@setOnImageAvailableListener
            try {
                frames++
                // Let auto-exposure settle for a few frames before judging brightness.
                if (frames >= 6 && !result.isCompleted) {
                    val plane = img.planes[0].buffer
                    val bytes = ByteArray(plane.remaining()).also { plane.get(it) }
                    result.complete(SignalMath.lumaStats(bytes) to null)
                }
            } finally {
                img.close()
            }
        }, handler)
        return try {
            cm.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(d: CameraDevice) {
                    device = d
                    @Suppress("DEPRECATION")
                    d.createCaptureSession(listOf(reader.surface), object : CameraCaptureSession.StateCallback() {
                        override fun onConfigured(s: CameraCaptureSession) {
                            session = s
                            runCatching {
                                val req = d.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply { addTarget(reader.surface) }.build()
                                s.setRepeatingRequest(req, null, handler)
                            }.onFailure { result.complete(null to (it.message ?: "capture failed")) }
                        }
                        override fun onConfigureFailed(s: CameraCaptureSession) {
                            result.complete(null to "camera could not start")
                        }
                    }, handler)
                }
                override fun onDisconnected(d: CameraDevice) {
                    result.complete(null to "camera disconnected (another app may be using it)")
                }
                override fun onError(d: CameraDevice, error: Int) {
                    result.complete(null to "camera error $error")
                }
            }, handler)
            withTimeoutOrNull(5_000) { result.await() } ?: (null to "no picture within 5 seconds")
        } catch (e: Exception) {
            null to (e.message ?: "camera unavailable")
        } finally {
            runCatching { session?.close() }
            runCatching { device?.close() }
            reader.close()
            thread.quitSafely()
        }
    }
}
