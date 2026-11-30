// ignore_for_file: use_build_context_synchronously

import '../../../../core/routes/route_name.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../../core/utils/function.dart';
import '../../../../core/utils/theme.dart';
import '../../data/models/task_model.dart';
import '../../domain/todos_repository.dart';
import '../../domain/todo_reminder_service.dart';
import '../bloc/edit_todo/edit_todo_cubit.dart';

class EditTaskPage extends StatelessWidget {
  const EditTaskPage({
    Key? key,
    required this.initTaskModel,
  }) : super(key: key);

  final TaskModel initTaskModel;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => EditTodoCubit(
        taskModel: initTaskModel,
        todosRepository: context.read<TodosRepository>(),
      ),
      child: EditTaskPageContent(initTaskModel: initTaskModel),
    );
  }
}

class EditTaskPageContent extends StatelessWidget {
  const EditTaskPageContent({Key? key, required this.initTaskModel})
      : super(key: key);

  final TaskModel initTaskModel;

  @override
  Widget build(BuildContext context) {
    final title = context.select((EditTodoCubit cubit) => cubit.state.title);

    Future<DateTime> getTime() async {
      TimeOfDay? pickedTime;
      final DateTime? pickedDate = await showDatePicker(
        context: context,
        initialDate: DateTime.now(), // Refer step 1
        firstDate: DateTime(DateTime.now().year), // Refer step 2
        lastDate: DateTime.now().add(const Duration(days: 365)), // Refer step 2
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

    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: naturalWhite,
      body: BlocListener<EditTodoCubit, EditTodoState>(
        listener: (context, state) {
          if (state.saveError != null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(state.saveError!)),
            );
            return;
          }
          if (state.editTodoStatus == EditTodoStatus.saved) {
            final status = state.reminderStatus;
            if (status == TodoReminderStatus.denied ||
                status == TodoReminderStatus.failed ||
                status == TodoReminderStatus.deferred ||
                status == TodoReminderStatus.scheduledInexact) {
              final message = status == TodoReminderStatus.denied
                  ? 'Task saved, but notifications are disabled. Enable them in Settings to receive reminders.'
                  : status == TodoReminderStatus.scheduledInexact
                      ? 'Task saved. Android may deliver this reminder later than requested. Enable Alarms & reminders in app settings for exact timing.'
                      : status == TodoReminderStatus.deferred
                          ? 'Task saved. This reminder is waiting for notification scheduling capacity.'
                          : 'Task saved, but its reminder could not be scheduled. It will be retried later.';
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(message)),
              );
            }
            Navigator.of(context)
              ..pop()
              ..pop(false)
              ..pushNamed(
                RouteName.TASKDETAIL,
                arguments: state.newTaskModel,
              );
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              SizedBox(height: MediaQuery.of(context).size.height * 0.07),
              Text("Edit Task", style: mainSubTitle),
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
                child: BlocBuilder<EditTodoCubit, EditTodoState>(
                  buildWhen: (previous, current) {
                    return previous.title != current.title;
                  },
                  builder: (context, state) {
                    return TextFormField(
                      initialValue: initTaskModel.title,
                      onChanged: (val) {
                        context.read<EditTodoCubit>().titleChanged(val);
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
                child: BlocBuilder<EditTodoCubit, EditTodoState>(
                  buildWhen: (previous, current) {
                    return previous.description != current.description;
                  },
                  builder: (context, state) {
                    return TextFormField(
                      initialValue: initTaskModel.description,
                      onChanged: (val) {
                        context.read<EditTodoCubit>().descriptionChanged(val);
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
                    width: 34,
                    height: 20,
                    child: BlocBuilder<EditTodoCubit, EditTodoState>(
                      builder: (context, state) {
                        return Switch(
                          inactiveTrackColor: greyLight,
                          inactiveThumbColor: greyDark,
                          activeThumbColor: naturalBlack,
                          value: state.isTime,
                          onChanged: (val) {
                            context.read<EditTodoCubit>().isTimeChanged(val);
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              BlocBuilder<EditTodoCubit, EditTodoState>(
                builder: (context, state) {
                  if (state.isTime) {
                    if (state.isChoose) {
                      return GestureDetector(
                        onTap: () async {
                          final pick = await getTime();
                          if (pick != DateTime(1970)) {
                            context.read<EditTodoCubit>().timeChanged(pick);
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
                          final pick = await getTime();
                          if (pick != DateTime(1970)) {
                            context.read<EditTodoCubit>().timeChanged(pick);
                          }
                        },
                        child: Container(
                          width: 278,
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
                    child: BlocBuilder<EditTodoCubit, EditTodoState>(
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
                              context.read<EditTodoCubit>().tagsChanged(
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
              BlocBuilder<EditTodoCubit, EditTodoState>(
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
                          await context.read<EditTodoCubit>().saveTodo();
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
      ),
    );
  }
}
