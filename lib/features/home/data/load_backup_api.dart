import 'load_backup_payload.dart';

abstract class LoadBackupApi {
  Future<LoadBackupPayload?> getBackup();
}
