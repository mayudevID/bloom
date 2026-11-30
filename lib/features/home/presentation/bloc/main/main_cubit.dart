import 'package:bloc/bloc.dart';
import '../../../../../core/database/account_context.dart';
import '../../../../../core/database/feature_daos.dart';
import '../../../../../core/database/sqlite_feature_apis.dart';
import '../../../../../core/utils/notifications.dart';
import 'package:equatable/equatable.dart';

import '../../../../todolist/domain/todo_reminder_service.dart';
import '../../../domain/load_backup_repository.dart';

part 'main_state.dart';

class MainCubit extends Cubit<MainState> {
  MainCubit({
    required LoadBackupRepository loadBackupRepository,
    required AccountContextSession accountSession,
    required AccountDataTransactions accountDataTransactions,
    required AccountFeatureRepositories featureRepositories,
  })  : _loadBackupRepository = loadBackupRepository,
        _accountSession = accountSession,
        _accountDataTransactions = accountDataTransactions,
        _featureRepositories = featureRepositories,
        super(const MainState());

  final LoadBackupRepository _loadBackupRepository;
  final AccountContextSession _accountSession;
  final AccountDataTransactions _accountDataTransactions;
  final AccountFeatureRepositories _featureRepositories;

  void setTab(MainTab tab) {
    emit(MainState(tab: tab, status: LoadStatus.done));
  }

  Future<void> getDataBackup(bool isGetData) async {
    final context = isGetData ? _accountSession.current : null;
    await Future.delayed(const Duration(milliseconds: 700));
    if (isGetData == false) {
      emit(const MainState(status: LoadStatus.done));
      return;
    }
    if (context == null || !_accountSession.isCurrent(context)) {
      emit(const MainState(status: LoadStatus.done));
      return;
    }
    emit(const MainState(status: LoadStatus.load));
    var committed = false;
    try {
      final backup = await _loadBackupRepository.getBackup();
      if (!_accountSession.isCurrent(context)) {
        emit(const MainState(status: LoadStatus.done));
        return;
      }
      if (backup != null && backup.hasRestorableCollections) {
        await _accountDataTransactions.restoreBackup(
          context.userId,
          tasks: backup.todos,
          habits: backup.habits,
          pomodoros: backup.pomodoros,
        );
        committed = true;
      }
      if (!_accountSession.isCurrent(context)) return;
      await Future.wait([
        _featureRepositories.tasks.refreshFor(context),
        _featureRepositories.taskHistory.refreshFor(context),
        _featureRepositories.habits.refreshFor(context),
        _featureRepositories.pomodoros.refreshFor(context),
      ]);
      if (!_accountSession.isCurrent(context)) return;
      await reconcileHabitNotifications();
      final taskStatuses =
          await NotificationService.reconcileTaskNotifications();
      if (taskStatuses.values.contains(TodoReminderStatus.failed)) {
        throw StateError('Task reminder reconciliation failed.');
      }
      if (!_accountSession.isCurrent(context)) return;
      emit(const MainState(status: LoadStatus.finish));
    } on Object catch (error) {
      if (isClosed || !_accountSession.isCurrent(context)) return;
      emit(
        MainState(
          status: LoadStatus.error,
          errorMessage: committed
              ? 'Your data was restored, but reminders could not be updated. '
                  'They will be retried when the app resumes.'
              : 'The backup could not be restored. Your local data is unchanged. '
                  '$error',
        ),
      );
    }
  }

  void finishToDone() {
    emit(const MainState(status: LoadStatus.done));
  }
}
