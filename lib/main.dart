import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'core/routes/app_route.dart';
import 'core/routes/route_name.dart';
import 'core/database/account_context.dart';
import 'core/database/account_storage_lifecycle.dart';
import 'core/database/app_database.dart';
import 'core/database/feature_daos.dart';
import 'core/database/migration/legacy_data_migrator.dart';
import 'core/database/migration/legacy_data_reader.dart';
import 'core/database/migration/legacy_ownership_resolver.dart';
import 'core/database/sqlite_feature_apis.dart';
import 'features/authentication/data/repositories/auth_repository.dart';
import 'features/authentication/data/models/user.dart' as auth_model;
import 'features/authentication/data/repositories/local_auth_repository.dart';
import 'features/authentication/presentation/bloc/app/app_bloc.dart';
import 'features/home/data/load_backup_storage_api.dart';
import 'features/home/domain/load_backup_repository.dart';
import 'features/settings/data/save_backup_storage_api.dart';
import 'features/settings/domain/save_backup_repository.dart';
import 'core/utils/notifications.dart';
import 'features/todolist/domain/todos_history_repository.dart';
import 'features/todolist/domain/todos_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/utils/observer.dart';
import 'core/utils/theme.dart';
import 'features/habit/domain/habits_repository.dart';
import 'features/habit/domain/habit_progress_reconciler.dart';
import 'features/pomodoro/domain/pomodoros_repository.dart';
import 'features/pomodoro/domain/pomodoro_runtime.dart';
import 'features/pomodoro/data/pomodoro_platform.dart';
import 'features/pomodoro/data/pomodoro_wakelock_coordinator.dart';
import 'core/config/app_config.dart';

const _isFlavorIntegrationTest =
    bool.fromEnvironment('BLOOM_FLAVOR_INTEGRATION_TEST');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Bloc.observer = AppBlocObserver();

  late final AppConfig appConfig;
  try {
    appConfig = AppConfig.current();
    final platform = defaultTargetPlatform;
    final firebaseOptions = appConfig.firebaseOptionsFor(platform);
    final packageInfo = await PackageInfo.fromPlatform();
    appConfig.validateNativeApplicationId(packageInfo.packageName);
    appConfig.validateApplicationDisplayName(packageInfo.appName);

    await Firebase.initializeApp(options: firebaseOptions);
    final firebaseApp = Firebase.app();
    appConfig.validateFirebaseAppId(firebaseApp.options.appId, platform);
    appConfig.validateFirebaseProjectId(firebaseApp.options.projectId);

    // Native collection defaults are disabled so Android auto-init cannot
    // record test launches before Flutter applies the test override.
    await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(
      appConfig.isProduction && !_isFlavorIntegrationTest,
    );
  } catch (error, stackTrace) {
    debugPrint('Bloom startup configuration failed: $error\n$stackTrace');
    runApp(StartupFailureApp(error: error));
    return;
  }

  final sharedPreferences = await SharedPreferences.getInstance();
  final firebaseFirestore = FirebaseFirestore.instance;
  final firebaseAuth = FirebaseAuth.instance;
  final authRepository = AuthRepository(
    firestore: firebaseFirestore,
    firebaseAuth: firebaseAuth,
  );
  final localUserDataRepository = LocalUserDataRepository(
    sharedPreferences: sharedPreferences,
  );
  final pomodoroWakelockCoordinator = PomodoroWakelockCoordinator(
    runtimeStore: SharedPreferencesPomodoroRuntimeStore(sharedPreferences),
    platform: PomodoroPlatform(),
  );
  final database = AppDatabase();
  final accountSession = AccountContextSession();
  final sqliteTodosApi = SqliteTodosApi(
    database: database,
    session: accountSession,
  );
  final sqliteHistoryApi = SqliteTodosHistoryApi(
    database: database,
    session: accountSession,
  );
  final sqliteHabitsApi = SqliteHabitsApi(
    database: database,
    session: accountSession,
  );
  final sqlitePomodorosApi = SqlitePomodorosApi(
    database: database,
    session: accountSession,
  );
  final featureRepositories = AccountFeatureRepositories(
    tasks: sqliteTodosApi,
    taskHistory: sqliteHistoryApi,
    habits: sqliteHabitsApi,
    pomodoros: sqlitePomodorosApi,
  );
  final habitsRepository = HabitsRepository(
    habitsApi: sqliteHabitsApi,
  );
  final todosHistoryRepository = TodosHistoryRepository(
    todosApi: sqliteHistoryApi,
  );
  final todosRepository = TodosRepository(
    todosApi: sqliteTodosApi,
    historyRepository: todosHistoryRepository,
    reminderService: const NotificationTodoReminderService(),
  );
  final pomodorosRepository = PomodorosRepository(
    pomodorosApi: sqlitePomodorosApi,
  );
  final legacyMigrator = LegacyDataMigrator(
    database: database,
    reader: SharedPreferencesLegacyDataReader(sharedPreferences),
    ownershipResolver: const ExplicitLegacyOwnershipResolver(),
  );
  final accountStorageLifecycle = AccountStorageLifecycle(
    database: database,
    session: accountSession,
    repositories: featureRepositories,
    migrator: legacyMigrator,
    firebaseAuth: firebaseAuth,
  );
  final saveBackupRepository = SaveBackupRepository(
    saveBackupApi: SaveBackupStorageApi(
      plugin: sharedPreferences,
      database: database,
      session: accountSession,
      firebaseFirestore: firebaseFirestore,
      firebaseAuth: firebaseAuth,
    ),
  );
  final loadBackupRepository = LoadBackupRepository(
    loadBackupApi: LoadBackupStorageApi(
      session: accountSession,
      firebaseFirestore: firebaseFirestore,
      firebaseAuth: firebaseAuth,
    ),
  );
  await initializeNotificationService(
    sharedPreferences: sharedPreferences,
    session: accountSession,
    todosRepository: todosRepository,
    habitsRepository: habitsRepository,
    pomodorosRepository: pomodorosRepository,
    // The integration-test define changes this compile-time expression; the
    // analyzer otherwise sees the default production value here.
    // ignore: avoid_redundant_argument_values
    requestPermissions: !_isFlavorIntegrationTest,
  );

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.white,
      statusBarIconBrightness: Brightness.dark, // Android
      statusBarBrightness: Brightness.light, // iOS
    ),
  );

  runApp(
    BloomApp(
      authRepository: authRepository,
      localUserDataRepository: localUserDataRepository,
      habitsRepository: habitsRepository,
      todosRepository: todosRepository,
      todosHistoryRepository: todosHistoryRepository,
      pomodorosRepository: pomodorosRepository,
      saveBackupRepository: saveBackupRepository,
      loadBackupRepository: loadBackupRepository,
      sharedPreferences: sharedPreferences,
      pomodoroWakelockCoordinator: pomodoroWakelockCoordinator,
      accountSession: accountSession,
      accountStorageLifecycle: accountStorageLifecycle,
      featureRepositories: featureRepositories,
      accountDataTransactions: AccountDataTransactions(database),
    ),
  );
}

