package com.mayudevid.bloom

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.AlarmManager
import android.content.ComponentName
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import org.json.JSONObject

internal object PomodoroRuntimeMutationLock

class PomodoroForegroundService : Service() {
    companion object {
        const val ACTION_UPDATE = "bloom.pomodoro.UPDATE"
        const val ACTION_DUE = "bloom.pomodoro.DUE"
        const val EXTRA_RUNTIME = "runtime"
        private const val CHANNEL_ID = "pomodoro_ongoing_v1"
        private const val NOTIFICATION_ID = 2100000001
        private const val PREFS = "FlutterSharedPreferences"
        private const val RUNTIME_KEY = "flutter.__pomodoro_runtime_v1__"
        const val ACTION_NOTIFICATION = "bloom.pomodoro.ACTION"
        internal fun scheduleAlarm(context: android.content.Context, runtime: JSONObject) {
            val alarmManager = context.getSystemService(AlarmManager::class.java)
            val status = runtime.optString("status")
            if (status != "running") {
                cancelAlarm(context, runtime)
                return
            }
            val runId = runtime.optString("runId")
            val generation = runtime.optInt("generation")
            val intent = Intent(context, PomodoroAlarmReceiver::class.java).apply {
                action = ACTION_DUE
                data = android.net.Uri.parse("bloom-pomodoro://$runId")
                putExtra("runId", runId)
                putExtra("generation", generation)
            }
            val pending = PendingIntent.getBroadcast(
                context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0
            )
            val deadline = runtime.optLong("sessionDeadlineMs", 0L)
            val elapsedDeadline = SystemClock.elapsedRealtime() + (deadline - System.currentTimeMillis()).coerceAtLeast(0L)
            val delivery = PomodoroRuntimePolicy.alarmDelivery(
                Build.VERSION.SDK_INT,
                Build.VERSION.SDK_INT < 31 || alarmManager.canScheduleExactAlarms(),
            )
            try {
                when (delivery) {
                    PomodoroAlarmDelivery.EXACT_ALLOW_IDLE ->
                        alarmManager.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, elapsedDeadline, pending)
                    PomodoroAlarmDelivery.INEXACT_ALLOW_IDLE ->
                        alarmManager.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, elapsedDeadline, pending)
                    PomodoroAlarmDelivery.EXACT ->
                        alarmManager.setExact(AlarmManager.ELAPSED_REALTIME_WAKEUP, elapsedDeadline, pending)
                }
            } catch (_: SecurityException) {
                if (Build.VERSION.SDK_INT >= 23) {
                    alarmManager.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, elapsedDeadline, pending)
                } else {
                    alarmManager.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, elapsedDeadline, pending)
                }
            }
        }

        internal fun isValid(runtime: JSONObject): Boolean {
            return PomodoroRuntimePolicy.isValidRuntime(
                schemaVersion = runtime.optInt("schemaVersion", -1),
                runId = runtime.optString("runId"),
                duration = runtime.optInt("durationMinutes", -1),
                total = runtime.optInt("totalSessions", -1),
                index = runtime.optInt("sessionIndex", -1),
                completed = runtime.optInt("completedSessions", -1),
                remaining = runtime.optLong("remainingMs", -1),
                generation = runtime.optInt("generation", -1),
                status = runtime.optString("status"),
                deadline = runtime.optLong("sessionDeadlineMs", -1),
                startedAt = runtime.optLong("sessionStartedAtMs", -1),
            )
        }

        internal fun cancelAlarm(context: android.content.Context, runtime: JSONObject) {
            val intent = Intent(context, PomodoroAlarmReceiver::class.java).apply {
                action = ACTION_DUE
                data = android.net.Uri.parse("bloom-pomodoro://${runtime.optString("runId")}")
            }
            val pending = PendingIntent.getBroadcast(
                context, 0, intent,
                PendingIntent.FLAG_NO_CREATE or if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0
            )
            pending?.let { context.getSystemService(AlarmManager::class.java).cancel(it); it.cancel() }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        val raw = getSharedPreferences(PREFS, MODE_PRIVATE).getString(RUNTIME_KEY, null)
        if (raw != null) {
            try { cancelAlarm(this, JSONObject(raw)) } catch (_: Exception) { }
        }
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_UPDATE) {
            val json = intent.getStringExtra(EXTRA_RUNTIME)
            if (json != null) synchronized(PomodoroRuntimeMutationLock) {
                val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
                val incoming = try { JSONObject(json) } catch (_: Exception) { null }
                val current = try { prefs.getString(RUNTIME_KEY, null)?.let(::JSONObject) } catch (_: Exception) { null }
                // Updates are accepted only after the caller committed the same
                // run revision. Delayed service starts cannot restore stale data.
                if (incoming != null && current != null &&
                    incoming.optString("runId") == current.optString("runId") &&
                    incoming.optInt("generation", -1) == current.optInt("generation", -2)) {
                    prefs.edit().putString(RUNTIME_KEY, json).commit()
                }
            }
        }
        val raw = getSharedPreferences(PREFS, MODE_PRIVATE).getString(RUNTIME_KEY, null)
        val runtime = try { if (raw == null) null else JSONObject(raw) } catch (_: Exception) { null }
        if (runtime == null || !isValid(runtime) || runtime.optString("status") == "completed" || runtime.optString("status") == "cancelled") {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf(startId)
            return START_NOT_STICKY
        }
        scheduleAlarm(this, runtime)
        createChannel()
        startForeground(NOTIFICATION_ID, notification(runtime))
        return START_STICKY
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Pomodoro timer", NotificationManager.IMPORTANCE_LOW)
                    .apply { description = "Ongoing Pomodoro session status"; setSound(null, null); enableVibration(false) }
            )
        }
    }

    private fun notification(runtime: JSONObject): Notification {
        val status = runtime.optString("status")
        val index = runtime.optInt("sessionIndex", 1)
        val total = runtime.optInt("totalSessions", 1)
        val deadline = runtime.optLong("sessionDeadlineMs", 0L)
        val remaining = runtime.optLong("remainingMs", 0L)
        val title = runtime.optString("title", "Pomodoro")
        val body = when (status) {
            "running" -> "Session $index of $total · In progress"
            "paused" -> "Session $index of $total · Paused"
            else -> "Session $index of $total · Ready for next session"
        }
        val open = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("pomodoro_run_id", runtime.optString("runId"))
        }
        val pending = PendingIntent.getActivity(
            this, 0xB101, open,
            PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0
        )
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.launcher_icon)
            .setContentTitle("Pomodoro — $title")
            .setContentText(body)
            .setCategory(NotificationCompat.CATEGORY_STOPWATCH)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pending)
        if (status == "running" && deadline > 0) {
            val elapsedDeadline = SystemClock.elapsedRealtime() + (deadline - System.currentTimeMillis()).coerceAtLeast(0L)
            builder.setUsesChronometer(true).setWhen(elapsedDeadline)
            if (Build.VERSION.SDK_INT >= 24) builder.setChronometerCountDown(true)
        } else {
            builder.setUsesChronometer(false)
        }
        val action = when (status) {
            "running" -> "pause"
            "paused" -> "resume"
            "awaitingNextSession" -> "next"
            else -> null
        }
        if (action != null) builder.addAction(0, action.replaceFirstChar { it.uppercase() }, actionIntent(runtime, action))
        builder.addAction(0, "Cancel", actionIntent(runtime, "cancel"))
        return builder.build()
    }

    private fun actionIntent(runtime: JSONObject, action: String): PendingIntent {
        val runId = runtime.optString("runId")
        val intent = Intent(this, PomodoroActionReceiver::class.java).apply {
            this.action = ACTION_NOTIFICATION
            data = android.net.Uri.parse("bloom-pomodoro-action://$runId/$action")
            putExtra("runId", runId)
            putExtra("action", action)
        }
        return PendingIntent.getBroadcast(
            this, action.hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0
        )
    }

    private fun formatRemaining(milliseconds: Long): String {
        val seconds = (milliseconds.coerceAtLeast(0L) / 1000L).toInt()
        return "%02d:%02d".format(seconds / 60, seconds % 60)
    }
}
