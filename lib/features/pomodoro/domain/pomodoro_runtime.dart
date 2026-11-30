import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/models/pomodoro_model.dart';

enum PomodoroRuntimeStatus {
  running,
  paused,
  awaitingNextSession,
  completed,
  cancelled,
}

/// Durable run state. Template serialization remains unchanged.
class PomodoroRuntime {
  const PomodoroRuntime({
    required this.schemaVersion,
    required this.runId,
    required this.templateId,
    required this.userId,
    required this.title,
    required this.durationMinutes,
    required this.totalSessions,
    required this.sessionIndex,
    required this.completedSessions,
    required this.status,
    required this.sessionStartedAtMs,
    required this.sessionDeadlineMs,
    required this.remainingMs,
    required this.generation,
    required this.completionIds,
    required this.focusCredited,
  });

  factory PomodoroRuntime.fromJson(Map<String, dynamic> json) {
    final status = PomodoroRuntimeStatus.values.firstWhere(
      (value) => value.toString().split('.').last == json['status'],
    );
    final runtime = PomodoroRuntime(
      schemaVersion: json['schemaVersion'] as int,
      runId: json['runId'] as String,
      templateId: json['templateId'] as int,
      userId: json['userId'] as String?,
      title: json['title'] as String,
      durationMinutes: json['durationMinutes'] as int,
      totalSessions: json['totalSessions'] as int,
      sessionIndex: json['sessionIndex'] as int,
      completedSessions: json['completedSessions'] as int,
      status: status,
      sessionStartedAtMs: json['sessionStartedAtMs'] as int?,
      sessionDeadlineMs: json['sessionDeadlineMs'] as int?,
      remainingMs: json['remainingMs'] as int,
      generation: json['generation'] as int,
      completionIds: List<String>.from(json['completionIds'] as List),
      focusCredited: json['focusCredited'] as bool,
    );
    runtime.validate();
    return runtime;
  }

  static const currentSchemaVersion = 1;
  final int schemaVersion;
  final String runId;
  final int templateId;
  final String? userId;
  final String title;
  final int durationMinutes;
  final int totalSessions;
  final int sessionIndex;
  final int completedSessions;
  final PomodoroRuntimeStatus status;
  final int? sessionStartedAtMs;
  final int? sessionDeadlineMs;
  final int remainingMs;
  final int generation;
  final List<String> completionIds;
  final bool focusCredited;