class StartupFailureApp extends StatelessWidget {
  const StartupFailureApp({required this.error, Key? key}) : super(key: key);

  final Object error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Bloom could not start because its configuration '
                  'is invalid.\n\n$error'),
            ),
          ),
        ),
      ),
    );
  }
}

class BloomApp extends StatelessWidget {
  const BloomApp({
    Key? key,
    required AuthRepository authRepository,
    required HabitsRepository habitsRepository,
    required TodosRepository todosRepository,
    required TodosHistoryRepository todosHistoryRepository,
    required PomodorosRepository pomodorosRepository,
    required LocalUserDataRepository localUserDataRepository,
    required SaveBackupRepository saveBackupRepository,
    required LoadBackupRepository loadBackupRepository,
    required SharedPreferences sharedPreferences,
    required PomodoroWakelockCoordinator pomodoroWakelockCoordinator,
    required AccountContextSession accountSession,
    required AccountStorageLifecycle accountStorageLifecycle,
    required AccountFeatureRepositories featureRepositories,
    required AccountDataTransactions accountDataTransactions,
  })  : _authRepository = authRepository,
        _habitsRepository = habitsRepository,
        _todosRepository = todosRepository,
        _todosHistoryRepository = todosHistoryRepository,
        _pomodorosRepository = pomodorosRepository,
        _localUserDataRepository = localUserDataRepository,
        _saveBackupRepository = saveBackupRepository,
        _loadBackupRepository = loadBackupRepository,
        _sharedPreferences = sharedPreferences,
        _pomodoroWakelockCoordinator = pomodoroWakelockCoordinator,
        _accountSession = accountSession,
        _accountStorageLifecycle = accountStorageLifecycle,
        _featureRepositories = featureRepositories,
        _accountDataTransactions = accountDataTransactions,
        super(key: key);
  final AuthRepository _authRepository;
  final HabitsRepository _habitsRepository;
  final TodosRepository _todosRepository;
  final TodosHistoryRepository _todosHistoryRepository;
  final PomodorosRepository _pomodorosRepository;
  final LocalUserDataRepository _localUserDataRepository;
  final SaveBackupRepository _saveBackupRepository;
  final LoadBackupRepository _loadBackupRepository;
  final SharedPreferences _sharedPreferences;
  final PomodoroWakelockCoordinator _pomodoroWakelockCoordinator;
  final AccountContextSession _accountSession;
  final AccountStorageLifecycle _accountStorageLifecycle;
  final AccountFeatureRepositories _featureRepositories;
  final AccountDataTransactions _accountDataTransactions;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<SharedPreferences>(
          create: (_) => _sharedPreferences,
        ),
        RepositoryProvider<AccountContextSession>.value(
          value: _accountSession,
        ),
        RepositoryProvider<AccountStorageLifecycle>.value(
          value: _accountStorageLifecycle,
        ),
        RepositoryProvider<AccountFeatureRepositories>.value(
          value: _featureRepositories,
        ),
        RepositoryProvider<AccountDataTransactions>.value(
          value: _accountDataTransactions,
        ),
        RepositoryProvider<PomodoroWakelockCoordinator>.value(
          value: _pomodoroWakelockCoordinator,
        ),
        RepositoryProvider<AuthRepository>(
          create: (_) => _authRepository,
        ),
        RepositoryProvider<LocalUserDataRepository>(
          create: (_) => _localUserDataRepository,
        ),
        RepositoryProvider<HabitsRepository>(
          create: (_) => _habitsRepository,
        ),
        RepositoryProvider<TodosRepository>(
          create: (_) => _todosRepository,
        ),
        RepositoryProvider<TodosHistoryRepository>(
          create: (_) => _todosHistoryRepository,
        ),
        RepositoryProvider<PomodorosRepository>(
          create: (_) => _pomodorosRepository,
        ),
        RepositoryProvider<SaveBackupRepository>(
          create: (_) => _saveBackupRepository,
        ),
        RepositoryProvider<LoadBackupRepository>(
          create: (_) => _loadBackupRepository,
        ),
      ],
      child: BlocProvider(
        create: (context) => AppBloc(authRepository: _authRepository),
        child: const BloomAppView(),
      ),
    );
  }
}

