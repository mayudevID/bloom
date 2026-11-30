/// SQLite schema for the opt-in, account-scoped storage foundation.
class DatabaseSchema {
  DatabaseSchema._();

  static const version = 1;

  static const requiredColumns = <String, Set<String>>{
    'tasks': {
      'user_id',
      'task_id',
      'title',
      'description',
      'date_time_ms',
      'date_time_iso',
      'tags',
      'is_repeat',
      'is_time',
      'is_checked',
    },
    'task_history': {
      'user_id',
      'task_id',
      'title',
      'description',
      'date_time_ms',
      'date_time_iso',
      'tags',
      'is_repeat',
      'is_time',
      'is_checked',
    },
    'habits': {
      'user_id',
      'habit_id',
      'icon_img',
      'title',
      'goals',
      'time_of_day_local',
      'legacy_time_of_day_iso',
      'duration_occurrences',
      'day_list_json',
      'checked_days_json',
      'open_days_json',
      'missed',
      'streak',
      'streak_left',
      'schedule_version',
      'legacy_missed',
      'occurrences_order_json',
    },
    'habit_occurrences': {
      'user_id',
      'occurrence_id',
      'habit_id',
      'day_number',
      'scheduled_at_ms',
      'scheduled_at_iso',
      'time_zone_name',
      'completed_at_ms',
      'completed_at_iso',
      'legacy_checked',
      'legacy_open',
      'payload_json',
    },
    'pomodoro_profiles': {
      'user_id',
      'pomodoro_id',
      'title',
      'session_count',
      'duration_minutes',
    },
    'pomodoro_recent': {
      'user_id',
      'pomodoro_id',
      'title',
      'session_count',
      'duration_minutes',
    },
    'migration_metadata': {'metadata_key', 'metadata_value', 'updated_at_ms'},
  };

  static const statements = <String>[
    '''CREATE TABLE tasks (
      user_id TEXT NOT NULL CHECK(length(trim(user_id)) > 0), task_id INTEGER NOT NULL,
      title TEXT NOT NULL, description TEXT NOT NULL, date_time_ms INTEGER NOT NULL,
      date_time_iso TEXT NOT NULL, tags TEXT NOT NULL, is_repeat INTEGER NOT NULL CHECK(is_repeat IN (0,1)),
      is_time INTEGER NOT NULL CHECK(is_time IN (0,1)), is_checked INTEGER NOT NULL CHECK(is_checked IN (0,1)),
      PRIMARY KEY(user_id, task_id))''',
    '''CREATE INDEX idx_tasks_reminders ON tasks(user_id, is_time, is_checked, date_time_ms)''',
    '''CREATE TABLE task_history (
      user_id TEXT NOT NULL CHECK(length(trim(user_id)) > 0), task_id INTEGER NOT NULL,
      title TEXT NOT NULL, description TEXT NOT NULL, date_time_ms INTEGER NOT NULL,
      date_time_iso TEXT NOT NULL, tags TEXT NOT NULL, is_repeat INTEGER NOT NULL CHECK(is_repeat IN (0,1)),
      is_time INTEGER NOT NULL CHECK(is_time IN (0,1)), is_checked INTEGER NOT NULL CHECK(is_checked IN (0,1)),
      PRIMARY KEY(user_id, task_id))''',
    '''CREATE INDEX idx_task_history_date ON task_history(user_id, date_time_ms, task_id)''',
    '''CREATE TABLE habits (
      user_id TEXT NOT NULL CHECK(length(trim(user_id)) > 0), habit_id INTEGER NOT NULL,
      icon_img TEXT NOT NULL, title TEXT NOT NULL, goals TEXT NOT NULL,
      time_of_day_local TEXT NOT NULL, legacy_time_of_day_iso TEXT NOT NULL,
      duration_occurrences INTEGER NOT NULL CHECK(duration_occurrences > 0),
      day_list_json TEXT NOT NULL, checked_days_json TEXT NOT NULL, open_days_json TEXT NOT NULL,
      missed INTEGER NOT NULL, streak INTEGER NOT NULL, streak_left INTEGER NOT NULL,
      schedule_version INTEGER NOT NULL, legacy_missed INTEGER NOT NULL,
      occurrences_order_json TEXT NOT NULL,
      PRIMARY KEY(user_id, habit_id))''',
    '''CREATE TABLE habit_occurrences (
      user_id TEXT NOT NULL CHECK(length(trim(user_id)) > 0), occurrence_id TEXT NOT NULL,
      habit_id INTEGER NOT NULL, day_number INTEGER NOT NULL,
      scheduled_at_ms INTEGER, scheduled_at_iso TEXT, time_zone_name TEXT,
      completed_at_ms INTEGER, completed_at_iso TEXT,
      legacy_checked INTEGER CHECK(legacy_checked IS NULL OR legacy_checked IN (0,1)),
      legacy_open INTEGER CHECK(legacy_open IS NULL OR legacy_open IN (0,1)),
      payload_json TEXT NOT NULL,
      PRIMARY KEY(user_id, occurrence_id), UNIQUE(user_id, habit_id, day_number),
      FOREIGN KEY(user_id, habit_id) REFERENCES habits(user_id, habit_id) ON DELETE CASCADE)''',
    '''CREATE INDEX idx_habit_occurrences_schedule ON habit_occurrences(user_id, habit_id, scheduled_at_ms, day_number)''',
    '''CREATE INDEX idx_habit_occurrences_progress ON habit_occurrences(user_id, habit_id, completed_at_ms)''',
    '''CREATE TABLE pomodoro_profiles (
      user_id TEXT NOT NULL CHECK(length(trim(user_id)) > 0), pomodoro_id INTEGER NOT NULL,
      title TEXT NOT NULL, session_count INTEGER NOT NULL, duration_minutes INTEGER NOT NULL,
      PRIMARY KEY(user_id, pomodoro_id))''',
    '''CREATE TABLE pomodoro_recent (
      user_id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(user_id)) > 0), pomodoro_id INTEGER NOT NULL,
      title TEXT NOT NULL, session_count INTEGER NOT NULL, duration_minutes INTEGER NOT NULL)''',
    '''CREATE TABLE migration_metadata (
      metadata_key TEXT NOT NULL PRIMARY KEY, metadata_value TEXT NOT NULL, updated_at_ms INTEGER NOT NULL)''',
  ];
}
