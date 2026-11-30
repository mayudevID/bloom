// ignore_for_file: use_build_context_synchronously

import '../../domain/todos_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../../core/utils/function.dart';
import '../../../../core/utils/theme.dart';
import '../bloc/add_todo/add_todo_cubit.dart';
import '../../domain/todo_reminder_service.dart';

class AddTaskPage extends StatelessWidget {
  const AddTaskPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => AddTodoCubit(
        todosRepository: context.read<TodosRepository>(),
      ),
      child: const AddTaskPageContent(),
    );
  }
}

class AddTaskPageContent extends StatelessWidget {
  const AddTaskPageContent({Key? key}) : super(key: key);

  Future<DateTime> getTime(BuildContext context) async {
    TimeOfDay? pickedTime;
    final DateTime? pickedDate = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(DateTime.now().year),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      selectableDayPredicate: decideWhichDayToEnable,
    );
    if (pickedDate != null) {
      pickedTime = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.now(),
      );
    }
    if (pickedDate != null && pickedTime != null) {
      return DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
      );
    } else {
      return DateTime(1970);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = context.select((AddTodoCubit cubit) => cubit.state.title);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: naturalWhite,
      body: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          children: [
            SizedBox(height: MediaQuery.of(context).size.height * 0.07),
            Text("New Task", style: mainSubTitle),
            const SizedBox(height: 32),
            Align(
              alignment: Alignment.centerLeft,
              child: Text("Title", style: textParagraph),
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.all(5),
              height: 32,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                color: greyLight,
              ),
              child: BlocBuilder<AddTodoCubit, AddTodoState>(
                buildWhen: (previous, current) {
                  return previous.title != current.title;
                },
                builder: (context, state) {
                  return TextFormField(
                    onChanged: (val) {
                      context.read<AddTodoCubit>().titleChanged(val);
                    },
                    style: textForm,
                    cursorColor: naturalBlack,
                    decoration: InputDecoration.collapsed(
                      hintText: "Input title",
                      hintStyle: textForm.copyWith(color: greyDark),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: Text("Description", style: textParagraph),
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.all(5),
              height: 96,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                color: greyLight,
              ),
              child: BlocBuilder<AddTodoCubit, AddTodoState>(
                buildWhen: (previous, current) {
                  return previous.description != current.description;
                },
                builder: (context, state) {
                  return TextFormField(
                    onChanged: (val) {
                      context.read<AddTodoCubit>().descriptionChanged(val);
                    },
                    style: textForm,
                    maxLines: 5,
                    maxLength: 1000,
                    cursorColor: naturalBlack,
                    decoration: InputDecoration.collapsed(
                      hintText: "Input description",
                      hintStyle: textForm.copyWith(color: greyDark),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text("Time", style: textParagraph),
                SizedBox(
                  width: 48,
                  height: 28,
                  child: BlocBuilder<AddTodoCubit, AddTodoState>(
                    builder: (context, state) => Switch(
                      inactiveTrackColor: greyLight,
                      inactiveThumbColor: greyDark,
                      activeThumbColor: naturalBlack,
                      value: state.isTime,
                      onChanged: context.read<AddTodoCubit>().isTimeChanged,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            BlocBuilder<AddTodoCubit, AddTodoState>(
              builder: (context, state) {
                if (state.isTime) {
                  if (state.isChoose) {
                    return GestureDetector(
                      onTap: () async {
                        final pick = await getTime(context);
                        if (pick != DateTime(1970)) {
                          context.read<AddTodoCubit>().timeChanged(pick);
                        }
                      },
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 150,
                            height: 32,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(5),
                              color: greyLight,
                            ),
                            child: Center(
                              child: Text(
                                DateFormat('E, dd MMM y')
                                    .format(state.dateTime),
                                style: smallText,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            width: 120,
                            height: 32,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(5),
                              color: greyLight,
                            ),
                            child: Center(
                              child: Text(
                                DateFormat('jm').format(state.dateTime),
                                style: smallText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  } else {
                    return GestureDetector(
                      onTap: () async {
                        final pick = await getTime(context);
                        if (pick != DateTime(1970)) {
                          context.read<AddTodoCubit>().timeChanged(pick);
                        }
                      },
                      child: Container(
                        width: double.infinity,
                        height: 32,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          color: greyLight,
                        ),
                        child: Center(
                          child: Text(
                            "Pick time",
                            style: smallText,
                          ),
                        ),
                      ),
                    );
                  }
                } else {
                  return Container();
                }
              },
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text("Repeat", style: textParagraph),
                Container(
                  width: 122,
                  height: 32,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    color: greyLight,
                  ),
                  child: Center(
                    child: Text(
                      "None",
                      style: interBold12.copyWith(
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text("Tags", style: textParagraph),
                Container(
                  width: 122,
                  height: 32,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    color: greyLight,
                  ),
                  child: BlocBuilder<AddTodoCubit, AddTodoState>(
                    builder: (context, state) {
                      return Center(
                        child: DropdownButton(
                          borderRadius: BorderRadius.circular(10),
                          value: state.tags,
                          items: ['Basic', 'Important'].map((item) {
                            return DropdownMenuItem(
                              value: item,
                              child: Text(
                                item,
                                style: interBold12.copyWith(
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            );
                          }).toList(),
                          onChanged: (newVal) {
                            context.read<AddTodoCubit>().tagsChanged(
                                  newVal as String,
                                );
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            const Spacer(),
            BlocBuilder<AddTodoCubit, AddTodoState>(
              builder: (context, state) => GestureDetector(
                onTap: state.isSaving
                    ? null
                    : () async {
                        if (title.trim().isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Please enter a task title.'),
                            ),
                          );
                          return;
                        }
                        final cubit = context.read<AddTodoCubit>();
                        await cubit.saveTodo();
                        if (!context.mounted) return;
                        if (cubit.state.saveError != null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(cubit.state.saveError!)),
                          );
                          return;
                        }
                        final messenger = ScaffoldMessenger.of(context);
                        Navigator.of(context).pop();
                        final status = cubit.state.reminderStatus;
                        final message = status == TodoReminderStatus.denied
                            ? 'Task saved, but notifications are disabled. Enable them in Settings to receive reminders.'
                            : status == TodoReminderStatus.scheduledInexact
                                ? 'Task saved. Android may deliver this reminder later than requested. Enable Alarms & reminders in app settings for exact timing.'
                                : status == TodoReminderStatus.deferred
                                    ? 'Task saved. This reminder is waiting for notification scheduling capacity.'
                                    : status == TodoReminderStatus.failed
                                        ? 'Task saved, but its reminder could not be scheduled. It will be retried later.'
                                        : 'Task Added';
                        messenger
                            .showSnackBar(SnackBar(content: Text(message)));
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
                      state.isSaving ? 'Saving…' : 'Save',
                      style: buttonSmall.copyWith(color: naturalWhite),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () {
                Navigator.of(context).pop();
              },
              child: Text("Cancel", style: textParagraph),
            ),
            const SizedBox(height: 72),
          ],
        ),
      ),
    );
  }
}
