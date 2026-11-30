import 'dart:async';
import 'dart:convert';

import 'package:bloom/core/database/account_context.dart';
import 'package:bloom/features/home/data/load_backup_storage_api.dart';
import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:flutter_test/flutter_test.dart';

TaskModel _task() => TaskModel(
      taskId: 1,
      title: 'Task',
      dateTime: DateTime.utc(2026, 1, 2),
      description: '',
      tags: 'Basic',
      isRepeat: false,
      isTime: false,
      isChecked: false,
    );

void main() {
  late AccountContextSession session;

  setUp(() {
    session = AccountContextSession();
  });
  tearDown(() async => session.close());

  test('reads the captured UID and validates one complete payload', () async {
    session.activate('uid-A');
    final readUids = <String>[];
    final api = LoadBackupStorageApi(
      session: session,
      authenticatedUid: () => session.current?.userId,
      backupReader: (uid) async {
        readUids.add(uid);
        return {
          'todosData': jsonEncode([_task().toJson()]),
        };
      },
    );

    final backup = await api.getBackup();
    expect(readUids, ['uid-A']);
    expect(backup?.todos?.single.taskId, 1);
    expect(backup?.habits, isNull);
  });

  test('rejects a response after account context changes during fetch',
      () async {
    session.activate('uid-A');
    final response = Completer<Map<String, dynamic>?>();
    final api = LoadBackupStorageApi(
      session: session,
      authenticatedUid: () => session.current?.userId,
      backupReader: (_) => response.future,
    );
    final pending = api.getBackup();
    session.activate('uid-B');
    response.complete({
      'todosData': jsonEncode([_task().toJson()]),
    });

    await expectLater(
      pending,
      throwsA(isA<AccountContextUnavailableException>()),
    );
  });
}
