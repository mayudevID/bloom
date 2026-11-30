import 'package:bloom/core/database/account_context.dart';
import 'package:bloom/core/database/database_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('account context activation and invalidation reject stale contexts',
      () async {
    final session = AccountContextSession();
    final changes = <AccountContext?>[];
    final subscription = session.changes.listen(changes.add);
    addTearDown(() async {
      await subscription.cancel();
      await session.close();
    });

    expect(
      () => session.requireCurrent(),
      throwsA(isA<AccountContextUnavailableException>()),
    );
    final first = session.activate('uid-A');
    expect(session.requireCurrent(), first);
    expect(session.isCurrent(first), isTrue);

    final second = session.activate('uid-B');
    expect(second.generation, greaterThan(first.generation));
    expect(session.isCurrent(first), isFalse);
    expect(session.isCurrent(second), isTrue);

    session.invalidate();
    expect(session.current, isNull);
    expect(session.isCurrent(second), isFalse);
    expect(changes.map((context) => context?.userId), ['uid-A', 'uid-B', null]);
    expect(
      () => session.requireCurrent(),
      throwsA(isA<AccountContextUnavailableException>()),
    );
  });

  test('account activation rejects blank UIDs', () async {
    final session = AccountContextSession();
    addTearDown(session.close);

    expect(
      () => session.activate('  '),
      throwsA(isA<InvalidAccountIdException>()),
    );
    expect(session.current, isNull);
  });
}
