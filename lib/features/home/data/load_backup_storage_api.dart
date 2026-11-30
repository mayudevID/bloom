import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../../core/database/account_context.dart';
import '../data/load_backup_api.dart';
import 'load_backup_payload.dart';

typedef LoadBackupReader = Future<Map<String, dynamic>?> Function(String uid);

class LoadBackupStorageApi extends LoadBackupApi {
  LoadBackupStorageApi({
    required AccountContextSession session,
    FirebaseFirestore? firebaseFirestore,
    FirebaseAuth? firebaseAuth,
    LoadBackupReader? backupReader,
    String? Function()? authenticatedUid,
  })  : _session = session,
        _firebaseFirestore = firebaseFirestore,
        _backupReader = backupReader,
        _authenticatedUid =
            authenticatedUid ?? (() => firebaseAuth?.currentUser?.uid);

  final AccountContextSession _session;
  final FirebaseFirestore? _firebaseFirestore;
  final LoadBackupReader? _backupReader;
  final String? Function() _authenticatedUid;

  @override
  Future<LoadBackupPayload?> getBackup() async {
    final context = _session.requireCurrent();
    final uid = context.userId;
    if (_authenticatedUid() != uid) {
      throw const AccountContextUnavailableException();
    }
    final reader = _backupReader;
    final data = reader == null ? await _readFirestore(uid) : await reader(uid);
    if (!_session.isCurrent(context) || _authenticatedUid() != uid) {
      throw const AccountContextUnavailableException();
    }
    return data == null ? null : LoadBackupPayload.fromFirestore(data);
  }

  Future<Map<String, dynamic>?> _readFirestore(String uid) async {
    final firestore = _firebaseFirestore;
    if (firestore == null) {
      throw StateError('Firebase backup reader is not configured.');
    }
    final snapshot = await firestore.collection('backupData').doc(uid).get();
    if (!snapshot.exists) return null;
    return snapshot.data();
  }
}
