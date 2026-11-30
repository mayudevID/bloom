import 'package:bloc/bloc.dart';
import 'dart:math';
import '../../../domain/todos_repository.dart';
import 'package:equatable/equatable.dart';

import '../../../data/models/task_model.dart';
import '../../../domain/todo_reminder_service.dart';

part 'add_todo_state.dart';

class AddTodoCubit extends Cubit<AddTodoState> {
  AddTodoCubit({
    required TodosRepository todosRepository,
  })  : _todosRepository = todosRepository,
        super(AddTodoState.initial());
  final TodosRepository _todosRepository;

  void titleChanged(String value) {
    emit(state.copyWith(title: value));
  }

  void descriptionChanged(String value) {
    emit(state.copyWith(description: value));
  }

  void timeChanged(DateTime time) {
    emit(state.copyWith(dateTime: time, isChoose: true));
  }

  void tagsChanged(String value) {
    emit(state.copyWith(tags: value));
  }

  void isTimeChanged(bool value) {
    if (value == false) {
      emit(state.copyWith(isTime: value, isChoose: value));
    } else {
      emit(state.copyWith(isTime: value));
    }
  }

  Future<void> saveTodo() async {
    if (state.isSaving) return;
    if (state.isTime && !state.isChoose) {
      emit(
        state.copyWith(
          saveError:
              'Choose a reminder date and time, or turn the reminder off.',
        ),
      );
      return;
    }
    if (state.isTime && !state.dateTime.isAfter(DateTime.now())) {
      emit(
        state.copyWith(
          saveError: 'Choose a future date and time for the reminder.',
        ),
      );
      return;
    }
    emit(state.copyWith(isSaving: true));
    try {
      final TaskModel taskModel = TaskModel(
        taskId: Random.secure().nextInt(100000000),
        title: state.title,
        dateTime: state.dateTime,
        description: state.description,
        tags: state.tags,
        isRepeat: false,
        isTime: state.isTime,
        isChecked: false,
      );

      final reminderStatus = await _todosRepository.createTodo(taskModel);
      emit(state.copyWith(isSaving: false, reminderStatus: reminderStatus));
    } on Object catch (error) {
      emit(
        state.copyWith(
          isSaving: false,
          saveError: 'Task could not be saved: $error',
        ),
      );
    }
  }
}