class BloomAppView extends StatefulWidget {
  const BloomAppView({Key? key}) : super(key: key);

  @override
  State<BloomAppView> createState() => _BloomAppViewState();
}

class _BloomAppViewState extends State<BloomAppView>
    with WidgetsBindingObserver {
  bool _storageBusy = true;
  bool _ownershipPromptOpen = false;
  AccountStorageResult? _storageResult;
  auth_model.User? _storageUser;
  String? _requestedUid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    context.read<PomodoroWakelockCoordinator>().start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    context
        .read<PomodoroWakelockCoordinator>()
        .dispose()
        .catchError((Object _) {});
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reconcileHabitProgress();
      processDueHabitNotifications();
      reconcileTaskNotifications();
    }
    context
        .read<PomodoroWakelockCoordinator>()
        .reconcile()
        .catchError((Object _) {});
  }

  Future<void> _reconcileHabitProgress() async {
    if (context.read<AccountContextSession>().current == null) return;
    await HabitProgressReconciler(
      habitsRepository: context.read<HabitsRepository>(),
      localUserDataRepository: context.read<LocalUserDataRepository>(),
    ).reconcile();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<AppBloc, AppState>(
      listener: (context, state) {
        if (state.status == AppStatus.unauthenticated) {
          unawaited(_handleUnauthenticated(context));
        } else if (state.status == AppStatus.authenticated) {
          if (_requestedUid != state.user.id ||
              context.read<AccountContextSession>().current?.userId !=
                  state.user.id) {
            _requestedUid = state.user.id;
            unawaited(_prepareAccount(context, state.user));
          }
        }
      },
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        navigatorKey: appNavigatorKey,
        navigatorObservers: [TaskDetailNavigationObserver()],
        home: Scaffold(
          backgroundColor: naturalWhite,
          body: const SizedBox.shrink(),
        ),
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            if (_storageBusy || _storageResult != null)
              Positioned.fill(child: _buildStorageGate(context)),
          ],
        ),
        onGenerateRoute: AppRoute.generateRoute,
      ),
    );
  }

  Widget _buildStorageGate(BuildContext context) {
    if (_storageBusy) {
      return ColoredBox(
        color: naturalWhite,
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    final result = _storageResult;
    final user = _storageUser;
    final destination = user?.email ?? user?.name ?? user?.id ?? 'this account';
    final ownershipRequired =
        result?.status == AccountStorageStatus.ownershipRequired;
    final message = ownershipRequired
        ? 'This device has local Bloom feature data with no verified account '
            'owner. Its contents stay hidden until you authorize importing it '
            'for $destination.'
        : 'Bloom could not safely open this account’s local data. Your saved '
            'data has been preserved and feature access is paused.';
    return ColoredBox(
      color: naturalWhite,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 20),
                if (ownershipRequired)
                  FilledButton(
                    onPressed: _promptLegacyOwnership,
                    child: const Text('Review local data import'),
                  ),
                if (!ownershipRequired && result?.retryAllowed == true)
                  FilledButton(
                    onPressed: _retryAccountInitialization,
                    child: const Text('Retry'),
                  ),
                TextButton(
                  onPressed: () =>
                      context.read<AppBloc>().add(AppLogoutRequested()),
                  child: const Text('Sign out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _prepareAccount(
    BuildContext context,
    auth_model.User user, {
    String? authorizedFingerprint,
  }) async {
    if (!mounted || user.id.isEmpty) return;
    setState(() {
      _storageBusy = true;
      _storageResult = null;
      _storageUser = user;
    });
    final lifecycle = context.read<AccountStorageLifecycle>();
    final accountSession = context.read<AccountContextSession>();
    final result = await lifecycle.activate(
      user.id,
      authorizedFingerprint: authorizedFingerprint,
    );
    if (!mounted || FirebaseAuth.instance.currentUser?.uid != user.id) return;
    if (result.status == AccountStorageStatus.ownershipRequired) {
      setState(() {
        _storageBusy = false;
        _storageResult = result;
      });
      return;
    }
    if (result.status != AccountStorageStatus.active) {
      setState(() {
        _storageBusy = false;
        _storageResult = result;
      });
      return;
    }

    try {
      await NotificationService.activateAccount(user.id);
    } on Object catch (error) {
      // Account activation cancels reminders owned by the previous account.
      // Keep the account gate closed if the OS still has unknown prior-account
      // notifications; a retry can safely finish this transition.
      debugPrint('Account notification isolation failed: $error');
      if (mounted && FirebaseAuth.instance.currentUser?.uid == user.id) {
        setState(() {
          _storageBusy = false;
          _storageResult = const AccountStorageResult(
            status: AccountStorageStatus.blocked,
            retryAllowed: true,
          );
        });
      }
      return;
    }

    try {
      await _reconcileHabitProgress();
      await processDueHabitNotifications();
      await reconcileTaskNotifications();
      await processInitialNotificationIfAny();
    } on Object catch (error) {
      debugPrint('Account notification reconciliation failed: $error');
    }
    if (!mounted ||
        FirebaseAuth.instance.currentUser?.uid != user.id ||
        accountSession.current?.userId != user.id) {
      return;
    }
    setState(() {
      _storageBusy = false;
      _storageResult = null;
    });
    appNavigatorKey.currentState?.pushReplacementNamed(
      RouteName.MAIN,
      arguments: false,
    );
  }

  Future<void> _promptLegacyOwnership() async {
    if (_ownershipPromptOpen) return;
    final result = _storageResult;
    final user = _storageUser;
    final fingerprint = result?.preview?.fingerprint;
    if (fingerprint == null || user == null) return;
    _ownershipPromptOpen = true;
    final label = user.email ?? user.name ?? user.id;
    final accepted = await showDialog<bool>(
      context: appNavigatorKey.currentContext ?? context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Assign existing local data?'),
        content: Text(
          'These local Bloom records have no verified account owner. '
          'Importing will assign this exact saved dataset to $label. '
          'The records remain hidden unless you approve.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Import to this account'),
          ),
        ],
      ),
    );
    _ownershipPromptOpen = false;
    if (accepted == true &&
        mounted &&
        FirebaseAuth.instance.currentUser?.uid == user.id) {
      await _prepareAccount(context, user, authorizedFingerprint: fingerprint);
    }
  }

  Future<void> _retryAccountInitialization() async {
    final user = _storageUser;
    if (user != null &&
        mounted &&
        FirebaseAuth.instance.currentUser?.uid == user.id) {
      _requestedUid = user.id;
      await _prepareAccount(context, user);
    }
  }

  Future<void> _handleUnauthenticated(BuildContext context) async {
    context.read<AccountStorageLifecycle>().invalidate();
    final pomodoroCancellation = _cancelPomodoroOnLogout(context);
    _requestedUid = null;
    try {
      await NotificationService.activateAccount(null);
    } on Object catch (error) {
      debugPrint('Account notification cancellation failed: $error');
    }
    await pomodoroCancellation;
    if (!mounted) return;
    setState(() {
      _storageBusy = false;
      _storageResult = null;
      _storageUser = null;
    });
    appNavigatorKey.currentState?.pushReplacementNamed(RouteName.ONBOARD);
  }

  Future<void> _cancelPomodoroOnLogout(BuildContext context) async {
    final wakelockCoordinator = context.read<PomodoroWakelockCoordinator>();
    final preferences = context.read<SharedPreferences>();
    final store = SharedPreferencesPomodoroRuntimeStore(preferences);
    final runtime = await store.load();
    if (runtime == null) return;
    await NotificationService.cancelPomodoroCompletion(runtime);
    await PomodoroPlatform().stop();
    await PomodoroPlatform().setScreenAwake(false);
    await store.clear();
    await wakelockCoordinator.reconcile();
  }
}
