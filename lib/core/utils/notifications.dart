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

import '../../features/authentication/data/models/user_data.dart';
import '../../features/authentication/data/repositories/local_auth_repository.dart';
import '../../features/habit/data/models/habit_model.dart';
import '../../features/habit/domain/habits_repository.dart';
import '../../features/pomodoro/data/models/pomodoro_model.dart';
import '../../features/pomodoro/domain/pomodoro_runtime.dart';
import '../../features/todolist/data/models/task_model.dart';
import '../routes/route_name.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

@pragma('vm:entry-point')
Future<void> onBackgroundNotificationResponse(
  NotificationResponse notificationResponse,
) async {}

class NotificationService {
  NotificationService._();

  static const String _taskChannelId = 'task_channel';
  static const String _habitChannelId = 'habit_channel';
  static const String _pomodoroChannelId = 'pomodoro_completion_v2';
  static const MethodChannel _pomodoroChannel = MethodChannel('bloom/pomodoro');

  static const String _taskType = 'task';
  static const String _habitType = 'habit';
  static const String _todosCollectionKey = '__todos_collection_key__';
  static const String _habitsCollectionKey = '__habits_collection_key__';
  static const String _habitSchedulesKey = '__habit_notification_schedules__';

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static bool _isInitialized = false;
  static bool _hasProcessedInitialResponse = false;
  static SharedPreferences? _sharedPreferences;
  static HabitsRepository? _habitsRepository;
  static LocalUserDataRepository? _localUserDataRepository;
  static NotificationResponse? _pendingLaunchResponse;

