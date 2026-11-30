import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../../core/utils/theme.dart';
import '../../data/models/habit_model.dart';
import '../bloc/habit_detail/habit_detail_bloc.dart';

class DayStreakWidget extends StatelessWidget {
  const DayStreakWidget({
    Key? key,
    required this.dayIndex,
    required this.initHabitModel,
  }) : super(key: key);

  final int dayIndex;
  final HabitModel initHabitModel;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HabitDetailBloc, HabitDetailState>(
      builder: (context, state) {
        final open =
            dayIndex < state.openDays.length && state.openDays[dayIndex];
        final checked =
            dayIndex < state.checkedDays.length && state.checkedDays[dayIndex];
        final date = dayIndex < state.scheduledAt.length
            ? state.scheduledAt[dayIndex]
            : null;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            color: open ? yellowDark : greyLight,
          ),
          height: 56,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Day ${dayIndex + 1}',
                      style: textParagraph.copyWith(
                        color: open ? Colors.black : greyDark,
                      ),
                    ),
                    Text(
                      date == null
                          ? 'Date unavailable'
                          : DateFormat('EEE, MMM d • h:mm a')
                              .format(date.toLocal()),
                      style: smallText.copyWith(
                        fontSize: 9,
                        color: open ? Colors.black87 : greyDark,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 40,
                height: 40,
                child: Checkbox(
                  activeColor: naturalBlack,
                  value: checked,
                  onChanged: open
                      ? (value) {
                          if (value == null) return;
                          context.read<HabitDetailBloc>().add(
                                HabitCompletionToggled(
                                  dayIndex: dayIndex,
                                  isCompleted: value,
                                ),
                              );
                        }
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
