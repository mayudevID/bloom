part of 'edit_todo_cubit.dart';

enum EditTodoStatus { init, load, saved, error }

class EditTodoState extends Equatable {
  const EditTodoState({
    required this.taskId,
    required this.title,
    required this.dateTime,
    required this.description,
    required this.tags,
    required this.isRepeat,
    required this.isTime,
    required this.isChecked,
    required this.isChoose,
    required this.editTodoStatus,
    required this.newTaskModel,
    this.hasSelectedNewTime = false,
    this.isSaving = false,
    this.saveError,
    this.reminderStatus,
  });

  factory EditTodoState.initial(TaskModel taskModel) {
    return EditTodoState(
      taskId: taskModel.taskId,
      title: taskModel.title,
      dateTime: taskModel.dateTime,
      description: taskModel.description,
      tags: taskModel.tags,
      isRepeat: taskModel.isRepeat,
      isTime: taskModel.isTime,
      isChecked: taskModel.isChecked,
      isChoose: taskModel.isTime,
      editTodoStatus: EditTodoStatus.init,
      newTaskModel: taskModel,
    );
  }
  final int taskId;
  final String title;
  final DateTime dateTime;
  final String description;
  final String tags;
  final bool isRepeat;
  final bool isTime;
  final bool isChecked;
  final bool isChoose;
  final EditTodoStatus editTodoStatus;
  final TaskModel newTaskModel;
  final bool hasSelectedNewTime;
  final bool isSaving;
  final String? saveError;
  final TodoReminderStatus? reminderStatus;

  @override
  List<Object?> get props => [
        taskId,
        title,
        dateTime,
        description,
        tags,
        isRepeat,
        isTime,
        isChecked,
        isChoose,
        editTodoStatus,
        newTaskModel,
        hasSelectedNewTime,
        isSaving,
        saveError,
        reminderStatus,
      ];

  EditTodoState copyWith({
    int? taskId,
    String? title,
    DateTime? dateTime,
    String? description,
    String? tags,
    bool? isRepeat,
    bool? isTime,
    bool? isChecked,
    bool? isChoose,
    EditTodoStatus? editTodoStatus,
    TaskModel? newTaskModel,
    bool? hasSelectedNewTime,
    bool? isSaving,
    String? saveError,
    TodoReminderStatus? reminderStatus,
  }) {
    return EditTodoState(
      taskId: taskId ?? this.taskId,
      title: title ?? this.title,
      dateTime: dateTime ?? this.dateTime,
      description: description ?? this.description,
      tags: tags ?? this.tags,
      isRepeat: isRepeat ?? this.isRepeat,
      isTime: isTime ?? this.isTime,
      isChecked: isChecked ?? this.isChecked,
      isChoose: isChoose ?? this.isChoose,
      editTodoStatus: editTodoStatus ?? this.editTodoStatus,
      newTaskModel: newTaskModel ?? this.newTaskModel,
      hasSelectedNewTime: hasSelectedNewTime ?? this.hasSelectedNewTime,
      isSaving: isSaving ?? this.isSaving,
      saveError: saveError,
      reminderStatus: reminderStatus ?? this.reminderStatus,
    );
  }
}