  static Future<void> initialize({
    required SharedPreferences sharedPreferences,
    required HabitsRepository habitsRepository,
    required LocalUserDataRepository localUserDataRepository,
    bool requestPermissions = true,
  }) async {
    _sharedPreferences = sharedPreferences;
    _habitsRepository = habitsRepository;
    _localUserDataRepository = localUserDataRepository;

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
    final sharedPreferences = _sharedPreferences;
    if (sharedPreferences == null) {
      return;
    }

    final raw = sharedPreferences.getString(_habitSchedulesKey);
    if (raw == null || raw.isEmpty) {
      return;
    }

    final Map<String, dynamic> decoded =
        Map<String, dynamic>.from(json.decode(raw) as Map);
    final now = tz.TZDateTime.now(tz.local);

    var hasChanged = false;
    final updatedSchedules = <String, int>{};

    for (final entry in decoded.entries) {
      final scheduleId = int.tryParse(entry.key);
      final scheduledMillis = entry.value as int?;
      if (scheduleId == null || scheduledMillis == null) {
        hasChanged = true;
        continue;
      }

      final habitId = scheduleId ~/ 10;
      final day = scheduleId % 10;
      final habit = _getHabitById(habitId);
      if (habit == null || !habit.dayList.contains(day)) {
        hasChanged = true;
        continue;
      }

      var nextDue = tz.TZDateTime.fromMillisecondsSinceEpoch(
        tz.local,
        scheduledMillis,
      );

      while (!nextDue.isAfter(now)) {
        final didUpdate = await _markHabitNotificationDisplayed(habitId);
        if (!didUpdate) {
          break;
        }
        nextDue = nextDue.add(const Duration(days: 7));
        hasChanged = true;
      }

      updatedSchedules[entry.key] = nextDue.millisecondsSinceEpoch;
    }

    if (hasChanged || updatedSchedules.length != decoded.length) {
      await sharedPreferences.setString(
        _habitSchedulesKey,
        json.encode(updatedSchedules),
      );
    }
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
        'Habits notifications',
        description: 'Notification channel for habit reminder',
        importance: Importance.max,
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
  }) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.max,
        priority: Priority.high,
      ),
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        presentBanner: true,
        presentList: true,
        interruptionLevel: InterruptionLevel.active,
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

  static tz.TZDateTime _nextWeekdayDateTime(DateTime source, int weekday) {
    var scheduled = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
      source.hour,
      source.minute,
    );

    while (scheduled.weekday != weekday || !scheduled.isAfter(DateTime.now())) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    return tz.TZDateTime.from(scheduled, tz.local);
  }

  static int _habitNotificationId(int habitId, int day) {
    return (habitId * 10) + day;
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
      await _markHabitNotificationDisplayed(id);
      final habit = _getHabitById(id);
      if (habit != null) {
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

    final habits = List<Map>.from(json.decode(habitsJson) as List)
        .map(
          (jsonMap) => HabitModel.fromJson(Map<String, dynamic>.from(jsonMap)),
        )
        .toList();

    final targetIndex = habits.indexWhere((habit) => habit.habitId == id);
    if (targetIndex < 0) {
      return null;
    }

    return habits[targetIndex];
  }

  static Future<bool> _markHabitNotificationDisplayed(int habitId) async {
    final habit = _getHabitById(habitId);
    if (habit == null) {
      return false;
    }

    final openDaysVal = habit.openDays.where((item) => item == true).length;
    if (openDaysVal >= habit.openDays.length) {
      return false;
    }

    final newOpenDays = List<bool>.from(habit.openDays);
    newOpenDays[openDaysVal] = true;

    final newHabitModel = HabitModel(
      habitId: habit.habitId,
      iconImg: habit.iconImg,
      title: habit.title,
      goals: habit.goals,
      timeOfDay: habit.timeOfDay,
      durationDays: habit.durationDays,
      missed: habit.missed + 1,
      streak: habit.streak,
      streakLeft: habit.streakLeft,
      dayList: habit.dayList,
      checkedDays: habit.checkedDays,
      openDays: newOpenDays,
    );

    final habitsRepository = _habitsRepository;
    final localUserDataRepository = _localUserDataRepository;
    if (habitsRepository == null || localUserDataRepository == null) {
      return false;
    }

    await habitsRepository.saveHabit(newHabitModel);

    final oldUserData = localUserDataRepository.getUserDataDirect();
    final newUserData = UserData(
      userId: oldUserData.userId,
      email: oldUserData.email,
      name: oldUserData.name,
      habitStreak: oldUserData.habitStreak,
      taskCompleted: oldUserData.taskCompleted,
      totalFocus: oldUserData.totalFocus,
      missed: oldUserData.missed + 1,
      completed: oldUserData.completed,
      streakLeft: oldUserData.streakLeft,
    );

    await localUserDataRepository.saveUserData(newUserData);
    return true;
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
  ) async {
    final scheduledDate = _nextWeekdayDateTime(habitModel.timeOfDay, day);
    final notificationId = _habitNotificationId(habitModel.habitId, day);

    await _plugin.zonedSchedule(
      id: notificationId,
      title: 'Upcoming Habit - ${habitModel.title}',
      body:
          '${habitModel.habitId} - ${DateFormat('jm').format(habitModel.timeOfDay)}',
      scheduledDate: scheduledDate,
      notificationDetails: _notificationDetails(
        channelId: _habitChannelId,
        channelName: 'Habits notifications',
        channelDescription: 'Notification channel for habit reminder',
      ),
      payload: json.encode(
        _payloadFor(_habitType, habitModel.habitId, day: day),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );

    await _upsertHabitSchedule(
      notificationId,
      scheduledDate.millisecondsSinceEpoch,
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
    final notificationId = _habitNotificationId(habitId, day);
    await _plugin.cancel(id: notificationId);
    await _removeHabitSchedule(notificationId);
  }

  static Future<void> cancelHabitAll(HabitModel habitModel) async {
    for (final day in habitModel.dayList) {
      await cancelHabit(habitModel.habitId, day);
    }
  }

  static Future<void> _upsertHabitSchedule(
    int notificationId,
    int scheduledMillis,
  ) async {
    final sharedPreferences = _sharedPreferences;
    if (sharedPreferences == null) {
      return;
    }

    final currentRaw = sharedPreferences.getString(_habitSchedulesKey);
    final currentMap = currentRaw == null || currentRaw.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(json.decode(currentRaw) as Map);

    currentMap['$notificationId'] = scheduledMillis;

    await sharedPreferences.setString(
      _habitSchedulesKey,
      json.encode(currentMap),
    );
  }

  static Future<void> _removeHabitSchedule(int notificationId) async {
    final sharedPreferences = _sharedPreferences;
    if (sharedPreferences == null) {
      return;
    }

    final currentRaw = sharedPreferences.getString(_habitSchedulesKey);
    if (currentRaw == null || currentRaw.isEmpty) {
      return;
    }

    final currentMap =
        Map<String, dynamic>.from(json.decode(currentRaw) as Map);
    currentMap.remove('$notificationId');

    await sharedPreferences.setString(
      _habitSchedulesKey,
      json.encode(currentMap),
    );
  }
}

Future<void> initializeNotificationService({
  required SharedPreferences sharedPreferences,
  required HabitsRepository habitsRepository,
  required LocalUserDataRepository localUserDataRepository,
  bool requestPermissions = true,
}) {
  return NotificationService.initialize(
    sharedPreferences: sharedPreferences,
    habitsRepository: habitsRepository,
    localUserDataRepository: localUserDataRepository,
    requestPermissions: requestPermissions,
  );
}

Future<void> processInitialNotificationIfAny() {
  return NotificationService.processInitialNotificationIfAny();
}

Future<void> processDueHabitNotifications() {
  return NotificationService.processDueHabitNotifications();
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
