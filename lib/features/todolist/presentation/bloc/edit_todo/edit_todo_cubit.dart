import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../data/models/task_model.dart';
import '../../../domain/todos_repository.dart';
import '../../../domain/todo_reminder_service.dart';

part 'edit_todo_state.dart';

class EditTodoCubit extends Cubit<EditTodoState> {
  EditTodoCubit({
    required TodosRepository todosRepository,
    required TaskModel taskModel,
  })  : _todosRepository = todosRepository,
        _taskModel = taskModel,
        super(EditTodoState.initial(taskModel));

  final TodosRepository _todosRepository;
  final TaskModel _taskModel;

  void titleChanged(String value) {
    emit(state.copyWith(title: value));
  }

  void descriptionChanged(String value) {
    emit(state.copyWith(description: value));
  }

  void timeChanged(DateTime time) {
    emit(
      state.copyWith(
        dateTime: time,
        isChoose: true,
        hasSelectedNewTime: true,
      ),
    );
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
    if (state.isTime &&
        state.hasSelectedNewTime &&
        !state.dateTime.isAfter(DateTime.now())) {
      emit(
        state.copyWith(
          saveError: 'Choose a future date and time for the reminder.',
        ),
      );
      return;
    }
    emit(
      state.copyWith(
        editTodoStatus: EditTodoStatus.load,
        isSaving: true,
      ),
    );
    try {
      final TaskModel newTaskModel = TaskModel(
        taskId: _taskModel.taskId,
        title: state.title,
        dateTime: state.dateTime,
        description: state.description,
        tags: state.tags,
        isRepeat: state.isRepeat,
        isTime: state.isTime,
        isChecked: state.isChecked,
      );

      final reminderStatus = await _todosRepository.saveTodo(newTaskModel);

      final getNewData = await _todosRepository.getTodos().first;
      final newDataRecentIndex = getNewData
          .indexWhere((element) => element.taskId == _taskModel.taskId);

      emit(
        state.copyWith(
          editTodoStatus: EditTodoStatus.saved,
          newTaskModel: getNewData[newDataRecentIndex],
          isSaving: false,
          reminderStatus: reminderStatus,
        ),
      );
    } on Object catch (error) {
      emit(
        state.copyWith(
          editTodoStatus: EditTodoStatus.error,
          isSaving: false,
          saveError: 'Task could not be saved: $error',
        ),
      );
    }
  }
}
