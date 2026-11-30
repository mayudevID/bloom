import 'dart:async';

import 'database_exceptions.dart';

class AccountContext {
  const AccountContext({required this.userId, required this.generation});

  final String userId;
  final int generation;
}

/// Immutable UID capture shared by feature operations and account lifecycle code.
class AccountContextSession {
  AccountContext? _current;
  int _generation = 0;
  final StreamController<AccountContext?> _changes =
      StreamController<AccountContext?>.broadcast(sync: true);

  AccountContext? get current => _current;
  Stream<AccountContext?> get changes => _changes.stream;

  AccountContext requireCurrent() {
    final context = _current;
    if (context == null) throw const AccountContextUnavailableException();
    return context;
  }

  AccountContext activate(String userId) {
    validateAccountId(userId);
    final context = AccountContext(
      userId: userId,
      generation: ++_generation,
    );
    _current = context;
    _changes.add(context);
    return context;
  }

  void invalidate() {
    ++_generation;
    _current = null;
    _changes.add(null);
  }

  bool isCurrent(AccountContext context) =>
      _current?.generation == context.generation &&
      _current?.userId == context.userId;

  Future<void> close() => _changes.close();
}

class AccountContextUnavailableException implements Exception {
  const AccountContextUnavailableException();

  @override
  String toString() => 'An authenticated account is required for local data.';
}
