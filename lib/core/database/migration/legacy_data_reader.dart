import 'package:shared_preferences/shared_preferences.dart';

abstract class LegacyDataReader {
  Future<Map<String, String?>> readSnapshot();
}

class SharedPreferencesLegacyDataReader implements LegacyDataReader {
  SharedPreferencesLegacyDataReader(this.preferences);
  final SharedPreferences preferences;

  static const keys = <String>[
    '__todos_collection_key__',
    '__todos_history_collection_key__',
    '__habits_collection_key__',
    '__pomodoros_collection_key__',
    '__pomodoroRl_collection_key__',
  ];

  @override
  Future<Map<String, String?>> readSnapshot() async => {
        for (final key in keys) key: preferences.getString(key),
      };
}
