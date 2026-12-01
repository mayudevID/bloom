import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/database/account_context.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/feature_daos.dart';
import '../../authentication/data/models/user_data.dart';
import 'save_backup_api.dart';

typedef BackupRemoteWriter = Future<void> Function(
  String collection,
  String uid,
  Map<String, dynamic> data,
);

class SaveBackupStorageApi extends SaveBackupApi {
  SaveBackupStorageApi({
    required SharedPreferences plugin,
    required AppDatabase database,
    required AccountContextSession session,
    FirebaseFirestore? firebaseFirestore,
    FirebaseAuth? firebaseAuth,
    BackupRemoteWriter? remoteWriter,
    String? Function()? authenticatedUid,
  })  : _plugin = plugin,
        _database = database,
        _session = session,
        _firebaseFirestore = firebaseFirestore,
        _remoteWriter = remoteWriter,
        _authenticatedUid =
            authenticatedUid ?? (() => firebaseAuth?.currentUser?.uid);

  final SharedPreferences _plugin;
  final AppDatabase _database;
  final AccountContextSession _session;
  final FirebaseFirestore? _firebaseFirestore;
  final BackupRemoteWriter? _remoteWriter;
  final String? Function() _authenticatedUid;
  final dateFormat = DateFormat('yyyy-MM-dd HH:mm:ss');

  static const kUpdateData = '__update_key__';

  String _updateKey(String uid) {
    final token = base64Url.encode(utf8.encode(uid)).replaceAll('=', '');
    return '${kUpdateData}_account_$token';
  }

  @override
  Future<DateTime> backupData(UserData statData) async {
    final context = _session.requireCurrent();
    final uid = context.userId;
    if (_authenticatedUid() != uid) {
      throw const AccountContextUnavailableException();
    }
    if (statData.userId != uid) {
      throw const AccountContextUnavailableException();
    }

    final snapshot =
        await AccountDataTransactions(_database).readBackupSnapshot(uid);
    if (!_session.isCurrent(context)) {
      throw const AccountContextUnavailableException();
    }
    final updateAt = DateTime.now();
    final backup = <String, dynamic>{
      'pomodorosData': jsonEncode(
        snapshot.pomodoros.map((item) => item.toJson()).toList(),
      ),
      'habitsData': jsonEncode(
        snapshot.habits.map((item) => item.toJson()).toList(),
      ),
      'todosData': jsonEncode(
        snapshot.tasks.map((item) => item.toJson()).toList(),
      ),
      'updatedAt': updateAt.toIso8601String(),
    };
    await _writeRemote('backupData', uid, backup);
    await _writeRemote(
      'stats',
      uid,
      {
        'habitStreak': statData.habitStreak,
        'taskCompleted': statData.taskCompleted,
        'totalFocus': statData.totalFocus,
        'missed': statData.missed,
        'completed': statData.completed,
        'streakLeft': statData.streakLeft,
      },
    );
    await _plugin.setString(_updateKey(uid), dateFormat.format(updateAt));
    return updateAt;
  }

  Future<void> _writeRemote(
    String collection,
    String uid,
    Map<String, dynamic> data,
  ) async {
    final writer = _remoteWriter;
    if (writer != null) {
      await writer(collection, uid, data);
      return;
    }
    final firestore = _firebaseFirestore;
    if (firestore == null) {
      throw StateError('Firebase backup writer is not configured.');
    }
    await firestore.collection(collection).doc(uid).set(data);
  }

  @override
  DateTime? getUpdateDate() {
    final context = _session.current;
    if (context == null || _authenticatedUid() != context.userId) return null;
    final value = _plugin.get(_updateKey(context.userId));
    return value is String ? dateFormat.parse(value) : null;
  }

  @override
  Future<void> deleteUpdateDate() async {
    final context = _session.current;
    if (context == null || _authenticatedUid() != context.userId) return;
    await _plugin.remove(_updateKey(context.userId));
  }
}
