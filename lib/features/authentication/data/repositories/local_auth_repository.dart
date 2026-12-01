// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rxdart/rxdart.dart';
import '../models/user_data.dart';

class LocalUserDataRepository {
  LocalUserDataRepository({
    required SharedPreferences sharedPreferences,
  }) : _sharedPreferences = sharedPreferences {
    _init();
  }

  final SharedPreferences _sharedPreferences;

  static const kUserDataKey = '__userdata_key__';
  static Future<void> _mutationQueue = Future<void>.value();

  static Future<T> _serialize<T>(Future<T> Function() mutation) {
    final result = _mutationQueue.then((_) => mutation());
    _mutationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  final _userStreamController =
      BehaviorSubject<UserData>.seeded(UserData.empty);

  void _init() {
    final userDataJson = _sharedPreferences.getString(kUserDataKey);
    if (userDataJson == null) {
      _userStreamController.add(UserData.empty);
    } else {
      _userStreamController.add(UserData.fromJson(json.decode(userDataJson)));
    }
  }

  Stream<UserData> getUserData() => _userStreamController.asBroadcastStream();
  UserData getUserDataDirect() {
    final raw = _sharedPreferences.getString(kUserDataKey);
    return raw == null ? UserData.empty : UserData.fromJson(json.decode(raw));
  }

  String? get currentUserId => getUserDataDirect().userId;

  Future<void> saveUserData(UserData userData) async {
    await _serialize(() async {
      await _sharedPreferences.reload();
      final serialized = userData.toJson();
      final previousRaw = _sharedPreferences.getString(kUserDataKey);
      if (previousRaw != null) {
        final previous = Map<String, dynamic>.from(
          json.decode(previousRaw) as Map,
        );
        if (previous['userId'] == userData.userId) {
          // A stale profile snapshot must not erase newer focus statistics.
          serialized['totalFocus'] =
              previous['totalFocus'] ?? userData.totalFocus;
          if (previous['creditedPomodoroRuns'] != null) {
            serialized['creditedPomodoroRuns'] =
                previous['creditedPomodoroRuns'];
          }
        }
      }
      await _sharedPreferences.setString(kUserDataKey, json.encode(serialized));
      _userStreamController.add(UserData.fromJson(serialized));
    });
  }

  /// Applies a profile change to the latest persisted value while holding the
  /// same mutation queue used by Pomodoro credits and ordinary profile saves.
  Future<UserData?> updateUserData({
    required String? expectedUserId,
    required UserData Function(UserData current) update,
  }) {
    return _serialize(() async {
      if (expectedUserId == null) return null;
      await _sharedPreferences.reload();
      final raw = _sharedPreferences.getString(kUserDataKey);
      if (raw == null) return null;
      final current = UserData.fromJson(json.decode(raw));
      if (current.userId != expectedUserId) return null;
      final updated = update(current);
      if (updated.userId != current.userId) {
        throw ArgumentError(
          'A profile update cannot change the user identity.',
        );
      }
      final serialized = updated.toJson();
      final previous = Map<String, dynamic>.from(json.decode(raw) as Map);
      if (previous['creditedPomodoroRuns'] != null) {
        serialized['creditedPomodoroRuns'] = previous['creditedPomodoroRuns'];
      }
      if (json.encode(previous) == json.encode(serialized)) return current;
      await _sharedPreferences.setString(kUserDataKey, json.encode(serialized));
      _userStreamController.add(UserData.fromJson(serialized));
      return UserData.fromJson(serialized);
    });
  }

  /// Atomically records a completed Pomodoro credit with the updated balance
  /// in the same preferences value, so callback retries cannot double-credit.
  Future<bool> creditPomodoroOnce({
    required String runId,
    required String userId,
    required double hours,
  }) async {
    return _serialize(() async {
      await _sharedPreferences.reload();
      final raw = _sharedPreferences.getString(kUserDataKey);
      if (raw == null) return false;
      final jsonMap = Map<String, dynamic>.from(json.decode(raw) as Map);
      final current = UserData.fromJson(jsonMap);
      if (current.userId != userId) return false;
      final credited = List<String>.from(
        jsonMap['creditedPomodoroRuns'] as List? ?? const <String>[],
      );
      if (credited.contains(runId)) {
        _userStreamController.add(current);
        return false;
      }
      jsonMap['totalFocus'] = current.totalFocus + hours;
      jsonMap['creditedPomodoroRuns'] = [...credited, runId];
      await _sharedPreferences.setString(kUserDataKey, json.encode(jsonMap));
      _userStreamController.add(UserData.fromJson(jsonMap));
      return true;
    });
  }

  Future<void> deleteUserData() async {
    await _sharedPreferences.remove(kUserDataKey);
    _userStreamController.add(UserData.empty);
  }
}
