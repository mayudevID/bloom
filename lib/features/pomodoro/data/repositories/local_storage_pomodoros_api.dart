// ignore_for_file: avoid_renaming_method_parameters, depend_on_referenced_packages

import 'dart:convert';

import '../models/pomodoro_model.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/subjects.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pomodoros_api.dart';

class LocalStoragePomodorosApi extends PomodorosApi {
  LocalStoragePomodorosApi({
    required SharedPreferences plugin,
  }) : _plugin = plugin {
    _init();
  }

  final SharedPreferences _plugin;

  final _pomodoroStreamController =
      BehaviorSubject<List<PomodoroModel>>.seeded(const []);
  final _pomodoroRecentListStreamController =
      BehaviorSubject<PomodoroModel>.seeded(PomodoroModel.empty);

  @visibleForTesting
  static const kPomodorosCollectionKey = '__pomodoros_collection_key__';
  static const kPomodorosRlCollectionKey = '__pomodoroRl_collection_key__';

  String? _getValue(String key) => _plugin.getString(key);
  Future<void> _setValue(String key, String value) =>
      _plugin.setString(key, value);

  String? _getValueRl(String key) => _plugin.getString(key);
  Future<void> _setValueRl(String key, String value) =>
      _plugin.setString(key, value);

  void _init() {
    final pomodorosJson = _getValue(kPomodorosCollectionKey);
    if (pomodorosJson != null) {
      final pomodoros = <PomodoroModel>[];
      try {
        for (final jsonMap in json.decode(pomodorosJson) as List) {
          try {
            final model = PomodoroModel.fromJson(
              Map<String, dynamic>.from(jsonMap as Map),
            );
            if (model.isValid) pomodoros.add(model);
          } on Object {
            continue;
          }
        }
      } on Object {
        // Ignore an unreadable collection rather than crashing app startup.
      }
      _pomodoroStreamController.add(pomodoros);
    } else {
      _pomodoroStreamController.add(const []);
    }

    final pomodoroRecentList = _getValueRl(kPomodorosRlCollectionKey);
    if (pomodoroRecentList != null) {
      try {
        final pomodoro = PomodoroModel.fromJson(
          Map<String, dynamic>.from(json.decode(pomodoroRecentList) as Map),
        );
        _pomodoroRecentListStreamController.add(
          pomodoro.isValid ? pomodoro : PomodoroModel.empty,
        );
      } on Object {
        _pomodoroRecentListStreamController.add(PomodoroModel.empty);
      }
    } else {
      _pomodoroRecentListStreamController.add(PomodoroModel.empty);
    }
  }

  @override
  Stream<List<PomodoroModel>> getPomodoros() =>
      _pomodoroStreamController.asBroadcastStream();

  @override
  Stream<PomodoroModel> getRecentList() =>
      _pomodoroRecentListStreamController.asBroadcastStream();

  @override
  Future<void> savePomodoro(PomodoroModel pomodoroMo) {
    pomodoroMo.validate();
    final pomodoros = [..._pomodoroStreamController.value];
    final pomodoroIndex =
        pomodoros.indexWhere((t) => t.pomodoroId == pomodoroMo.pomodoroId);
    if (pomodoroIndex >= 0) {
      pomodoros[pomodoroIndex] = pomodoroMo;
    } else {
      pomodoros.add(pomodoroMo);
    }

    _pomodoroStreamController.add(pomodoros);
    return _setValue(kPomodorosCollectionKey, json.encode(pomodoros));
  }

  @override
  Future<void> saveRecentList(PomodoroModel pomodoroModel) {
    _pomodoroRecentListStreamController.add(pomodoroModel);
    return _setValueRl(
      kPomodorosRlCollectionKey,
      json.encode(pomodoroModel.toJson()),
    );
  }

  @override
  Future<void> deletePomodoro(String id) async {
    final pomodoros = [..._pomodoroStreamController.value];
    final pomodoroIndex =
        pomodoros.indexWhere((t) => t.pomodoroId == int.tryParse(id));
    if (pomodoroIndex == -1) {
      throw PomodorosNotFoundException();
    } else {
      pomodoros.removeAt(pomodoroIndex);
      _pomodoroStreamController.add(pomodoros);
      return _setValue(kPomodorosCollectionKey, json.encode(pomodoros));
    }
  }

  @override
  Future<void> saveFromBackup(List<PomodoroModel> listPomodoro) {
    _pomodoroStreamController.add(listPomodoro);
    return _setValue(kPomodorosCollectionKey, json.encode(listPomodoro));
  }

  @override
  Future<int> clearCompleted() async {
    await _plugin.remove(kPomodorosCollectionKey);
    await _plugin.remove(kPomodorosRlCollectionKey);
    _pomodoroStreamController.add([]);
    _pomodoroRecentListStreamController.add(PomodoroModel.empty);
    return 1;
  }

  @override
  Future<int> completeAll({required bool isCompleted}) {
    throw UnimplementedError();
  }

  // @override
  // Future<int> clearCompleted() async {
  //   final pomodoros = [..._pomodoroStreamController.value];
  //   final completedPomodorossAmount = pomodoros.where((t) => t.isCompleted).length;
  //   pomodoros.removeWhere((t) => t.isCompleted);
  //   _pomodoroStreamController.add(pomodoros);
  //   await _setValue(kPomodorossCollectionKey, json.encode(pomodoros));
  //   return completedPomodorossAmount;
  // }

  // @override
  // Future<int> completeAll({required bool isCompleted}) async {
  //   final pomodoros = [..._pomodoroStreamController.value];
  //   final changedPomodorossAmount =
  //       pomodoros.where((t) => t.isCompleted != isCompleted).length;
  //   final newPomodoross = [
  //     for (final pomodoro in pomodoros) pomodoro.copyWith(isCompleted: isCompleted)
  //   ];
  //   _pomodoroStreamController.add(newPomodoross);
  //   await _setValue(kPomodorossCollectionKey, json.encode(newPomodoross));
  //   return changedPomodorossAmount;
  // }
}
