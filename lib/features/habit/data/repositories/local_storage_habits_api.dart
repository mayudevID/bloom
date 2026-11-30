// ignore_for_file: avoid_renaming_method_parameters, depend_on_referenced_packages

import 'dart:convert';

import '../models/habit_model.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/subjects.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'habits_api.dart';

class LocalStorageHabitsApi extends HabitsApi {
  LocalStorageHabitsApi({
    required SharedPreferences plugin,
  }) : _plugin = plugin {
    _init();
  }

  final SharedPreferences _plugin;

  final _habitStreamController =
      BehaviorSubject<List<HabitModel>>.seeded(const []);

  @visibleForTesting
  static const kHabitsCollectionKey = '__habits_collection_key__';
  static Future<void> _mutationQueue = Future<void>.value();

  static Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _mutationQueue.then((_) => operation());
    _mutationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  String? _getValue(String key) => _plugin.getString(key);
  Future<void> _setValue(String key, String value) =>
      _plugin.setString(key, value);

  void _init() {
    final habitsJson = _getValue(kHabitsCollectionKey);
    if (habitsJson != null) {
      final habits = List<Map>.from(json.decode(habitsJson) as List)
          .map(
            (jsonMap) =>
                HabitModel.fromJson(Map<String, dynamic>.from(jsonMap)),
          )
          .toList();
      _habitStreamController.add(habits);
    } else {
      _habitStreamController.add(const []);
    }
  }

  @override
  Stream<List<HabitModel>> getHabits() =>
      _habitStreamController.asBroadcastStream();

  @override
  Future<void> saveHabit(HabitModel habitMo) => _serialize(() async {
        final habits = [..._habitStreamController.value];
        final habitIndex =
            habits.indexWhere((t) => t.habitId == habitMo.habitId);
        if (habitIndex >= 0) {
          habits[habitIndex] = habitMo;
        } else {
          habits.add(habitMo);
        }

        await _setValue(kHabitsCollectionKey, json.encode(habits));
        _habitStreamController.add(habits);
      });

  @override
  Future<void> deleteHabit(String id) => _serialize(() async {
        final habits = [..._habitStreamController.value];
        // ignore: unrelated_type_equality_checks
        final habitIndex =
            habits.indexWhere((t) => t.habitId == int.tryParse(id));
        if (habitIndex == -1) {
          throw HabitsNotFoundException();
        } else {
          habits.removeAt(habitIndex);
          await _setValue(kHabitsCollectionKey, json.encode(habits));
          _habitStreamController.add(habits);
        }
      });

  @override
  Future<void> saveFromBackup(List<HabitModel> listHabit) =>
      _serialize(() async {
        await _setValue(kHabitsCollectionKey, json.encode(listHabit));
        _habitStreamController.add(List.unmodifiable(listHabit));
      });

  @override
  Future<int> clearCompleted() => _serialize(() async {
        await _plugin.remove(kHabitsCollectionKey);
        _habitStreamController.add(const []);
        return 1;
      });

  @override
  Future<int> completeAll({required bool isCompleted}) {
    throw UnimplementedError();
  }

  // @override
  // Future<int> clearCompleted() async {
  //   final habits = [..._habitStreamController.value];
  //   final completedHabitssAmount = habits.where((t) => t.isCompleted).length;
  //   habits.removeWhere((t) => t.isCompleted);
  //   _habitStreamController.add(habits);
  //   await _setValue(kHabitssCollectionKey, json.encode(habits));
  //   return completedHabitssAmount;
  // }

  // @override
  // Future<int> completeAll({required bool isCompleted}) async {
  //   final habits = [..._habitStreamController.value];
  //   final changedHabitssAmount =
  //       habits.where((t) => t.isCompleted != isCompleted).length;
  //   final newHabitss = [
  //     for (final habit in habits) habit.copyWith(isCompleted: isCompleted)
  //   ];
  //   _habitStreamController.add(newHabitss);
  //   await _setValue(kHabitssCollectionKey, json.encode(newHabitss));
  //   return changedHabitssAmount;
  // }
}
