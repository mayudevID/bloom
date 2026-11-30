package com.mayudevid.bloom

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PomodoroRuntimePolicyTest {
    @Test
    fun exactAlarmAccessSelectsTheSupportedDeliveryMode() {
        assertEquals(
            PomodoroAlarmDelivery.EXACT_ALLOW_IDLE,
            PomodoroRuntimePolicy.alarmDelivery(34, canScheduleExact = true),
        )
        assertEquals(
            PomodoroAlarmDelivery.INEXACT_ALLOW_IDLE,
            PomodoroRuntimePolicy.alarmDelivery(34, canScheduleExact = false),
        )
        assertEquals(
            PomodoroAlarmDelivery.INEXACT_ALLOW_IDLE,
            PomodoroRuntimePolicy.alarmDelivery(23, canScheduleExact = false),
        )
        assertEquals(
            PomodoroAlarmDelivery.EXACT,
            PomodoroRuntimePolicy.alarmDelivery(22, canScheduleExact = false),
        )
    }

    @Test
    fun validatesRunningRuntimeAndRejectsMalformedOrStaleValues() {
        assertTrue(validRuntime())
        assertFalse(validRuntime(runId = ""))
        assertFalse(validRuntime(generation = -1))
        assertFalse(validRuntime(status = "running", deadline = 0))
        assertFalse(validRuntime(duration = 46))
        assertFalse(validRuntime(status = "unknown"))
    }

    private fun validRuntime(
        runId: String = "run-1",
        duration: Int = 25,
        generation: Int = 4,
        status: String = "running",
        deadline: Long = 2000,
    ) = PomodoroRuntimePolicy.isValidRuntime(
        schemaVersion = 1,
        runId = runId,
        duration = duration,
        total = 3,
        index = 1,
        completed = 0,
        remaining = 1000,
        generation = generation,
        status = status,
        deadline = deadline,
        startedAt = 1000,
    )
}
