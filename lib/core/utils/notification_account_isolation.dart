import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Serializes notification reconciliation and account transitions through the
/// same queue. A failed platform operation does not poison later retries.
class NotificationOperationQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }
}

/// Cancels feature notifications that do not belong to [uid]. Malformed and
/// unrelated payloads are left alone because their ownership is unknown.
Future<void> cancelNotificationsForOtherAccounts({
  required FlutterLocalNotificationsPlugin plugin,
  required String? uid,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) return;
  final pending = await plugin.pendingNotificationRequests();
  if (!isCurrent()) return;

  for (final request in pending) {
    if (!isCurrent()) return;
    final payload = request.payload;
    if (payload == null) continue;
    final Map<String, dynamic> data;
    try {
      data = Map<String, dynamic>.from(json.decode(payload) as Map);
    } on Object {
      // Unknown notifications are not assumed to belong to a feature account.
      continue;
    }
    final type = data['type'];
    if (type != 'task' && type != 'habit' && type != 'pomodoro') continue;
    if (uid == null || data['uid'] != uid) {
      await plugin.cancel(id: request.id);
    }
  }
}
