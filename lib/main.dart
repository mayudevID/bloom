import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'core/routes/app_route.dart';
import 'core/routes/route_name.dart';
import 'features/authentication/data/repositories/auth_repository.dart';
import 'features/authentication/data/repositories/local_auth_repository.dart';
import 'features/authentication/presentation/bloc/app/app_bloc.dart';
import 'features/home/data/load_backup_storage_api.dart';
import 'features/home/domain/load_backup_repository.dart';
import 'features/settings/data/save_backup_storage_api.dart';
import 'features/settings/domain/save_backup_repository.dart';
import 'core/utils/notifications.dart';
import 'features/todolist/data/repositories/todo/local_storage_todos_api.dart';
import 'features/todolist/data/repositories/todo_history/local_storage_history_todos_api.dart';
import 'features/todolist/domain/todos_history_repository.dart';
import 'features/todolist/domain/todos_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/utils/observer.dart';
import 'core/utils/theme.dart';
import 'features/habit/data/repositories/local_storage_habits_api.dart';
import 'features/habit/domain/habits_repository.dart';
import 'features/habit/domain/habit_progress_reconciler.dart';
import 'features/pomodoro/data/repositories/local_storage_pomodoros_api.dart';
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
  final habitsRepository = HabitsRepository(
    habitsApi: LocalStorageHabitsApi(
      plugin: sharedPreferences,
    ),
  );
  final todosHistoryRepository = TodosHistoryRepository(
    todosApi: LocalStorageHistoryTodosApi(
      plugin: sharedPreferences,
    ),
  );
  final todosRepository = TodosRepository(
    todosApi: LocalStorageTodosApi(
      plugin: sharedPreferences,
    ),
    historyRepository: todosHistoryRepository,
    reminderService: const NotificationTodoReminderService(),
  );
  final pomodorosRepository = PomodorosRepository(
    pomodorosApi: LocalStoragePomodorosApi(
      plugin: sharedPreferences,
    ),
  );
  final saveBackupRepository = SaveBackupRepository(
    saveBackupApi: SaveBackupStorageApi(
      plugin: sharedPreferences,
      firebaseFirestore: firebaseFirestore,
      firebaseAuth: firebaseAuth,
    ),
  );
  final loadBackupRepository = LoadBackupRepository(
    loadBackupApi: LoadBackupStorageApi(
      firebaseFirestore: firebaseFirestore,
      firebaseAuth: firebaseAuth,
    ),
  );
  await initializeNotificationService(
    sharedPreferences: sharedPreferences,
    habitsRepository: habitsRepository,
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

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<SharedPreferences>(
          create: (_) => _sharedPreferences,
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    context.read<PomodoroWakelockCoordinator>().start();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await processInitialNotificationIfAny();
      await _reconcileHabitProgress();
      await processDueHabitNotifications();
      await reconcileTaskNotifications();
    });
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
    await HabitProgressReconciler(
      habitsRepository: context.read<HabitsRepository>(),
      localUserDataRepository: context.read<LocalUserDataRepository>(),
    ).reconcile();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      navigatorObservers: [TaskDetailNavigationObserver()],
      home: BlocListener<AppBloc, AppState>(
        listener: (context, state) {
          if (state.status == AppStatus.unauthenticated) {
            _cancelPomodoroOnLogout(context);
          }
          Navigator.of(context).pushReplacementNamed(
            (state.status == AppStatus.unauthenticated)
                ? RouteName.ONBOARD
                : RouteName.MAIN,
            arguments: false,
          );
        },
        child: Scaffold(
          backgroundColor: naturalWhite,
          body: const SizedBox.shrink(),
        ),
      ),
      onGenerateRoute: AppRoute.generateRoute,
    );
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
