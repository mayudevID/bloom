package com.mayudevid.bloom

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject

class PomodoroAlarmReceiver : BroadcastReceiver() {
    companion object {
        private const val PREFS = "FlutterSharedPreferences"
        private const val RUNTIME_KEY = "flutter.__pomodoro_runtime_v1__"
        private const val CHANNEL_ID = "pomodoro_completion_v2"
        private const val NOTIFICATION_BASE = 1000000000
    }

    override fun onReceive(context: Context, intent: Intent) {
        synchronized(PomodoroRuntimeMutationLock) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val raw = prefs.getString(RUNTIME_KEY, null) ?: return
        val runtime = try { JSONObject(raw) } catch (_: Exception) { return }
        if (!PomodoroForegroundService.isValid(runtime) || intent.action != PomodoroForegroundService.ACTION_DUE ||
            runtime.optString("status") != "running" ||
            runtime.optString("runId") != intent.getStringExtra("runId") ||
            runtime.optInt("generation") != intent.getIntExtra("generation", -1)) return

        val session = runtime.optInt("sessionIndex", 1)
        val total = runtime.optInt("totalSessions", 1)
        val completed = (runtime.optInt("completedSessions") + 1).coerceAtMost(total)
        val isFinal = completed >= total
        val completionIds = runtime.optJSONArray("completionIds") ?: JSONArray()
        val completionId = "${runtime.optString("runId")}:$session"
        if ((0 until completionIds.length()).any { completionIds.optString(it) == completionId }) return
        completionIds.put(completionId)
        runtime.put("completedSessions", completed)
        runtime.put("completionIds", completionIds)
        runtime.put("status", if (isFinal) "completed" else "awaitingNextSession")
        runtime.put("sessionDeadlineMs", JSONObject.NULL)
        runtime.put("sessionStartedAtMs", JSONObject.NULL)
        runtime.put("remainingMs", 0)
        runtime.put("generation", runtime.optInt("generation") + 1)
        runtime.put("focusCredited", isFinal)
        // Native and Dart both use Flutter's documented preferences key. The
        // complete new snapshot is a single SharedPreferences value write.
        val editor = prefs.edit().putString(RUNTIME_KEY, runtime.toString())
        if (isFinal) creditFocusAtomically(prefs, editor, runtime)
        if (!editor.commit()) return
        showCompletion(context, runtime, session, total, isFinal)

        if (isFinal) {
            context.stopService(Intent(context, PomodoroForegroundService::class.java))
        } else {
            val service = Intent(context, PomodoroForegroundService::class.java)
                .setAction(PomodoroForegroundService.ACTION_UPDATE)
                .putExtra(PomodoroForegroundService.EXTRA_RUNTIME, runtime.toString())
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(service)
            else context.startService(service)
        }
        }
    }

    private fun creditFocusAtomically(
        prefs: android.content.SharedPreferences,
        editor: android.content.SharedPreferences.Editor,
        runtime: JSONObject,
    ) {
        val userRaw = prefs.getString("flutter.__userdata_key__", null) ?: return
        val user = try { JSONObject(userRaw) } catch (_: Exception) { return }
        val userId = runtime.optString("userId")
        if (userId.isEmpty() || user.optString("userId") != userId) return
        val runId = runtime.optString("runId")
        val ids = user.optJSONArray("creditedPomodoroRuns") ?: JSONArray()
        if ((0 until ids.length()).any { ids.optString(it) == runId }) return
        ids.put(runId)
        val hours = runtime.optInt("durationMinutes") * runtime.optInt("totalSessions") / 60.0
        user.put("totalFocus", user.optDouble("totalFocus") + hours)
        user.put("creditedPomodoroRuns", ids)
        editor.putString("flutter.__userdata_key__", user.toString())
    }

    private fun showCompletion(context: Context, runtime: JSONObject, session: Int, total: Int, isFinal: Boolean) {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            val sound = Uri.parse("android.resource://${context.packageName}/${R.raw.pomodoro_session_complete}")
            val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Pomodoro session alarms", NotificationManager.IMPORTANCE_HIGH)
                    .apply { description = "Sound alerts when a Pomodoro session completes"; setSound(sound, attributes); enableVibration(true) }
            )
        }
        val templateId = runtime.optInt("templateId")
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("pomodoro_run_id", runtime.optString("runId"))
            putExtra("pomodoro_template_id", templateId)
        }
        val contentIntent = PendingIntent.getActivity(
            context, templateId, open,
            PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0
        )
        val id = runtime.optJSONObject("notificationIds")?.optInt("completion", -1)
            ?.takeIf { it >= 0 }
            ?: (NOTIFICATION_BASE + ("${runtime.optString("runId")}:$session".hashCode() and 0x3fffffff))
        val title = if (isFinal) "Pomodoro Completed" else "Pomodoro Session Completed"
        val body = if (isFinal) "All $total sessions have been completed successfully."
            else "Session $session of $total completed. You can start the next session when ready."
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.launcher_icon)
            .setContentTitle(title)
            .setContentText(body)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setSound(Uri.parse("android.resource://${context.packageName}/${R.raw.pomodoro_session_complete}"))
            .setVibrate(longArrayOf(0, 450, 250, 450))
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .build()
        manager.notify(id, notification)
    }
}

class PomodoroBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val raw = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.__pomodoro_runtime_v1__", null) ?: return
        val runtime = try { JSONObject(raw) } catch (_: Exception) { return }
        if (runtime.optString("status") == "running") {
            PomodoroForegroundService.scheduleAlarm(context, runtime)
        }
    }
}

class PomodoroExactAlarmPermissionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED ||
            Build.VERSION.SDK_INT < 31) return
        val alarmManager = context.getSystemService(AlarmManager::class.java)
        if (!alarmManager.canScheduleExactAlarms()) return
        val raw = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.__pomodoro_runtime_v1__", null) ?: return
        val runtime = try { JSONObject(raw) } catch (_: Exception) { return }
        if (PomodoroForegroundService.isValid(runtime) && runtime.optString("status") == "running") {
            PomodoroForegroundService.scheduleAlarm(context, runtime)
        }
    }
}

class PomodoroActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        synchronized(PomodoroRuntimeMutationLock) {
        if (intent.action != PomodoroForegroundService.ACTION_NOTIFICATION) return
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val raw = prefs.getString("flutter.__pomodoro_runtime_v1__", null) ?: return
        val runtime = try { JSONObject(raw) } catch (_: Exception) { return }
        if (!PomodoroForegroundService.isValid(runtime) || runtime.optString("runId") != intent.getStringExtra("runId")) return
        val action = intent.getStringExtra("action") ?: return
        val now = System.currentTimeMillis()
        val state = runtime.optString("status")
        when (action) {
            "pause" -> {
                if (state != "running") return
                runtime.put("remainingMs", (runtime.optLong("sessionDeadlineMs") - now).coerceAtLeast(0L))
                runtime.put("status", "paused")
                runtime.put("sessionDeadlineMs", JSONObject.NULL)
                runtime.put("sessionStartedAtMs", JSONObject.NULL)
            }
            "resume" -> {
                if (state != "paused") return
                val remaining = runtime.optLong("remainingMs").coerceAtLeast(0L)
                runtime.put("status", "running")
                runtime.put("sessionStartedAtMs", now)
                runtime.put("sessionDeadlineMs", now + remaining)
            }
            "next" -> {
                if (state != "awaitingNextSession" || runtime.optInt("completedSessions") >= runtime.optInt("totalSessions")) return
                val remaining = runtime.optInt("durationMinutes") * 60_000L
                runtime.put("sessionIndex", runtime.optInt("sessionIndex") + 1)
                runtime.put("remainingMs", remaining)
                runtime.put("status", "running")
                runtime.put("sessionStartedAtMs", now)
                runtime.put("sessionDeadlineMs", now + remaining)
                val notificationIds = runtime.optJSONObject("notificationIds") ?: JSONObject()
                val idHash = "${runtime.optString("runId")}:${runtime.optInt("sessionIndex")}".hashCode() and 0x3fffffff
                notificationIds.put("completion", 1000000000 + idHash)
                runtime.put("notificationIds", notificationIds)
            }
            "cancel" -> {
                if (state == "completed" || state == "cancelled") return
                runtime.put("status", "cancelled")
                runtime.put("generation", runtime.optInt("generation") + 1)
                runtime.put("sessionDeadlineMs", JSONObject.NULL)
                runtime.put("sessionStartedAtMs", JSONObject.NULL)
            }
            else -> return
        }
        runtime.put("generation", runtime.optInt("generation") + 1)
        prefs.edit().putString("flutter.__pomodoro_runtime_v1__", runtime.toString()).commit()
        if (action == "cancel") {
            context.stopService(Intent(context, PomodoroForegroundService::class.java))
        } else {
            val service = Intent(context, PomodoroForegroundService::class.java)
                .setAction(PomodoroForegroundService.ACTION_UPDATE)
                .putExtra(PomodoroForegroundService.EXTRA_RUNTIME, runtime.toString())
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(service)
            else context.startService(service)
        }
        val templateId = runtime.optInt("templateId", -1)
        if (action != "cancel" && templateId >= 0) {
            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("pomodoro_template_id", templateId)
                putExtra("pomodoro_run_id", runtime.optString("runId"))
            }
            context.startActivity(open)
        }
        }
    }
}
