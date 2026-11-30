package com.mayudevid.bloom

internal enum class PomodoroAlarmDelivery { EXACT_ALLOW_IDLE, INEXACT_ALLOW_IDLE, EXACT }

/** Framework-independent policy used by the service and host-side unit tests. */
internal object PomodoroRuntimePolicy {
    fun alarmDelivery(apiLevel: Int, canScheduleExact: Boolean): PomodoroAlarmDelivery = when {
        apiLevel >= 31 && canScheduleExact -> PomodoroAlarmDelivery.EXACT_ALLOW_IDLE
        apiLevel >= 23 -> PomodoroAlarmDelivery.INEXACT_ALLOW_IDLE
        else -> PomodoroAlarmDelivery.EXACT
    }

    fun isValidRuntime(
        schemaVersion: Int,
        runId: String,
        duration: Int,
        total: Int,
        index: Int,
        completed: Int,
        remaining: Long,
        generation: Int,
        status: String,
        deadline: Long,
        startedAt: Long,
    ): Boolean = schemaVersion == 1 && runId.isNotEmpty() &&
        duration in 5..45 && total in 1..5 && index in 1..total &&
        completed in 0..total && remaining in 0..(duration * 60_000L) &&
        generation >= 0 && status in setOf(
            "running", "paused", "awaitingNextSession", "completed", "cancelled",
        ) && (status != "running" || (deadline > 0 && startedAt > 0))
}
