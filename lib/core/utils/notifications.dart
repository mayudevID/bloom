import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../../features/habit/data/models/habit_model.dart';
import '../../features/habit/domain/habits_repository.dart';
import '../../features/habit/domain/habit_schedule_engine.dart';
import '../../features/habit/domain/habit_occurrence.dart';
import '../../features/habit/domain/habit_reminder_planner.dart';
import '../../features/pomodoro/data/models/pomodoro_model.dart';
import '../../features/pomodoro/domain/pomodoro_runtime.dart';
import '../../features/todolist/data/models/task_model.dart';
import '../routes/route_name.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class _HabitReminderCandidate {
  const _HabitReminderCandidate({
    required this.key,
    required this.habit,
    required this.reminderAt,
    required this.id,
  });

  final String key;
  final HabitModel habit;
  final DateTime reminderAt;
  final int id;
}

@pragma('vm:entry-point')
Future<void> onBackgroundNotificationResponse(
  NotificationResponse notificationResponse,
) async {}

class NotificationService {
  NotificationService._();

  static const String _taskChannelId = 'task_channel';
  static const String _habitChannelId = 'habit_alarm_v2';
  static const String _pomodoroChannelId = 'pomodoro_completion_v2';
  static const MethodChannel _pomodoroChannel = MethodChannel('bloom/pomodoro');

  static const String _taskType = 'task';
  static const String _habitType = 'habit';
  static const String _todosCollectionKey = '__todos_collection_key__';
  static const String _habitsCollectionKey = '__habits_collection_key__';
  static const String _habitSchedulesKey = '__habit_notification_schedules__';
  static const String _habitNotificationIdsKey =
      '__habit_notification_ids_v2__';
  static const String _habitImmediateKey = '__habit_immediate_reminders_v2__';

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static bool _isInitialized = false;
  static bool _hasProcessedInitialResponse = false;
  static SharedPreferences? _sharedPreferences;
  static HabitsRepository? _habitsRepository;
  static NotificationResponse? _pendingLaunchResponse;
  static Future<void> _habitReconciliationQueue = Future<void>.value();

  static Future<void> initialize({
    required SharedPreferences sharedPreferences,
    required HabitsRepository habitsRepository,
    bool requestPermissions = true,
  }) async {
    _sharedPreferences = sharedPreferences;
    _habitsRepository = habitsRepository;

    if (_isInitialized) {
      return;
    }

    tz.initializeTimeZones();
    final timezone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(timezone.identifier));

    const initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/launcher_icon');
    const initializationSettingsDarwin = DarwinInitializationSettings(
      // Permission prompting is handled once below; initialization must not
      // also trigger an independent iOS authorization request.
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const initializationSettings = InitializationSettings(
      android: initializationSettingsAndroid,
      iOS: initializationSettingsDarwin,
      macOS: initializationSettingsDarwin,
    );

    await _plugin.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: _onNotificationResponse,
      onDidReceiveBackgroundNotificationResponse:
          onBackgroundNotificationResponse,
    );
    _pomodoroChannel.setMethodCallHandler((call) async {
      if (call.method == 'openRun' && call.arguments is int) {
        await _openPomodoro(call.arguments as int);
      }
    });

    await _createAndroidChannels();
    if (requestPermissions) {
      await _requestPermissions();
    }

    final launchDetails = await _plugin.getNotificationAppLaunchDetails();
    _pendingLaunchResponse = launchDetails?.notificationResponse;

