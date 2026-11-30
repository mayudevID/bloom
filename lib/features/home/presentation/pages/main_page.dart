// ignore_for_file: must_be_immutable, use_build_context_synchronously
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/database/account_context.dart';
import '../../../../core/database/feature_daos.dart';
import '../../../../core/database/sqlite_feature_apis.dart';
import '../../../../core/utils/theme.dart';
import '../../../habit/presentation/pages/habit_tracker_page.dart';
import '../../../pomodoro/presentation/pages/pomodoro_page.dart';
import '../../../todolist/presentation/pages/todolist_page.dart';
import '../../domain/load_backup_repository.dart';
import '../bloc/main/main_cubit.dart';
import '../widgets/navbar_button.dart';
import 'home_page.dart';

class MainPage extends StatelessWidget {
  const MainPage({Key? key, required this.isGetData}) : super(key: key);

  final bool isGetData;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) => MainCubit(
        loadBackupRepository: context.read<LoadBackupRepository>(),
        accountSession: context.read<AccountContextSession>(),
        accountDataTransactions: context.read<AccountDataTransactions>(),
        featureRepositories: context.read<AccountFeatureRepositories>(),
      )..getDataBackup(isGetData),
      child: const MainPageContent(),
    );
  }
}

class MainPageContent extends StatelessWidget {
  const MainPageContent({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final selectedTab = context.select((MainCubit cubit) => cubit.state.tab);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: BlocListener<MainCubit, MainState>(
        listener: (context, state) {
          if (state.status == LoadStatus.load) {
            showDialog(
              context: context,
              barrierDismissible: false,
              builder: (context) {
                return AlertDialog(
                  insetPadding: const EdgeInsets.only(
                    left: 120,
                    right: 120,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20.0),
                  ),
                  content: SizedBox(
                    height: 100,
                    child: Center(
                      child: SizedBox(
                        width: 50,
                        height: 50,
                        child: CircularProgressIndicator(
                          color: naturalBlack,
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          } else if (state.status == LoadStatus.finish) {
            Navigator.of(context).pop();
            context.read<MainCubit>().finishToDone();
          } else if (state.status == LoadStatus.error) {
            Navigator.of(context).maybePop();
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(state.errorMessage ?? 'Restore failed.'),
                ),
              );
          }
        },
        child: IndexedStack(
          index: selectedTab.index,
          children: const [
            HomePage(),
            PomodoroPage(),
            HabitTrackerPage(),
            ToDoListPage(),
          ],
        ),
      ),
      bottomNavigationBar: BottomAppBar(
        color: naturalWhite,
        surfaceTintColor: naturalWhite,
        shape: const CircularNotchedRectangle(),
        child: SizedBox(
          height: 56,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              NavbarButton(
                groupVal: selectedTab,
                value: MainTab.home,
                icon: "home",
              ),
              NavbarButton(
                groupVal: selectedTab,
                value: MainTab.pomodoro,
                icon: "timer",
              ),
              NavbarButton(
                groupVal: selectedTab,
                value: MainTab.habit,
                icon: "calendar",
              ),
              NavbarButton(
                groupVal: selectedTab,
                value: MainTab.todo,
                icon: "clipboard",
              ),
            ],
          ),
        ),
      ),
    );
  }
}
