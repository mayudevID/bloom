import '../data/load_backup_api.dart';
import '../data/load_backup_payload.dart';

class LoadBackupRepository {
  const LoadBackupRepository({
    required LoadBackupApi loadBackupApi,
  }) : _loadBackupApi = loadBackupApi;

  final LoadBackupApi _loadBackupApi;

  Future<LoadBackupPayload?> getBackup() => _loadBackupApi.getBackup();
}
