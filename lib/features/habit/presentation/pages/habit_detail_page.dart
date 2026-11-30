import '../../../../core/routes/route_name.dart';
import '../../../authentication/data/repositories/local_auth_repository.dart';
import '../../data/models/habit_model.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../core/utils/notifications.dart';
import '../../../../core/utils/function.dart';
import '../../../../core/utils/theme.dart';
import '../../domain/habits_repository.dart';
import '../bloc/habit_detail/habit_detail_bloc.dart';
import '../widgets/day_streak_widget.dart';

class HabitsDetailPage extends StatelessWidget {
  const HabitsDetailPage({
    Key? key,
    required this.initHabitModel,
  }) : super(key: key);
  final HabitModel initHabitModel;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) => HabitDetailBloc(
        habitModel: initHabitModel,
        habitsRepository: context.read<HabitsRepository>(),
        localUserDataRepository: context.read<LocalUserDataRepository>(),
      ),
      child: HabitsDetailPageContent(initHabitModel: initHabitModel),
    );
  }
}

class HabitsDetailPageContent extends StatefulWidget {
  const HabitsDetailPageContent({
    Key? key,
    required this.initHabitModel,
  }) : super(key: key);
  final HabitModel initHabitModel;

  @override
  State<HabitsDetailPageContent> createState() =>
      _HabitsDetailPageContentState();
}

class _HabitsDetailPageContentState extends State<HabitsDetailPageContent>
    with WidgetsBindingObserver {
  Timer? _refreshTimer;
  StreamSubscription<HabitDetailState>? _stateSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _refreshTimer = null;
      context.read<HabitDetailBloc>().add(const HabitRefreshRequested());
      _watchState();
    });
  }

  void _watchState() {
    _stateSubscription ??= context
        .read<HabitDetailBloc>()
        .stream
        .listen((_) => _scheduleDeadline());
    _scheduleDeadline();
  }

  void _scheduleDeadline() {
    _refreshTimer?.cancel();
    final state = context.read<HabitDetailBloc>().state;
    final now = DateTime.now();
    DateTime? next;
    for (final date in state.scheduledAt) {
      if (date != null &&
          date.isAfter(now) &&
          (next == null || date.isBefore(next))) {
        next = date;
      }
    }
    if (next == null) return;
    _refreshTimer = Timer(next.difference(now), () {
      if (!mounted) return;
      context.read<HabitDetailBloc>().add(const HabitRefreshRequested());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<HabitDetailBloc>().add(const HabitRefreshRequested());
      processDueHabitNotifications();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _stateSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentHabit = context.select(
      (HabitDetailBloc bloc) =>
          bloc.state.initialHabit ?? widget.initHabitModel,
    );
    final missedCurrent = context.select(
      (HabitDetailBloc bloc) => bloc.state.missed,
    );
    final streakCurrent = context.select(
      (HabitDetailBloc bloc) => bloc.state.streak,
    );
    final streakLeftCurrent = context.select(
      (HabitDetailBloc bloc) => bloc.state.streakLeft,
    );

    return Scaffold(
      backgroundColor: naturalWhite,
      body: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          children: [
            SizedBox(height: MediaQuery.of(context).size.height * 0.07),
            Row(
              children: [
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(false),
                  child: Image.asset(
                    "assets/icons/arrow_back.png",
                    width: 24,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () {
                    final goals = (currentHabit.goals == "")
                        ? "No goals"
                        : currentHabit.goals;
                    final openDaysVal = currentHabit.openDays
                        .where((item) => item == true)
                        .length;
                    final total = openDaysVal == 0
                        ? 0.0
                        : (streakCurrent / openDaysVal) * 100;
                    SharePlus.instance.share(
                      ShareParams(
                        text: '''
                      Habit: ${currentHabit.title}
                      Goals: $goals

                      $openDaysVal of ${currentHabit.durationDays}
                      Missed: $missedCurrent of $openDaysVal
                      Streak: $streakCurrent of $openDaysVal ($total%)
                      Streak Left: $streakLeftCurrent
                    ''',
                      ),
                    );
                  },
                  child: Image.asset(
                    "assets/icons/share.png",
                    width: 24,
                  ),
                ),
                const SizedBox(width: 16),
                GestureDetector(
                  onTap: () async {
                    Navigator.of(context).pop(true);
                  },
                  child: Image.asset(
                    "assets/icons/delete.png",
                    width: 24,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 32),
            Row(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: yellowDark),
                    color: const Color(0xffFCF7D3),
                  ),
                  // Done
                  child: Image.asset(
                    currentHabit.iconImg,
                    width: 32,
                    scale: 3,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(currentHabit.title, style: buttonLarge),
                      Text(
                        todToString(
                          TimeOfDay.fromDateTime(currentHabit.timeOfDay),
                        ),
                        style: textForm,
                      ),
                    ],
                  ),
                ),
                BlocBuilder<HabitDetailBloc, HabitDetailState>(
                  builder: (context, state) {
                    final int count =
                        state.checkedDays.where((item) => item == true).length;
                    return Text(
                      "$count/${currentHabit.durationDays}",
                      style: textForm,
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  "Progress",
                  style: smallText.copyWith(fontWeight: FontWeight.w700),
                ),
                Text(
                  "View Statistic",
                  style: smallText.copyWith(
                    fontWeight: FontWeight.w400,
                    fontSize: 8,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    BlocBuilder<HabitDetailBloc, HabitDetailState>(
                      builder: (context, state) {
                        return Text(
                          state.missed.toString(),
                          style: const TextStyle(
                            fontFamily: "Poppins",
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                          ),
                        );
                      },
                    ),
                    Text(
                      "Missed",
                      style: smallTextLink.copyWith(fontSize: 10),
                    ),
                  ],
                ),
                const SizedBox(width: 24),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    BlocBuilder<HabitDetailBloc, HabitDetailState>(
                      builder: (context, state) {
                        return Text(
                          state.streak.toString(),
                          style: const TextStyle(
                            fontFamily: "Poppins",
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                          ),
                        );
                      },
                    ),
                    Text(
                      "Streak",
                      style: smallTextLink.copyWith(fontSize: 10),
                    ),
                  ],
                ),
                const SizedBox(width: 24),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    BlocBuilder<HabitDetailBloc, HabitDetailState>(
                      builder: (context, state) {
                        return Text(
                          state.streakLeft.toString(),
                          style: const TextStyle(
                            fontFamily: "Poppins",
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                          ),
                        );
                      },
                    ),
                    Text(
                      "Streak Left",
                      style: smallTextLink.copyWith(fontSize: 10),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                "Daily Streak",
                style: smallText.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 311,
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: ListView.builder(
                  itemCount: currentHabit.durationDays,
                  itemBuilder: (context, idx) {
                    return DayStreakWidget(
                      dayIndex: idx,
                      initHabitModel: currentHabit,
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 56),
            GestureDetector(
              onTap: () async {
                await Navigator.of(context).pushNamed(
                  RouteName.EDITHABIT,
                  arguments: currentHabit,
                );
                if (context.mounted) {
                  context
                      .read<HabitDetailBloc>()
                      .add(const HabitRefreshRequested());
                }
              },
              child: Container(
                width: 202,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: naturalBlack,
                ),
                child: Center(
                  child: Text(
                    "Edit",
                    style: buttonSmall.copyWith(
                      color: naturalWhite,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
