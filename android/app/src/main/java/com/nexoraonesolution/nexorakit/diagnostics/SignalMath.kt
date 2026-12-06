package com.nexoraonesolution.nexorakit.diagnostics

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/** Pure maths for the automatic hardware tests. No Android types, so it is unit-tested. */
object SignalMath {
    /** Power of one frequency in a block of 16-bit samples (Goertzel algorithm). */
    fun goertzelPower(samples: ShortArray, count: Int, sampleRate: Int, freq: Double): Double {
        if (count <= 0) return 0.0
        val k = (0.5 + count * freq / sampleRate).toInt()
        val w = 2.0 * PI * k / count
        val coeff = 2.0 * cos(w)
        var s1 = 0.0
        var s2 = 0.0
        for (i in 0 until count) {
            val s0 = samples[i] / 32768.0 + coeff * s1 - s2
            s2 = s1
            s1 = s0
        }
        val re = s1 - s2 * cos(w)
        val im = s2 * sin(w)
        return (re * re + im * im) / count
    }

    /** Root mean square of the samples, 0..1. Exactly 0 means the microphone delivered silence. */
    fun rms(samples: ShortArray, count: Int): Double {
        if (count <= 0) return 0.0
        var sum = 0.0
        for (i in 0 until count) {
            val v = samples[i] / 32768.0
            sum += v * v
        }
        return sqrt(sum / count)
    }

    /**
     * How much louder [freq] is than nearby frequencies. A working speaker heard by a working
     * microphone gives a large ratio; silence or noise gives about 1.
     */
    fun toneToNoise(samples: ShortArray, count: Int, sampleRate: Int, freq: Double): Double {
        val signal = goertzelPower(samples, count, sampleRate, freq)
        val noise = listOf(freq * 0.71, freq * 1.33, freq * 1.71)
            .map { goertzelPower(samples, count, sampleRate, it) }
            .average()
        return if (noise <= 1e-12) (if (signal > 1e-9) 1e6 else 0.0) else signal / noise
    }

    /** Standard deviation of acceleration magnitudes; a running motor raises it. */
    fun stdDev(values: List<Double>): Double {
        if (values.size < 2) return 0.0
        val mean = values.average()
        return sqrt(values.sumOf { (it - mean) * (it - mean) } / (values.size - 1))
    }

    /** Mean and standard deviation of 8-bit luma values from a camera frame. */
    fun lumaStats(luma: ByteArray, step: Int = 7): Pair<Double, Double> {
        if (luma.isEmpty()) return 0.0 to 0.0
        var n = 0
        var sum = 0.0
        var sq = 0.0
        var i = 0
        while (i < luma.size) {
            val v = (luma[i].toInt() and 0xFF).toDouble()
            sum += v
            sq += v * v
            n++
            i += step
        }
        val mean = sum / n
        return mean to sqrt((sq / n - mean * mean).coerceAtLeast(0.0))
    }
}
