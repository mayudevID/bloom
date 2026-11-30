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
import '../../features/pomodoro/domain/pomodoros_repository.dart';
import '../../features/pomodoro/domain/pomodoro_runtime.dart';
import '../../features/todolist/data/models/task_model.dart';
import '../../features/todolist/domain/todo_reminder_service.dart';
import '../../features/todolist/domain/todos_repository.dart';
import '../database/account_context.dart';
import '../routes/route_name.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class TaskDetailNavigationObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == RouteName.TASKDETAIL) {
      NotificationService.onTaskDetailRoutePushed(route.settings.arguments);
    }
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == RouteName.TASKDETAIL) {
      NotificationService.onTaskDetailRoutePopped();
      if (previousRoute?.settings.name == RouteName.TASKDETAIL) {
        NotificationService.onTaskDetailRoutePushed(
          previousRoute?.settings.arguments,
        );
      }
    }
    super.didPop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == RouteName.TASKDETAIL) {
      NotificationService.onTaskDetailRoutePopped();
    }
    super.didRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute?.settings.name == RouteName.TASKDETAIL) {
      NotificationService.onTaskDetailRoutePopped();
    }
    if (newRoute?.settings.name == RouteName.TASKDETAIL) {
      NotificationService.onTaskDetailRoutePushed(newRoute?.settings.arguments);
    }
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }
}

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

  static const String _basicTaskChannelId = 'todo_basic_v2';
  static const String _importantTaskChannelId = 'todo_important_v2';
  static const String _habitChannelId = 'habit_alarm_v2';
  static const String _pomodoroChannelId = 'pomodoro_completion_v2';
  static const MethodChannel _pomodoroChannel = MethodChannel('bloom/pomodoro');

  static const String _taskType = 'task';
  static const String _habitType = 'habit';
  static const String _habitSchedulesKey = '__habit_notification_schedules__';
  static const String _habitNotificationIdsKey =
      '__habit_notification_ids_v2__';
  static const String _habitImmediateKey = '__habit_immediate_reminders_v2__';
  static const String _notificationPermissionPromptedKey =
      '__notification_permission_prompted_v1__';

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static bool _isInitialized = false;
  static bool _hasProcessedInitialResponse = false;
  static SharedPreferences? _sharedPreferences;
  static HabitsRepository? _habitsRepository;
  static TodosRepository? _todosRepository;
  static PomodorosRepository? _pomodorosRepository;
  static AccountContextSession? _accountSession;
  static String? _activeAccountUid;
  static int _notificationGeneration = 0;
  static NotificationResponse? _pendingLaunchResponse;
  static int? _activeTaskDetailId;
  static Future<void> _notificationReconciliationQueue = Future<void>.value();

  static Future<void> initialize({
    required SharedPreferences sharedPreferences,
    required AccountContextSession session,
    required TodosRepository todosRepository,
    required HabitsRepository habitsRepository,
    required PomodorosRepository pomodorosRepository,
    bool requestPermissions = true,
  }) async {
    _sharedPreferences = sharedPreferences;
    _accountSession = session;
    _todosRepository = todosRepository;
    _habitsRepository = habitsRepository;
    _pomodorosRepository = pomodorosRepository;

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
      try {
        await _requestPermissions();
      } on Object catch (error, stackTrace) {
        debugPrint(
          'Notification permission request failed: $error\n$stackTrace',
        );
      }
    }

    final launchDetails = await _plugin.getNotificationAppLaunchDetails();
    _pendingLaunchResponse = launchDetails?.notificationResponse;

    _isInitialized = true;
  }

  static Future<void> activateAccount(String? uid) async {
    final context = _accountSession?.current;
    if (uid != null && context?.userId != uid) return;
    final generation = ++_notificationGeneration;
    _activeAccountUid = uid;
    _activeTaskDetailId = null;
    await _notificationReconciliationQueue;
    if (generation != _notificationGeneration) return;
    final pending = await _plugin.pendingNotificationRequests();
    for (final request in pending) {
      if (generation != _notificationGeneration) return;
      final payload = request.payload;
      if (payload == null) continue;
      try {
        final data = Map<String, dynamic>.from(json.decode(payload) as Map);
        if (data['type'] != _taskType &&
            data['type'] != _habitType &&
            data['type'] != 'pomodoro') {
          continue;
        }
        if (uid == null || data['uid'] != uid) {
          await _plugin.cancel(id: request.id);
        }
      } on Object {
        // Unknown notifications are not assumed to belong to a feature account.
      }
    }
  }

  static String _accountMetadataKey(String key, String uid) {
    final token = base64Url.encode(utf8.encode(uid)).replaceAll('=', '');
    return '${key}_account_$token';
  }

  static bool _isCurrentAccount(int generation, String uid) =>
      generation == _notificationGeneration &&
      _activeAccountUid == uid &&
      _accountSession?.current?.userId == uid;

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
    final context = _accountSession?.current;
    final uid = context?.userId;
    final repository = _pomodorosRepository;
    if (context == null ||
        uid == null ||
        repository == null ||
        appNavigatorKey.currentState == null) {
      return;
    }
    final profiles = await repository.getPomodoros().first;
    if (!(_accountSession?.isCurrent(context) ?? false)) return;
    for (final model in profiles) {
      if (model.pomodoroId == templateId && model.isValid) {
        appNavigatorKey.currentState?.pushNamedAndRemoveUntil(
          RouteName.TIMER,
          (route) => route.isFirst,
          arguments: model,
        );
        return;
      }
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
        _basicTaskChannelId,
        'Task Reminders',
        description: 'Standard reminders for your tasks',
      ),
    );
    await androidPlatform.createNotificationChannel(
      AndroidNotificationChannel(
        _importantTaskChannelId,
        'Important Task Reminders',
        description: 'Priority reminders for important tasks',
        importance: Importance.max,
        sound: const RawResourceAndroidNotificationSound('todo_important'),
        vibrationPattern: Int64List.fromList([0, 450, 250, 450, 250, 700]),
        audioAttributesUsage: AudioAttributesUsage.alarm,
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

  static Future<Map<int, TodoReminderStatus>>
      reconcileTaskNotifications() async {
    final context = _accountSession?.current;
    final repository = _todosRepository;
    final generation = _notificationGeneration;
    if (context == null ||
        repository == null ||
        _activeAccountUid != context.userId) {
      return const {};
    }
    final tasks = await repository.getTodos().first;
    if (!_isCurrentAccount(generation, context.userId)) return const {};
    return _enqueueTaskReconciliation(tasks, generation, context.userId);
  }

  static Future<Map<int, TodoReminderStatus>> _reconcileTaskList(
    Iterable<TaskModel> tasks,
    int generation,
    String uid,
  ) async {
    final preferences = _sharedPreferences;
    if (preferences == null || !_isCurrentAccount(generation, uid)) {
      return const {};
    }
    try {
      final localZone = await FlutterTimezone.getLocalTimezone();
      if (tz.local.name != localZone.identifier) {
        tz.setLocalLocation(tz.getLocation(localZone.identifier));
      }
    } on Object {
      // Keep the last successfully resolved local zone if lookup is unavailable.
    }

    final taskList = tasks.toList(growable: false);
    final pending = await _plugin.pendingNotificationRequests();
    if (!_isCurrentAccount(generation, uid)) return const {};
    final owned = <int>{};
    for (final request in pending) {
      final payload = request.payload;
      if (payload == null) continue;
      try {
        final decoded = Map<String, dynamic>.from(json.decode(payload) as Map);
        if (decoded['type'] == _taskType &&
            decoded['uid'] == uid &&
            decoded['id'] is int) {
          owned.add(request.id);
        }
      } on Object {
        // Leave malformed and unrelated notification payloads untouched.
      }
    }

    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final enabled = await _notificationsEnabled();
    if (!_isCurrentAccount(generation, uid)) return const {};
    if (!enabled) {
      for (final id in owned) {
        if (!_isCurrentAccount(generation, uid)) return const {};
        await _plugin.cancel(id: id);
      }
      return {
        for (final task in taskList)
          task.taskId: task.isTime && !task.isChecked
              ? TodoReminderStatus.denied
              : TodoReminderStatus.disabled,
      };
    }

    final habitOwned = _pendingIdsWithType(pending, _habitType, uid: uid);
    final otherPendingCount = pending.length - owned.length - habitOwned.length;
    final limit = defaultTargetPlatform == TargetPlatform.iOS ? 64 : 40;
    final totalSlots = (limit - otherPendingCount).clamp(0, limit);
    final now = DateTime.now();
    final taskDemand = const TodoReminderPlanner()
        .plan(tasks: taskList, now: now, capacity: 10000)
        .scheduled
        .length;
    final activeHabits = _habitsRepository == null
        ? const <HabitModel>[]
        : await _habitsRepository!.getHabits().first;
    if (!_isCurrentAccount(generation, uid)) return const {};
    final habitDemand = const HabitReminderPlanner()
        .plan(habits: activeHabits, now: now, capacity: 10000)
        .length;
    final featureBudgets = const TodoReminderCapacityPlanner().plan(
      capacity: totalSlots,
      taskDemand: taskDemand,
      habitDemand: habitDemand,
    );
    final plan = const TodoReminderPlanner().plan(
      tasks: taskList,
      now: now,
      capacity: featureBudgets.tasks,
    );
    final selected = plan.scheduled;
    final selectedIds = <int>{
      for (final task in selected) _taskNotificationId(task.taskId, uid),
    };

    // Cancel obsolete schedules, including the old taskId-based identity.
    for (final id in owned) {
      if (!_isCurrentAccount(generation, uid)) return const {};
      if (!selectedIds.contains(id)) await _plugin.cancel(id: id);
    }
    var exactAllowed = defaultTargetPlatform != TargetPlatform.android;
    if (!exactAllowed) {
      try {
        exactAllowed = await android?.canScheduleExactNotifications() ?? false;
      } on Object {
        exactAllowed = false;
      }
    }
    final statuses = <int, TodoReminderStatus>{};
    for (final task in taskList.where(
      (task) =>
          !task.isTime ||
          task.isChecked ||
          !task.dateTime.isAfter(DateTime.now()),
    )) {
      if (!_isCurrentAccount(generation, uid)) return const {};
      await _plugin.cancel(id: _taskNotificationId(task.taskId, uid));
      statuses[task.taskId] = !task.isTime
          ? TodoReminderStatus.disabled
          : task.isChecked
              ? TodoReminderStatus.disabled
              : TodoReminderStatus.past;
    }
    for (final task in plan.deferred) {
      statuses[task.taskId] = TodoReminderStatus.deferred;
    }
    for (final task in selected) {
      if (!_isCurrentAccount(generation, uid)) return const {};
      final result = await _scheduleTask(
        task,
        exactAllowed: exactAllowed,
        uid: uid,
        generation: generation,
      );
      statuses[task.taskId] = result;
    }
    return statuses;
  }

  static Set<int> _pendingIdsWithType(
    Iterable<PendingNotificationRequest> pending,
    String type, {
    String? uid,
  }) {
    final ids = <int>{};
    for (final request in pending) {
      final payload = request.payload;
      if (payload == null) continue;
      try {
        final decoded = Map<String, dynamic>.from(json.decode(payload) as Map);
        if (decoded['type'] == type &&
            (uid == null ? decoded['uid'] == null : decoded['uid'] == uid)) {
          ids.add(request.id);
        }
      } on Object {
        // Malformed and unrelated notification payloads are not owned here.
      }
    }
    return ids;
  }

  static Future<bool> _notificationsEnabled() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await android?.areNotificationsEnabled() ?? true;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final darwin = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      final permission = await darwin?.checkPermissions();
      return permission == null ||
          permission.isEnabled ||
          permission.isProvisionalEnabled;
    }
    return true;
  }

  static int _taskNotificationId(int taskId, String uid) =>
      TaskNotificationIdentity.forTask(taskId, userId: uid);

  static Future<TodoReminderStatus> _scheduleTask(
    TaskModel task, {
    required bool exactAllowed,
    required String uid,
    required int generation,
  }) async {
    final date = tz.TZDateTime.from(task.dateTime, tz.local);
    if (!task.isTime) return TodoReminderStatus.disabled;
    if (task.isChecked) return TodoReminderStatus.disabled;
    if (!date.isAfter(tz.TZDateTime.now(tz.local))) {
      return TodoReminderStatus.past;
    }
    final important =
        todoReminderPriority(task.tags) == TodoReminderPriority.important;
    final id = _taskNotificationId(task.taskId, uid);
    final body = task.description.trim().isEmpty
        ? task.title.trim()
        : '${task.title.trim()} — ${task.description.trim()}';
    final details = _notificationDetails(
      channelId: important ? _importantTaskChannelId : _basicTaskChannelId,
      channelName: important ? 'Important Task Reminders' : 'Task Reminders',
      channelDescription: important
          ? 'Priority reminders for important tasks'
          : 'Standard reminders for your tasks',
      importantTask: important,
    );

    Future<void> schedule(AndroidScheduleMode mode) {
      if (!_isCurrentAccount(generation, uid)) {
        return Future.error(StateError('Notification account changed.'));
      }
      return _plugin.zonedSchedule(
        id: id,
        title: important ? 'Important Task Reminder' : 'Task Reminder',
        body: body,
        scheduledDate: date,
        notificationDetails: details,
        payload: json.encode(_payloadFor(_taskType, task.taskId, uid: uid)),
        androidScheduleMode: mode,
      );
    }

    if (defaultTargetPlatform != TargetPlatform.android) {
      try {
        await schedule(AndroidScheduleMode.exactAllowWhileIdle);
        return TodoReminderStatus.scheduledExact;
      } on Object {
        return await _notificationsEnabled()
            ? TodoReminderStatus.failed
            : TodoReminderStatus.denied;
      }
    }
    if (exactAllowed) {
      try {
        await schedule(AndroidScheduleMode.exactAllowWhileIdle);
        return TodoReminderStatus.scheduledExact;
      } on Object {
        // Exact access can be revoked after the capability check.
      }
    }
    try {
      await schedule(AndroidScheduleMode.inexactAllowWhileIdle);
      return TodoReminderStatus.scheduledInexact;
    } on Object {
      return await _notificationsEnabled()
          ? TodoReminderStatus.failed
          : TodoReminderStatus.denied;
    }
  }

  static Future<void> _requestPermissions() async {
    final preferences = _sharedPreferences;
    if (preferences?.getBool(_notificationPermissionPromptedKey) == true) {
      return;
    }
    final androidPlatform = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlatform?.requestNotificationsPermission();
    // Exact-alarm access is checked at scheduling time. Reminders degrade to
    // inexact delivery instead of opening privileged settings during startup.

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
    await preferences?.setBool(_notificationPermissionPromptedKey, true);
  }

  static NotificationDetails _notificationDetails({
    required String channelId,
    required String channelName,
    required String channelDescription,
    bool habitAlarm = false,
    bool importantTask = false,
  }) {
    final taskChannel =
        importantTask ? _importantTaskChannelId : _basicTaskChannelId;
    return NotificationDetails(
      android: AndroidNotificationDetails(
        habitAlarm ? channelId : taskChannel,
        habitAlarm
            ? channelName
            : importantTask
                ? 'Important Task Reminders'
                : 'Task Reminders',
        channelDescription: habitAlarm
            ? channelDescription
            : importantTask
                ? 'Priority reminders for important tasks'
                : 'Standard reminders for your tasks',
        importance: habitAlarm
            ? Importance.max
            : importantTask
                ? Importance.max
                : Importance.defaultImportance,
        priority: habitAlarm
            ? Priority.high
            : importantTask
                ? Priority.max
                : Priority.defaultPriority,
        category: habitAlarm
            ? AndroidNotificationCategory.alarm
            : importantTask
                ? AndroidNotificationCategory.alarm
                : AndroidNotificationCategory.reminder,
        sound: !habitAlarm && importantTask
            ? const RawResourceAndroidNotificationSound('todo_important')
            : null,
        audioAttributesUsage: habitAlarm
            ? AudioAttributesUsage.alarm
            : importantTask
                ? AudioAttributesUsage.alarm
                : AudioAttributesUsage.notification,
        vibrationPattern: habitAlarm
            ? Int64List.fromList([0, 350, 200, 350])
            : importantTask
                ? Int64List.fromList([0, 450, 250, 450, 250, 700])
                : null,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        presentBanner: true,
        presentList: true,
        interruptionLevel: habitAlarm || importantTask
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

  static Map<String, dynamic> _payloadFor(
    String type,
    int id, {
    required String uid,
    int? day,
  }) {
    return {
      'type': type,
      'id': id,
      'uid': uid,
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

    final generation = _notificationGeneration;
    final typeValue = data['type'];
    if (typeValue is! String) return;
    final type = typeValue;
    if (type == 'pomodoro') {
      final uid = data['uid'];
      if (uid is! String ||
          uid != _activeAccountUid ||
          _accountSession?.current?.userId != uid) {
        return;
      }
      final templateValue = data['templateId'];
      final templateId = templateValue is int ? templateValue : null;
      if (templateId != null) await _openPomodoro(templateId);
      return;
    }
    final idValue = data['id'];
    if (idValue is! int) return;
    final id = idValue;
    final uid = data['uid'];
    if (uid is! String ||
        uid != _activeAccountUid ||
        _accountSession?.current?.userId != uid) {
      return;
    }

    if (type == _taskType) {
      final task = await _getTaskById(id, uid);
      if (!_isCurrentAccount(generation, uid)) return;
      final navigator = appNavigatorKey.currentState;
      if (task != null && navigator != null && _activeTaskDetailId != id) {
        _activeTaskDetailId = id;
        navigator.pushNamed(RouteName.TASKDETAIL, arguments: task);
      }
      return;
    }

    if (type == _habitType) {
      final habit = await _getHabitById(id, uid);
      if (!_isCurrentAccount(generation, uid)) return;
      final occurrenceValue = data['occurrenceId'];
      if (data.containsKey('occurrenceId') && occurrenceValue is! String) {
        return;
      }
      final occurrenceId = occurrenceValue is String ? occurrenceValue : null;
      final occurrenceIsCurrent = occurrenceId == null ||
          habit?.occurrences.any((item) => item['id'] == occurrenceId) == true;
      if (habit != null && occurrenceIsCurrent) {
        await processDueHabitNotifications();
        appNavigatorKey.currentState
            ?.pushNamed(RouteName.HABITDETAIL, arguments: habit);
      }
    }
  }

  static void onTaskDetailRoutePopped() {
    _activeTaskDetailId = null;
  }

  static void onTaskDetailRoutePushed(Object? arguments) {
    _activeTaskDetailId = arguments is TaskModel ? arguments.taskId : null;
  }

  static Future<TaskModel?> _getTaskById(int id, String uid) async {
    final context = _accountSession?.current;
    final repository = _todosRepository;
    if (context == null || context.userId != uid || repository == null) {
      return null;
    }
    final tasks = await repository.getTodos().first;
    if (!_isCurrentAccount(_notificationGeneration, uid)) return null;
    for (final task in tasks) {
      if (task.taskId == id) return task;
    }
    return null;
  }

  static Future<HabitModel?> _getHabitById(int id, String uid) async {
    final context = _accountSession?.current;
    final repository = _habitsRepository;
    if (context == null || context.userId != uid || repository == null) {
      return null;
    }
    final habits = await repository.getHabits().first;
    if (!_isCurrentAccount(_notificationGeneration, uid)) return null;
    for (final habit in habits) {
      if (habit.habitId == id) return habit;
    }
    return null;
  }

  static Future<TodoReminderStatus> scheduleTaskNotification(
    TaskModel taskModel,
  ) async {
    final statuses = await reconcileTaskNotifications();
    return statuses[taskModel.taskId] ?? TodoReminderStatus.failed;
  }

  static Future<Map<int, TodoReminderStatus>> reconcileTasks(
    Iterable<TaskModel> tasks,
  ) {
    final stableTasks = tasks.toList(growable: false);
    final context = _accountSession?.current;
    final generation = _notificationGeneration;
    if (context == null ||
        context.userId != _activeAccountUid ||
        _todosRepository == null) {
      return Future.value(const {});
    }
    return _enqueueTaskReconciliation(stableTasks, generation, context.userId);
  }

  static Future<Map<int, TodoReminderStatus>> _enqueueTaskReconciliation(
    Iterable<TaskModel> stableTasks,
    int generation,
    String uid,
  ) {
    final result = _notificationReconciliationQueue.then(
      (_) => _reconcileTaskList(stableTasks, generation, uid),
    );
    _notificationReconciliationQueue = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  static Future<void> scheduleHabitNotification(
    HabitModel habitModel,
    int day,
  ) =>
      reconcileHabitNotifications();

  static Future<void> reconcileHabitNotifications() {
    final context = _accountSession?.current;
    final generation = _notificationGeneration;
    if (context == null || context.userId != _activeAccountUid) {
      return Future.value();
    }
    final result = _notificationReconciliationQueue.then(
      (_) => _reconcileHabitNotifications(generation, context.userId),
    );
    _notificationReconciliationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  static Future<void> _reconcileHabitNotifications(
    int generation,
    String uid,
  ) async {
    final preferences = _sharedPreferences;
    final habitsRepository = _habitsRepository;
    final todosRepository = _todosRepository;
    if (preferences == null ||
        habitsRepository == null ||
        todosRepository == null ||
        !_isCurrentAccount(generation, uid)) {
      return;
    }

    try {
      final timezone = await FlutterTimezone.getLocalTimezone();
      if (tz.local.name != timezone.identifier) {
        tz.setLocalLocation(tz.getLocation(timezone.identifier));
      }
    } on Object {
      // Use the last valid timezone if the platform lookup is temporarily unavailable.
    }

    var habits = await habitsRepository.getHabits().first;
    if (!_isCurrentAccount(generation, uid)) return;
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
      if (!_isCurrentAccount(generation, uid)) return;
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
      if (!_isCurrentAccount(generation, uid)) return;
    }
    habits = await habitsRepository.getHabits().first;
    if (!_isCurrentAccount(generation, uid)) return;
    final idKey = _accountMetadataKey(_habitNotificationIdsKey, uid);
    final immediateKey = _accountMetadataKey(_habitImmediateKey, uid);
    final schedulesKey = _accountMetadataKey(_habitSchedulesKey, uid);
    final rawIds = preferences.getString(idKey);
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
          if (decoded['type'] == _habitType && decoded['uid'] == uid) {
            pendingHabitIds.add(item.id);
          }
          if (decoded['type'] == _habitType &&
              decoded['uid'] == uid &&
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
    final planned = const HabitReminderPlanner()
        .plan(habits: habits, now: now, capacity: 10000);
    final taskIds = _pendingIdsWithType(pending, _taskType, uid: uid);
    final otherPendingCount =
        pending.length - pendingHabitIds.length - taskIds.length;
    final limit = defaultTargetPlatform == TargetPlatform.iOS ? 64 : 40;
    final totalSlots = (limit - otherPendingCount).clamp(0, limit);
    final activeTasks = await todosRepository.getTodos().first;
    if (!_isCurrentAccount(generation, uid)) return;
    final taskDemand = const TodoReminderPlanner()
        .plan(tasks: activeTasks, now: DateTime.now(), capacity: 10000)
        .scheduled
        .length;
    final featureBudgets = const TodoReminderCapacityPlanner().plan(
      capacity: totalSlots,
      taskDemand: taskDemand,
      habitDemand: planned.length,
    );
    final budget = featureBudgets.habits;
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
    await preferences.setString(idKey, json.encode(ids));

    if (!_isCurrentAccount(generation, uid)) return;
    final immediateRaw = preferences.getString(immediateKey);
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
        'uid': uid,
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
        if (!_isCurrentAccount(generation, uid)) return;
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
        if (!_isCurrentAccount(generation, uid)) return;
        await _plugin.show(
          id: item.id,
          title: 'Upcoming Habit - ${item.habit.title}',
          body: 'Your habit starts soon.',
          notificationDetails: details,
          payload: payload,
        );
        await preferences.setString(
          immediateKey,
          json.encode(immediate.toList()),
        );
      }
    }
    if (!_isCurrentAccount(generation, uid)) return;
    await preferences.setString(
      immediateKey,
      json.encode(immediate.toList()),
    );
    await preferences.setString(
      schedulesKey,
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
    final context = _accountSession?.current;
    final uid = context?.userId;
    final generation = _notificationGeneration;
    if (uid == null || !_isCurrentAccount(generation, uid)) return;
    if (defaultTargetPlatform == TargetPlatform.android) {
      // Android's elapsed-realtime AlarmManager is owned by the foreground
      // service; its receiver reconciles the shared runtime snapshot.
      return;
    }
    final result = _notificationReconciliationQueue.then(
      (_) => _schedulePomodoroCompletion(runtime, uid, generation),
    );
    _notificationReconciliationQueue = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    await result;
  }

  static Future<void> _schedulePomodoroCompletion(
    PomodoroRuntime runtime,
    String uid,
    int generation,
  ) async {
    if (!_isCurrentAccount(generation, uid)) return;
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
        'uid': uid,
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
  ) async {
    await _plugin.cancel(id: _pomodoroNotificationId(runtime));
    await reconcileTaskNotifications();
    await reconcileHabitNotifications();
  }

  static Future<void> cancelTask(int taskId) async {
    final uid = _activeAccountUid;
    if (uid == null || _accountSession?.current?.userId != uid) return;
    await _plugin.cancel(id: _taskNotificationId(taskId, uid));
  }

  static Future<void> cancelHabit(int habitId, int day) async {
    final preferences = _sharedPreferences;
    final uid = _activeAccountUid;
    if (preferences == null ||
        uid == null ||
        _accountSession?.current?.userId != uid) {
      return;
    }
    final idKey = _accountMetadataKey(_habitNotificationIdsKey, uid);
    final immediateKey = _accountMetadataKey(_habitImmediateKey, uid);
    final schedulesKey = _accountMetadataKey(_habitSchedulesKey, uid);
    final raw = preferences.getString(idKey);
    if (raw == null) return;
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
    await preferences.setString(idKey, json.encode(ids));
    final immediateRaw = preferences.getString(immediateKey);
    if (immediateRaw != null) {
      final immediate = (json.decode(immediateRaw) as List)
          .whereType<String>()
          .where((key) => !key.startsWith('$habitId:'))
          .toList();
      await preferences.setString(immediateKey, json.encode(immediate));
    }
    final schedulesRaw = preferences.getString(schedulesKey);
    if (schedulesRaw != null) {
      final schedules = Map<String, dynamic>.from(
        json.decode(schedulesRaw) as Map,
      );
      schedules.removeWhere((id, _) => removedIds.contains(int.tryParse(id)));
      await preferences.setString(
        schedulesKey,
        json.encode(schedules),
      );
      await reconcileTaskNotifications();
    }
  }

  static Future<void> cancelHabitAll(HabitModel habitModel) async {
    await cancelHabit(habitModel.habitId, 0);
  }
}

class NotificationTodoReminderService implements TodoReminderService {
  const NotificationTodoReminderService();

  @override
  Future<TodoReminderStatus> reconcileTask(TaskModel task) async {
    try {
      final statuses = await NotificationService.reconcileTaskNotifications();
      return statuses[task.taskId] ?? TodoReminderStatus.failed;
    } on Object catch (error, stackTrace) {
      debugPrint('Task reminder reconciliation failed: $error\n$stackTrace');
      return TodoReminderStatus.failed;
    }
  }

  @override
  Future<void> cancelTask(int taskId) => NotificationService.cancelTask(taskId);

  @override
  Future<void> reconcileAll(Iterable<TaskModel> tasks) async {
    try {
      await NotificationService.reconcileTasks(tasks);
    } on Object catch (error, stackTrace) {
      debugPrint('Task reminder reconciliation failed: $error\n$stackTrace');
    }
  }
}

Future<void> initializeNotificationService({
  required SharedPreferences sharedPreferences,
  required AccountContextSession session,
  required TodosRepository todosRepository,
  required HabitsRepository habitsRepository,
  required PomodorosRepository pomodorosRepository,
  bool requestPermissions = true,
}) {
  return NotificationService.initialize(
    sharedPreferences: sharedPreferences,
    session: session,
    todosRepository: todosRepository,
    habitsRepository: habitsRepository,
    pomodorosRepository: pomodorosRepository,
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

Future<void> reconcileTaskNotifications() async {
  try {
    await NotificationService.reconcileTaskNotifications();
  } on Object catch (error, stackTrace) {
    debugPrint('Task reminder reconciliation failed: $error\n$stackTrace');
  }
}

Future<TodoReminderStatus> createTaskNotification(TaskModel taskModel) {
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