    _isInitialized = true;
  }

  static Future<void> processInitialNotificationIfAny() async {
    if (_hasProcessedInitialResponse) {
      return;
    }

    final pending = _pendingLaunchResponse;
    _pendingLaunchResponse = null;
    _hasProcessedInitialResponse = true;

    if (pending != null) {
      await _onNotificationResponse(pending);
    }
    try {
      final templateId = await _pomodoroChannel.invokeMethod<int>(
        'consumePendingOpen',
      );
      if (templateId != null) await _openPomodoro(templateId);
    } on MissingPluginException {
      // The activity bridge is Android-only.
    } on PlatformException {
      // Timer restoration remains available from the Pomodoro screen.
    }
  }

  static Future<void> _openPomodoro(int templateId) async {
    final raw = _sharedPreferences?.getString('__pomodoros_collection_key__');
    if (raw == null || appNavigatorKey.currentState == null) return;
    try {
      final models = (json.decode(raw) as List).map(
        (item) =>
            PomodoroModel.fromJson(Map<String, dynamic>.from(item as Map)),
      );
      for (final model in models) {
        if (model.pomodoroId == templateId && model.isValid) {
          appNavigatorKey.currentState?.pushNamedAndRemoveUntil(
            RouteName.TIMER,
            (route) => route.isFirst,
            arguments: model,
          );
          return;
        }
      }
    } on Object {
      return;
    }
  }

  static Future<void> processDueHabitNotifications() async {
    await reconcileHabitNotifications();
  }

  static Future<void> _createAndroidChannels() async {
    final androidPlatform = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();

    if (androidPlatform == null) {
      return;
    }

    await androidPlatform.createNotificationChannel(
      const AndroidNotificationChannel(
        _taskChannelId,
        'Task notifications',
        description: 'Notification channel for task reminder',
        importance: Importance.max,
      ),
    );
    await androidPlatform.createNotificationChannel(
      const AndroidNotificationChannel(
        _habitChannelId,
        'Habit alarms',
        description: 'Five-minute reminders for scheduled habit occurrences',
        importance: Importance.max,
        audioAttributesUsage: AudioAttributesUsage.alarm,
      ),
    );
    await androidPlatform.createNotificationChannel(
      const AndroidNotificationChannel(
        _pomodoroChannelId,
        'Pomodoro session alarms',
        description: 'Sound alerts when a Pomodoro session completes',
        importance: Importance.high,
        sound: RawResourceAndroidNotificationSound(
          'pomodoro_session_complete',
        ),
        audioAttributesUsage: AudioAttributesUsage.alarm,
      ),
    );
  }

  static Future<void> _requestPermissions() async {
    final androidPlatform = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlatform?.requestNotificationsPermission();
    // Retain the existing Pomodoro exact-alarm access flow. Habit reminders
    // fall back to inexact scheduling when that access is unavailable.
    await androidPlatform?.requestExactAlarmsPermission();

    final iosPlatform = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    final iosGranted = await iosPlatform?.requestPermissions(
      alert: true,
      badge: true,
      sound: true,
    );
    if (kDebugMode && iosGranted == false) {
      debugPrint(
        'iOS local notification permission is denied. '
        'Enable notifications for Bloom in iOS Settings.',
      );
    }

    final macOSPlatform = _plugin.resolvePlatformSpecificImplementation<
        MacOSFlutterLocalNotificationsPlugin>();
    await macOSPlatform?.requestPermissions(
      alert: true,
      badge: true,
      sound: true,
    );
  }

  static NotificationDetails _notificationDetails({
    required String channelId,
    required String channelName,
    required String channelDescription,
    bool habitAlarm = false,
  }) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.max,
        priority: Priority.high,
        category: habitAlarm ? AndroidNotificationCategory.alarm : null,
        audioAttributesUsage: habitAlarm
            ? AudioAttributesUsage.alarm
            : AudioAttributesUsage.notification,
        vibrationPattern:
            habitAlarm ? Int64List.fromList([0, 350, 200, 350]) : null,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        presentBanner: true,
        presentList: true,
        interruptionLevel: habitAlarm
            ? InterruptionLevel.timeSensitive
            : InterruptionLevel.active,
      ),
      macOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        presentBanner: true,
        presentList: true,
      ),
    );
  }

  static Map<String, dynamic> _payloadFor(String type, int id, {int? day}) {
    return {
      'type': type,
      'id': id,
      if (day != null) 'day': day,
    };
  }

  static Future<void> _onNotificationResponse(
    NotificationResponse response,
  ) async {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) {
      return;
    }

    late final Map<String, dynamic> data;
    try {
      data = Map<String, dynamic>.from(json.decode(payload) as Map);
    } on Object {
      return;
    }

    final type = data['type'] as String?;
    if (type == 'pomodoro') {
      final templateId = data['templateId'] as int?;
      if (templateId != null) await _openPomodoro(templateId);
      return;
    }
    final id = data['id'] as int?;
    if (type == null || id == null) {
      return;
    }

    if (type == _taskType) {
      final task = _getTaskById(id);
      if (task != null) {
        appNavigatorKey.currentState
            ?.pushNamed(RouteName.TASKDETAIL, arguments: task);
      }
      return;
    }

    if (type == _habitType) {
      final habit = _getHabitById(id);
      final occurrenceId = data['occurrenceId'] as String?;
      final occurrenceIsCurrent = occurrenceId == null ||
          habit?.occurrences.any((item) => item['id'] == occurrenceId) == true;
      if (habit != null && occurrenceIsCurrent) {
        await processDueHabitNotifications();
        appNavigatorKey.currentState
            ?.pushNamed(RouteName.HABITDETAIL, arguments: habit);
      }
    }
  }

  static TaskModel? _getTaskById(int id) {
    final sharedPreferences = _sharedPreferences;
    if (sharedPreferences == null) {
      return null;
    }

    final todosJson = sharedPreferences.getString(_todosCollectionKey);
    if (todosJson == null) {
      return null;
    }

    final todos = List<Map>.from(json.decode(todosJson) as List)
        .map(
          (jsonMap) => TaskModel.fromJson(Map<String, dynamic>.from(jsonMap)),
        )
        .toList();

    final targetIndex = todos.indexWhere((task) => task.taskId == id);
    if (targetIndex < 0) {
      return null;
    }

    return todos[targetIndex];
  }

  static HabitModel? _getHabitById(int id) {
    final sharedPreferences = _sharedPreferences;
    if (sharedPreferences == null) {
      return null;
    }

    final habitsJson = sharedPreferences.getString(_habitsCollectionKey);
    if (habitsJson == null) {
      return null;
    }

    try {
      final habits = List<Map>.from(json.decode(habitsJson) as List)
          .map(
            (jsonMap) =>
                HabitModel.fromJson(Map<String, dynamic>.from(jsonMap)),
          )
          .toList();
      for (final habit in habits) {
        if (habit.habitId == id) return habit;
      }
      return null;
    } on Object {
      return null;
    }
  }

  static Future<void> scheduleTaskNotification(TaskModel taskModel) async {
    final scheduledDate = tz.TZDateTime.from(taskModel.dateTime, tz.local);
    if (!scheduledDate.isAfter(tz.TZDateTime.now(tz.local))) {
      return;
    }

    await _plugin.zonedSchedule(
      id: taskModel.taskId,
      title: 'Upcoming Task - ${taskModel.title}',
      body:
          '${taskModel.taskId} - ${DateFormat('jm').format(taskModel.dateTime)}',
      scheduledDate: scheduledDate,
      notificationDetails: _notificationDetails(
        channelId: _taskChannelId,
        channelName: 'Task notifications',
        channelDescription: 'Notification channel for task reminder',
      ),
      payload: json.encode(_payloadFor(_taskType, taskModel.taskId)),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
    );
  }

  static Future<void> scheduleHabitNotification(
    HabitModel habitModel,
    int day,
  ) =>
      reconcileHabitNotifications();

  static Future<void> reconcileHabitNotifications() {
    final result = _habitReconciliationQueue.then(
      (_) => _reconcileHabitNotifications(),
    );
    _habitReconciliationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  static Future<void> _reconcileHabitNotifications() async {
    final preferences = _sharedPreferences;
    final habitsRepository = _habitsRepository;
    if (preferences == null || habitsRepository == null) return;

    try {
      final timezone = await FlutterTimezone.getLocalTimezone();
      if (tz.local.name != timezone.identifier) {
        tz.setLocalLocation(tz.getLocation(timezone.identifier));
      }
    } on Object {
      // Use the last valid timezone if the platform lookup is temporarily unavailable.
    }

    var habits = await habitsRepository.getHabits().first;
    const scheduler = HabitScheduleEngine();
    for (final legacy in habits.where((habit) => habit.scheduleVersion < 1)) {
      final legacyProgress = [
        legacy.checkedDays.where((value) => value).length,
        legacy.openDays.where((value) => value).length,
      ].reduce((a, b) => a > b ? a : b).clamp(0, legacy.durationDays);
      final remaining = legacy.durationDays - legacyProgress;
      final weekdays = legacy.dayList
          .toSet()
          .where((day) => day >= 1 && day <= 7)
          .toList()
        ..sort();
      final normalizedWeekdays = weekdays.isEmpty
          ? <int>[tz.TZDateTime.now(tz.local).weekday]
          : weekdays;
      final generated = remaining == 0
          ? const <HabitOccurrence>[]
          : scheduler.generate(
              habitId: legacy.habitId,
              startReference: scheduler.now,
              duration: remaining,
              weekdays: normalizedWeekdays,
              hour: legacy.timeOfDay.hour,
              minute: legacy.timeOfDay.minute,
              location: tz.local,
            );
      final migrated = legacy.copyWith(
        occurrences: generated.map((item) {
          final dayNumber = legacyProgress + item.dayNumber;
          return HabitOccurrence(
            id: '${legacy.habitId}:$dayNumber',
            dayNumber: dayNumber,
            scheduledAt: item.scheduledAt,
          ).toJson();
        }).toList(),
        scheduleVersion: 1,
        legacyMissed: legacy.missed,
      );
      await habitsRepository.saveHabit(migrated);
    }
    for (final habit in habits.where((item) => item.scheduleVersion >= 1)) {
      final occurrences = habit.occurrences
          .map((record) => HabitOccurrence.fromJson(record))
          .toList()
        ..sort((a, b) => a.dayNumber.compareTo(b.dayNumber));
      if (!occurrences.any(
        (item) =>
            item.scheduledAt.isAfter(scheduler.now) &&
            item.timeZoneName != null &&
            item.timeZoneName != tz.local.name,
      )) {
        continue;
      }
      final preserved = occurrences
          .where((item) => !item.scheduledAt.isAfter(scheduler.now))
          .toList();
      final remaining = (habit.durationDays - preserved.length).clamp(0, 100);
      final weekdays = habit.dayList
          .toSet()
          .where((day) => day >= 1 && day <= 7)
          .toList()
        ..sort();
      final generated = remaining == 0
          ? const <HabitOccurrence>[]
          : scheduler
              .generate(
                habitId: habit.habitId,
                startReference: scheduler.now,
                duration: remaining,
                weekdays: weekdays.isEmpty
                    ? [tz.TZDateTime.now(tz.local).weekday]
                    : weekdays,
                hour: habit.timeOfDay.hour,
                minute: habit.timeOfDay.minute,
                location: tz.local,
              )
              .map(
                (item) => HabitOccurrence(
                  id: '${habit.habitId}:${preserved.length + item.dayNumber}',
                  dayNumber: preserved.length + item.dayNumber,
                  scheduledAt: item.scheduledAt,
                ),
              );
      await habitsRepository.saveHabit(
        habit.copyWith(
          occurrences: [...preserved, ...generated]
              .map((item) => item.toJson())
              .toList(),
        ),
      );
    }
    habits = await habitsRepository.getHabits().first;
    final rawIds = preferences.getString(_habitNotificationIdsKey);
    final ids = rawIds == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(json.decode(rawIds) as Map);
    final pending = await _plugin.pendingNotificationRequests();
    final pendingById = {for (final item in pending) item.id: item};
    final pendingHabitIds = <int>{};
    for (final item in pending) {
      final mapped = ids.values.contains(item.id);
      if (mapped) pendingHabitIds.add(item.id);
      final payload = item.payload;
      if (!mapped && payload != null) {
        try {
          final decoded =
              Map<String, dynamic>.from(json.decode(payload) as Map);
          if (decoded['type'] == _habitType &&
              decoded['occurrenceId'] == null) {
            await _plugin.cancel(id: item.id); // Remove legacy weekly reminder.
          }
        } on Object {
          // Ignore unrelated or malformed notification payloads.
        }
      }
    }

    final now = tz.TZDateTime.now(tz.local);
    final native = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final exactAllowed = defaultTargetPlatform != TargetPlatform.android ||
        (await native?.canScheduleExactNotifications() ?? false);
    final otherPendingCount = pending.length - pendingHabitIds.length;
    final int budget = defaultTargetPlatform == TargetPlatform.iOS
        ? (64 - otherPendingCount).clamp(0, 64)
        : (40 - otherPendingCount).clamp(0, 40);
    final planned = const HabitReminderPlanner()
        .plan(habits: habits, now: now, capacity: 10000);
    final activeKeys = planned
        .map(
          (reminder) => '${reminder.habit.habitId}:${reminder.occurrence.id}',
        )
        .toSet();
    ids.removeWhere((key, _) => !activeKeys.contains(key));
    final allocations = <String, int>{
      for (final entry in ids.entries)
        if (entry.value is int) entry.key: entry.value as int,
    };
    final occupied = pendingById.keys.toSet()..removeAll(allocations.values);
    final all = planned.map((reminder) {
      final key = '${reminder.habit.habitId}:${reminder.occurrence.id}';
      final id = const HabitNotificationIdAllocator().allocate(
        key: key,
        allocations: allocations,
        occupied: occupied,
      );
      allocations[key] = id;
      ids[key] = id;
      return _HabitReminderCandidate(
        key: key,
        habit: reminder.habit,
        reminderAt: reminder.reminderAt,
        id: id,
      );
    }).toList();
    final selected = all.take(budget).toList();
    final selectedIds = selected.map((item) => item.id).toSet();
    for (final oldId in pendingHabitIds.difference(selectedIds)) {
      await _plugin.cancel(id: oldId);
    }
    // Persist stable allocations before platform calls. If scheduling fails
    // partway through, the next reconciliation reuses the same IDs and
    // replaces any requests that were already accepted.
    await preferences.setString(_habitNotificationIdsKey, json.encode(ids));

    final immediateRaw = preferences.getString(_habitImmediateKey);
    final immediate = immediateRaw == null
        ? <String>{}
        : (json.decode(immediateRaw) as List).whereType<String>().toSet();
    immediate.retainWhere(activeKeys.contains);
    for (final item in selected) {
      final scheduledDate = tz.TZDateTime.from(item.reminderAt, tz.local);
      final occurrenceId = item.key.substring(item.key.indexOf(':') + 1);
      final payload = json.encode({
        'type': _habitType,
        'id': item.habit.habitId,
        'occurrenceId': occurrenceId,
        'day': item.habit.occurrences
            .firstWhere((x) => x['id'] == occurrenceId)['dayNumber'],
      });
      final details = _notificationDetails(
        channelId: _habitChannelId,
        channelName: 'Habit alarms',
        channelDescription:
            'Five-minute reminders for scheduled habit occurrences',
        habitAlarm: true,
      );
      if (scheduledDate.isAfter(now)) {
        await _plugin.zonedSchedule(
          id: item.id,
          title: 'Upcoming Habit - ${item.habit.title}',
          body:
              'Starts at ${DateFormat('jm').format(DateTime.parse(item.habit.occurrences.firstWhere((x) => x['id'] == occurrenceId)['scheduledAt'] as String))}',
          scheduledDate: scheduledDate,
          notificationDetails: details,
          payload: payload,
          androidScheduleMode: exactAllowed
              ? AndroidScheduleMode.exactAllowWhileIdle
              : AndroidScheduleMode.inexactAllowWhileIdle,
        );
      } else if (DateTime.parse(
            item.habit.occurrences
                    .firstWhere((x) => x['id'] == occurrenceId)['scheduledAt']
                as String,
          ).isAfter(now) &&
          immediate.add(item.key)) {
        await _plugin.show(
          id: item.id,
          title: 'Upcoming Habit - ${item.habit.title}',
          body: 'Your habit starts soon.',
          notificationDetails: details,
          payload: payload,
        );
        await preferences.setString(
          _habitImmediateKey,
          json.encode(immediate.toList()),
        );
      }
    }
    await preferences.setString(
      _habitImmediateKey,
      json.encode(immediate.toList()),
    );
    await preferences.setString(
      _habitSchedulesKey,
      json.encode({
        for (final item in selected)
          '${item.id}': item.reminderAt.millisecondsSinceEpoch,
      }),
    );
  }

  static int _pomodoroNotificationId(PomodoroRuntime runtime) =>
      1000000000 +
      _stableNotificationHash(
        '${runtime.runId}:${runtime.sessionIndex}',
      );

  static int _stableNotificationHash(String value) {
    var hash = 0;
    for (final codeUnit in value.codeUnits) {
      hash = (31 * hash + codeUnit) & 0x3fffffff;
    }
    return hash;
  }

  static Future<void> schedulePomodoroCompletion(
    PomodoroRuntime runtime,
  ) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      // Android's elapsed-realtime AlarmManager is owned by the foreground
      // service; its receiver reconciles the shared runtime snapshot.
      return;
    }
    final deadline = runtime.sessionDeadlineMs;
    if (deadline == null) return;
    final scheduledDate = tz.TZDateTime.fromMillisecondsSinceEpoch(
      tz.local,
      deadline,
    );
    if (!scheduledDate.isAfter(tz.TZDateTime.now(tz.local))) return;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final exactAllowed =
        await android?.canScheduleExactNotifications() ?? false;
    final isFinal = runtime.sessionIndex >= runtime.totalSessions;
    await _plugin.zonedSchedule(
      id: _pomodoroNotificationId(runtime),
      title: isFinal ? 'Pomodoro Completed' : 'Pomodoro Session Completed',
      body: isFinal
          ? 'All ${runtime.totalSessions} sessions have been completed successfully.'
          : 'Session ${runtime.sessionIndex} of ${runtime.totalSessions} completed. You can start the next session when ready.',
      scheduledDate: scheduledDate,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _pomodoroChannelId,
          'Pomodoro session alarms',
          channelDescription: 'Sound alerts when a Pomodoro session completes',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.alarm,
          sound: const RawResourceAndroidNotificationSound(
            'pomodoro_session_complete',
          ),
          vibrationPattern: Int64List.fromList([0, 450, 250, 450]),
          audioAttributesUsage: AudioAttributesUsage.alarm,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          sound: 'pomodoro_session_complete.wav',
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
      ),
      payload: json.encode({
        'type': 'pomodoro',
        'runId': runtime.runId,
        'templateId': runtime.templateId,
        'generation': runtime.generation,
      }),
      androidScheduleMode: exactAllowed
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  static Future<void> cancelPomodoroCompletion(
    PomodoroRuntime runtime,
  ) =>
      _plugin.cancel(id: _pomodoroNotificationId(runtime));

  static Future<void> cancelTask(int taskId) => _plugin.cancel(id: taskId);

  static Future<void> cancelHabit(int habitId, int day) async {
    final preferences = _sharedPreferences;
    final raw = preferences?.getString(_habitNotificationIdsKey);
    if (preferences == null || raw == null) return;
    final ids = Map<String, dynamic>.from(json.decode(raw) as Map);
    final keys = ids.keys.where((key) => key.startsWith('$habitId:')).toList();
    final removedIds = <int>{};
    for (final key in keys) {
      final id = ids.remove(key);
      if (id is int) {
        removedIds.add(id);
        await _plugin.cancel(id: id);
      }
    }
    await preferences.setString(_habitNotificationIdsKey, json.encode(ids));
    final immediateRaw = preferences.getString(_habitImmediateKey);
    if (immediateRaw != null) {
      final immediate = (json.decode(immediateRaw) as List)
          .whereType<String>()
          .where((key) => !key.startsWith('$habitId:'))
          .toList();
      await preferences.setString(_habitImmediateKey, json.encode(immediate));
    }
    final schedulesRaw = preferences.getString(_habitSchedulesKey);
    if (schedulesRaw != null) {
      final schedules = Map<String, dynamic>.from(
        json.decode(schedulesRaw) as Map,
      );
      schedules.removeWhere((id, _) => removedIds.contains(int.tryParse(id)));
      await preferences.setString(
        _habitSchedulesKey,
        json.encode(schedules),
      );
    }
  }

  static Future<void> cancelHabitAll(HabitModel habitModel) async {
    await cancelHabit(habitModel.habitId, 0);
  }
}

