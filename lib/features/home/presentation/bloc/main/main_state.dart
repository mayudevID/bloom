part of 'main_cubit.dart';

enum MainTab { home, pomodoro, habit, todo }

enum LoadStatus { initial, load, finish, done, error }

class MainState extends Equatable {
  const MainState({
    this.tab = MainTab.home,
    this.status = LoadStatus.initial,
    this.errorMessage,
  });

  final MainTab tab;
  final LoadStatus status;
  final String? errorMessage;

  @override
  List<Object?> get props => [tab, status, errorMessage];
}
