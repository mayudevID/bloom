import 'package:bloom/features/authentication/data/models/user_data.dart';
import 'package:bloom/features/authentication/data/repositories/local_auth_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

UserData _user(String userId, {required int taskCompleted}) => UserData(
      userId: userId,
      email: '$userId@example.com',
      name: userId,
      habitStreak: 0,
      taskCompleted: taskCompleted,
      totalFocus: 0,
      missed: 0,
      completed: 0,
      streakLeft: 0,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a delayed statistics update cannot cross the account boundary',
      () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = LocalUserDataRepository(sharedPreferences: preferences);
    await repository.saveUserData(_user('uid-A', taskCompleted: 2));

    // The caller captured A before awaiting its SQLite mutation. Login B wins
    // the race before the completion statistic is written.
    final capturedUserId = repository.getUserDataDirect().userId;
    await repository.saveUserData(_user('uid-B', taskCompleted: 40));
    final staleUpdate = await repository.updateUserData(
      expectedUserId: capturedUserId,
      update: (current) => current.copyWith(
        taskCompleted: current.taskCompleted + 1,
      ),
    );

    expect(capturedUserId, 'uid-A');
    expect(staleUpdate, isNull);
    expect(repository.getUserDataDirect().userId, 'uid-B');
    expect(repository.getUserDataDirect().taskCompleted, 40);

    final currentUpdate = await repository.updateUserData(
      expectedUserId: 'uid-B',
      update: (current) => current.copyWith(
        taskCompleted: current.taskCompleted + 1,
      ),
    );
    expect(currentUpdate?.taskCompleted, 41);
  });
}
