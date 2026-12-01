import 'dart:async';
import 'dart:convert';

import 'package:bloom/core/utils/notification_account_isolation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeNotificationPlatform extends FlutterLocalNotificationsPlatform {
  List<PendingNotificationRequest> pending = [];
  Future<List<PendingNotificationRequest>> Function()? pendingOverride;
  final cancelled = <int>[];
  final failCancellationFor = <int>{};

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() =>
      pendingOverride?.call() ?? Future.value(List.of(pending));

  @override
  Future<void> cancel({required int id}) async {
    if (failCancellationFor.contains(id)) {
      throw StateError('cancel failed');
    }
    cancelled.add(id);
    pending.removeWhere((request) => request.id == id);
  }
}

String _payload(String type, {String? uid}) => jsonEncode({
      'type': type,
      if (uid != null) 'uid': uid,
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeNotificationPlatform platform;
  TargetPlatform? previousPlatform;

  setUp(() {
    previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    platform = _FakeNotificationPlatform();
    FlutterLocalNotificationsPlatform.instance = platform;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = previousPlatform;
  });

  test('account activation cancels stale feature and ownerless requests only',
      () async {
    platform.pending = [
      PendingNotificationRequest(1, null, null, _payload('task', uid: 'uid-A')),
      PendingNotificationRequest(2, null, null, _payload('habit')),
      PendingNotificationRequest(3, null, null, _payload('task', uid: 'uid-B')),
      PendingNotificationRequest(
        4,
        null,
        null,
        _payload('unrelated', uid: 'uid-A'),
      ),
      const PendingNotificationRequest(5, null, null, '{malformed'),
      PendingNotificationRequest(
        6,
        null,
        null,
        _payload('pomodoro', uid: 'uid-A'),
      ),
    ];

    await cancelNotificationsForOtherAccounts(
      plugin: FlutterLocalNotificationsPlugin(),
      uid: 'uid-B',
      isCurrent: () => true,
    );

    expect(platform.cancelled, [1, 2, 6]);
    expect(platform.pending.map((item) => item.id), [3, 4, 5]);
  });

  test('cancellation failure is surfaced so account activation can retry',
      () async {
    platform.pending = [
      PendingNotificationRequest(7, null, null, _payload('task', uid: 'uid-A')),
    ];
    platform.failCancellationFor.add(7);

    await expectLater(
      cancelNotificationsForOtherAccounts(
        plugin: FlutterLocalNotificationsPlugin(),
        uid: 'uid-B',
        isCurrent: () => true,
      ),
      throwsStateError,
    );
  });

  test('stale activation stops after pending requests return', () async {
    final response = Completer<List<PendingNotificationRequest>>();
    platform.pendingOverride = () => response.future;
    var current = true;
    final activation = cancelNotificationsForOtherAccounts(
      plugin: FlutterLocalNotificationsPlugin(),
      uid: 'uid-B',
      isCurrent: () => current,
    );
    current = false;
    response.complete([
      PendingNotificationRequest(8, null, null, _payload('task', uid: 'uid-A')),
    ]);

    await activation;
    expect(platform.cancelled, isEmpty);
  });

  test('account activation waits for an in-flight notification operation',
      () async {
    final queue = NotificationOperationQueue();
    final started = Completer<void>();
    final release = Completer<void>();
    final order = <String>[];

    final priorAccount = queue.run(() async {
      order.add('prior-start');
      started.complete();
      await release.future;
      order.add('prior-finish');
    });
    await started.future;
    final nextAccount = queue.run(() async {
      order.add('next-account');
    });

    expect(order, ['prior-start']);
    release.complete();
    await Future.wait([priorAccount, nextAccount]);
    expect(order, ['prior-start', 'prior-finish', 'next-account']);
  });
}
