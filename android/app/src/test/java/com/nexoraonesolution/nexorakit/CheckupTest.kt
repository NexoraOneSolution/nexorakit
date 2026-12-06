package com.nexoraonesolution.nexorakit

import com.nexoraonesolution.nexorakit.checkup.BatteryHealth
import com.nexoraonesolution.nexorakit.checkup.Checkup
import com.nexoraonesolution.nexorakit.checkup.DeviceSnapshot
import com.nexoraonesolution.nexorakit.checkup.Status
import org.junit.Assert.assertEquals
import org.junit.Test

class CheckupTest {

    private val gb = 1L shl 30

    private fun healthy() = DeviceSnapshot(
        batteryHealth = BatteryHealth.GOOD,
        batteryTempC = 30f,
        batteryCycles = 120,
        storageFreeBytes = 64 * gb,
        storageTotalBytes = 128 * gb,
        ramAvailableBytes = 3 * gb,
        ramTotalBytes = 8 * gb,
        lowMemory = false,
        thermalStatus = 0,
        sdkInt = 34,
    )

    @Test
    fun healthyPhonePassesEveryCheck() {
        val results = Checkup.run(healthy())
        assertEquals(6, results.size)
        results.forEach { assertEquals(it.id, Status.PASS, it.status) }
    }

    @Test
    fun batteryWearFromCycleCount() {
        assertEquals(Status.WARN, Checkup.battery(healthy().copy(batteryCycles = 600)).status)
        assertEquals(Status.WARN, Checkup.battery(healthy().copy(batteryCycles = 900)).status)
        assertEquals(Status.PASS, Checkup.battery(healthy().copy(batteryCycles = null)).status)
    }

    @Test
    fun batteryFaultsFail() {
        listOf(BatteryHealth.DEAD, BatteryHealth.OVERHEAT, BatteryHealth.OVER_VOLTAGE, BatteryHealth.FAILURE).forEach {
            assertEquals(it.name, Status.FAIL, Checkup.battery(healthy().copy(batteryHealth = it)).status)
        }
        assertEquals(Status.UNKNOWN, Checkup.battery(healthy().copy(batteryHealth = BatteryHealth.UNKNOWN)).status)
    }

    @Test
    fun batteryTemperatureThresholds() {
        assertEquals(Status.PASS, Checkup.batteryTemperature(healthy().copy(batteryTempC = 39.9f)).status)
        assertEquals(Status.WARN, Checkup.batteryTemperature(healthy().copy(batteryTempC = 41f)).status)
        assertEquals(Status.FAIL, Checkup.batteryTemperature(healthy().copy(batteryTempC = 46f)).status)
        assertEquals(Status.WARN, Checkup.batteryTemperature(healthy().copy(batteryTempC = 2f)).status)
        assertEquals(Status.UNKNOWN, Checkup.batteryTemperature(healthy().copy(batteryTempC = null)).status)
    }

    @Test
    fun storageThresholds() {
        assertEquals(Status.WARN, Checkup.storage(healthy().copy(storageFreeBytes = 12 * gb)).status)
        assertEquals(Status.FAIL, Checkup.storage(healthy().copy(storageFreeBytes = 5 * gb)).status)
        // Under 1 GB free always fails, even on a small phone.
        assertEquals(
            Status.FAIL,
            Checkup.storage(healthy().copy(storageFreeBytes = gb / 2, storageTotalBytes = 8 * gb)).status,
        )
        assertEquals(Status.UNKNOWN, Checkup.storage(healthy().copy(storageTotalBytes = 0)).status)
    }

    @Test
    fun lowMemoryWarns() {
        assertEquals(Status.WARN, Checkup.memory(healthy().copy(lowMemory = true)).status)
    }

    @Test
    fun thermalLevels() {
        assertEquals(Status.PASS, Checkup.thermal(healthy().copy(thermalStatus = 1)).status)
        assertEquals(Status.WARN, Checkup.thermal(healthy().copy(thermalStatus = 3)).status)
        assertEquals(Status.FAIL, Checkup.thermal(healthy().copy(thermalStatus = 5)).status)
        assertEquals(Status.UNKNOWN, Checkup.thermal(healthy().copy(thermalStatus = null)).status)
    }

    @Test
    fun oldAndroidVersions() {
        assertEquals(Status.WARN, Checkup.androidVersion(healthy().copy(sdkInt = 31)).status)
        assertEquals(Status.FAIL, Checkup.androidVersion(healthy().copy(sdkInt = 28)).status)
    }
}
