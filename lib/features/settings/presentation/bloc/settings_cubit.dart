import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../authentication/data/repositories/auth_repository.dart';
import '../../../authentication/data/repositories/local_auth_repository.dart';
import '../../domain/save_backup_repository.dart';

part 'settings_state.dart';

class SettingsCubit extends Cubit<SettingsState> {
  SettingsCubit({
    required AuthRepository authRepository,
    required LocalUserDataRepository localUserDataRepository,
    required SaveBackupRepository saveBackupRepository,
  })  : _authRepository = authRepository,
        _localUserDataRepository = localUserDataRepository,
        _saveBackupRepository = saveBackupRepository,
        super(
          SettingsState.initial(
            saveBackupRepository.getUpdateDate(),
          ),
        );

  final AuthRepository _authRepository;
  final LocalUserDataRepository _localUserDataRepository;
  final SaveBackupRepository _saveBackupRepository;

  Future<void> logOut() async {
    if (state.logoutStatus == LogoutStatus.processing ||
        state.backupStatus == BackupStatus.processing) {
      return;
    }
    emit(state.copyWith(logoutStatus: LogoutStatus.processing));
    try {
      await _authRepository.signOut();
      await _localUserDataRepository.deleteUserData();
      emit(state.copyWith(logoutStatus: LogoutStatus.success));
    } catch (e) {
      emit(
        state.copyWith(
          logoutStatus: LogoutStatus.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> backupData() async {
    if (state.logoutStatus == LogoutStatus.processing ||
        state.backupStatus == BackupStatus.processing) {
      return;
    }
    emit(state.copyWith(backupStatus: BackupStatus.processing));
    try {
      final statData = _localUserDataRepository.getUserDataDirect();
      final updateAt = await _saveBackupRepository.backupData(statData);
      emit(
        state.copyWith(
          backupStatus: BackupStatus.success,
          updatedAt: updateAt,
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          backupStatus: BackupStatus.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }
}
