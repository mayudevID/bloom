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
  UserData getUserDataDirect() => UserData.fromJson(
        json.decode(_sharedPreferences.getString(kUserDataKey) ?? ""),
      );

  Future<void> saveUserData(UserData userData) async {
    await _sharedPreferences.reload();
    _userStreamController.add(userData);
    final serialized = userData.toJson();
    final previousRaw = _sharedPreferences.getString(kUserDataKey);
    if (previousRaw != null) {
      final previous = Map<String, dynamic>.from(
        json.decode(previousRaw) as Map,
      );
      if (previous['userId'] == userData.userId &&
          previous['creditedPomodoroRuns'] != null) {
        serialized['creditedPomodoroRuns'] = previous['creditedPomodoroRuns'];
      }
    }
    await _sharedPreferences.setString(
      kUserDataKey,
      json.encode(serialized),
    );
  }

  /// Atomically records a completed Pomodoro credit with the updated balance
  /// in the same preferences value, so callback retries cannot double-credit.
  Future<bool> creditPomodoroOnce({
    required String runId,
    required String userId,
    required double hours,
  }) async {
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
  }

  Future<void> deleteUserData() async {
    await _sharedPreferences.remove(kUserDataKey);
    _userStreamController.add(UserData.empty);
  }
}