Future<void> initializeNotificationService({
  required SharedPreferences sharedPreferences,
  required HabitsRepository habitsRepository,
  bool requestPermissions = true,
}) {
  return NotificationService.initialize(
    sharedPreferences: sharedPreferences,
    habitsRepository: habitsRepository,
    requestPermissions: requestPermissions,
  );
}

Future<void> processInitialNotificationIfAny() {
  return NotificationService.processInitialNotificationIfAny();
}

Future<void> processDueHabitNotifications() {
  return NotificationService.processDueHabitNotifications();
}

Future<void> reconcileHabitNotifications() {
  return NotificationService.reconcileHabitNotifications();
}

Future<void> createTaskNotification(TaskModel taskModel) {
  return NotificationService.scheduleTaskNotification(taskModel);
}

Future<void> createHabitNotification(HabitModel habitModel, int day) {
  return NotificationService.scheduleHabitNotification(habitModel, day);
}

Future<void> cancelTaskNotification(int taskId) {
  return NotificationService.cancelTask(taskId);
}

Future<void> cancelHabitNotification(int habitId, int day) {
  return NotificationService.cancelHabit(habitId, day);
}

Future<void> cancelAllHabitNotifications(HabitModel habitModel) {
  return NotificationService.cancelHabitAll(habitModel);
}