  bool get isRestorable =>
      status == PomodoroRuntimeStatus.running ||
      status == PomodoroRuntimeStatus.paused ||
      status == PomodoroRuntimeStatus.awaitingNextSession;

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'runId': runId,
        'templateId': templateId,
        'userId': userId,
        'title': title,
        'durationMinutes': durationMinutes,
        'totalSessions': totalSessions,
        'sessionIndex': sessionIndex,
        'completedSessions': completedSessions,
        'status': status.toString().split('.').last,
        'sessionStartedAtMs': sessionStartedAtMs,
        'sessionDeadlineMs': sessionDeadlineMs,
        'remainingMs': remainingMs,
        'generation': generation,
        'completionIds': completionIds,
        'focusCredited': focusCredited,
        'notificationIds': {
          'ongoing': 2100000001,
          'completion':
              1000000000 + _stableNotificationHash('$runId:$sessionIndex'),
        },
      };

  static int _stableNotificationHash(String value) {
    var hash = 0;
    for (final codeUnit in value.codeUnits) {
      hash = (31 * hash + codeUnit) & 0x3fffffff;
    }
    return hash;
  }

  void validate() {
    if (schemaVersion != currentSchemaVersion ||
        runId.isEmpty ||
        title.trim().isEmpty ||
        durationMinutes < PomodoroModel.minDurationMinutes ||
        durationMinutes > PomodoroModel.maxDurationMinutes ||
        totalSessions < PomodoroModel.minSessions ||
        totalSessions > PomodoroModel.maxSessions ||
        sessionIndex < 1 ||
        sessionIndex > totalSessions ||
        completedSessions < 0 ||
        completedSessions > totalSessions ||
        remainingMs < 0 ||
        remainingMs > durationMinutes * Duration.millisecondsPerMinute ||
        generation < 0 ||
        (status == PomodoroRuntimeStatus.running &&
            (sessionDeadlineMs == null ||
                sessionStartedAtMs == null ||
                completedSessions != sessionIndex - 1)) ||
        (status == PomodoroRuntimeStatus.paused &&
            completedSessions != sessionIndex - 1) ||
        (status == PomodoroRuntimeStatus.awaitingNextSession &&
            completedSessions != sessionIndex) ||
        (status == PomodoroRuntimeStatus.completed &&
            completedSessions != totalSessions)) {
      throw const FormatException('Invalid Pomodoro runtime state.');
    }
  }

  PomodoroRuntime copyWith({
    PomodoroRuntimeStatus? status,
    int? sessionStartedAtMs,
    int? sessionDeadlineMs,
    int? remainingMs,
    int? generation,
    int? completedSessions,
    List<String>? completionIds,
    bool? focusCredited,
    bool clearSessionTimestamps = false,
  }) =>
      PomodoroRuntime(
        schemaVersion: schemaVersion,
        runId: runId,
        templateId: templateId,
        userId: userId,
        title: title,
        durationMinutes: durationMinutes,
        totalSessions: totalSessions,
        sessionIndex: sessionIndex,
        completedSessions: completedSessions ?? this.completedSessions,
        status: status ?? this.status,
        sessionStartedAtMs: clearSessionTimestamps
            ? null
            : sessionStartedAtMs ?? this.sessionStartedAtMs,
        sessionDeadlineMs: clearSessionTimestamps
            ? null
            : sessionDeadlineMs ?? this.sessionDeadlineMs,
        remainingMs: remainingMs ?? this.remainingMs,
        generation: generation ?? this.generation,
        completionIds: completionIds ?? this.completionIds,
        focusCredited: focusCredited ?? this.focusCredited,
      );
}

abstract class PomodoroRuntimeStore {
  Future<PomodoroRuntime?> load();
  Future<void> save(PomodoroRuntime runtime);
  Future<void> clear();
}

class SharedPreferencesPomodoroRuntimeStore implements PomodoroRuntimeStore {
  SharedPreferencesPomodoroRuntimeStore(this.preferences);
  static const key = '__pomodoro_runtime_v1__';
  static Future<void> _mutationQueue = Future<void>.value();

  static Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _mutationQueue.then((_) => operation());
    _mutationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  final SharedPreferences preferences;

  @override
  Future<PomodoroRuntime?> load() => _serialize(() async {
        await preferences.reload();
        final value = preferences.getString(key);
        if (value == null) return null;
        try {
          final decoded = json.decode(value);
          if (decoded is! Map) throw const FormatException();
          final runtime = PomodoroRuntime.fromJson(
            Map<String, dynamic>.from(decoded),
          );
          return runtime.status == PomodoroRuntimeStatus.cancelled
              ? null
              : runtime;
        } on Object {
          await preferences.remove(key);
          return null;
        }
      });

  @override
  Future<void> save(PomodoroRuntime runtime) => _serialize(() async {
        runtime.validate();
        await preferences.setString(key, json.encode(runtime.toJson()));
      });

  @override
  Future<void> clear() => _serialize(() => preferences.remove(key));
}

class PomodoroRuntimeClock {
  PomodoroRuntimeClock({
    DateTime Function()? wallClock,
    Duration Function()? monotonicClock,
  })  : _wallClock = wallClock,
        _monotonicClock = monotonicClock,
        _startedAt = DateTime.now() {
    _stopwatch.start();
  }

  final DateTime _startedAt;
  final DateTime Function()? _wallClock;
  final Duration Function()? _monotonicClock;
  final Stopwatch _stopwatch = Stopwatch();

  DateTime get wallNow => _wallClock?.call() ?? DateTime.now();
  Duration get monotonicNow => _monotonicClock?.call() ?? _stopwatch.elapsed;
  DateTime get monotonicOrigin => _startedAt;
}
