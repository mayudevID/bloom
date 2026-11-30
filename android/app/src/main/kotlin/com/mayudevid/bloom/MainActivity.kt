package com.mayudevid.bloom

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.os.Build
import android.view.WindowManager
import org.json.JSONObject

class MainActivity: FlutterActivity() {
    private var pomodoroChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bloom/pomodoro")
        pomodoroChannel = channel
        channel
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingOpen" -> {
                        val templateId = intent?.getIntExtra("pomodoro_template_id", -1) ?: -1
                        intent?.removeExtra("pomodoro_template_id")
                        result.success(if (templateId >= 0) templateId else null)
                    }
                    "startOrUpdate" -> {
                        val payload = call.arguments as? Map<*, *>
                        val status = payload?.get("status") as? String
                        val duration = payload?.get("durationMinutes") as? Int
                        val total = payload?.get("totalSessions") as? Int
                        val session = payload?.get("sessionIndex") as? Int
                        val remaining = payload?.get("remainingMs") as? Int
                        val generation = payload?.get("generation") as? Int
                        if (payload == null || payload["runId"] !is String ||
                            duration == null || duration !in 5..45 || total == null || total !in 1..5 || session == null || session !in 1..total ||
                            remaining == null || remaining < 0 || generation == null || generation < 0 ||
                            status == null || status !in setOf("running", "paused", "awaitingNextSession", "completed", "cancelled") ||
                            (status == "running" && (payload["sessionDeadlineMs"] !is Number || payload["sessionStartedAtMs"] !is Number))) {
                            result.error("invalid_arguments", "Invalid Pomodoro runtime", null)
                            return@setMethodCallHandler
                        }
                        val intent = Intent(this, PomodoroForegroundService::class.java)
                            .setAction(PomodoroForegroundService.ACTION_UPDATE)
                            .putExtra(PomodoroForegroundService.EXTRA_RUNTIME, JSONObject(payload).toString())
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(intent)
                        else startService(intent)
                        result.success(null)
                    }
                    "stop" -> {
                        stopService(Intent(this, PomodoroForegroundService::class.java))
                        result.success(null)
                    }
                    "setScreenAwake" -> {
                        val requested = call.arguments as? Boolean ?: false
                        val runtimeRaw = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
                            .getString("flutter.__pomodoro_runtime_v1__", null)
                        val running = try {
                            runtimeRaw?.let(::JSONObject)?.optString("status") == "running"
                        } catch (_: Exception) { false }
                        applyScreenAwake(requested && running)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val templateId = intent.getIntExtra("pomodoro_template_id", -1)
        if (templateId >= 0) pomodoroChannel?.invokeMethod("openRun", templateId)
    }

    override fun onResume() {
        super.onResume()
        val raw = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
            .getString("flutter.__pomodoro_runtime_v1__", null)
        val running = try { raw?.let(::JSONObject)?.optString("status") == "running" }
        catch (_: Exception) { false }
        applyScreenAwake(running)
    }

    override fun onPause() {
        applyScreenAwake(false)
        super.onPause()
    }

    private fun applyScreenAwake(awake: Boolean) {
        runOnUiThread {
            if (awake) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
}
