import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../../../core/database/account_context.dart';
import '../../../../authentication/data/repositories/local_auth_repository.dart';
import '../../../data/models/task_model.dart';
import '../../../domain/todos_history_repository.dart';
import '../../../domain/todos_repository.dart';

part 'todos_overview_event.dart';
part 'todos_overview_state.dart';

class TodosOverviewBloc extends Bloc<TodosOverviewEvent, TodosOverviewState> {
  TodosOverviewBloc({
    required TodosRepository todosRepository,
    required TodosHistoryRepository todosHistoryRepository,
    required LocalUserDataRepository localUserDataRepository,
  })  : _todosRepository = todosRepository,
        _localUserDataRepository = localUserDataRepository,
        super(TodosOverviewState()) {
    on<TodosOverviewSubscriptionRequested>(_onSubscriptionRequested);
    on<TodosOverviewTodoCompletionToggled>(_onTodoCompletionToggled);
    on<TodosOverviewTodoDeleted>(_onTodoDeleted);
    on<TodosOverviewUndoDeletionRequested>(_onUndoDeletionRequested);
    on<TodosOverviewFilterChanged>(_onFilterChanged);
    //on<TodosOverviewToggleAllRequested>(_onToggleAllRequested);
    //on<TodosOverviewClearCompletedRequested>(_onClearCompletedRequested);
  }

  final TodosRepository _todosRepository;
  final LocalUserDataRepository _localUserDataRepository;
  AccountContext? _lastDeletedTodoContext;

  Future<void> _onSubscriptionRequested(
    TodosOverviewSubscriptionRequested event,
    Emitter<TodosOverviewState> emit,
  ) async {
    emit(state.copyWith(status: () => TodosOverviewStatus.loading));

    await emit.forEach<List<TaskModel>>(
      _todosRepository.getTodos(),
      onData: (todos) => state.copyWith(
        status: () => TodosOverviewStatus.success,
        todos: () => todos,
      ),
      onError: (_, __) => state.copyWith(
        status: () => TodosOverviewStatus.failure,
      ),
    );
  }

  Future<void> _onTodoCompletionToggled(
    TodosOverviewTodoCompletionToggled event,
    Emitter<TodosOverviewState> emit,
  ) async {
    final context = _todosRepository.captureAccountContext();
    final expectedUserId =
        context?.userId ?? _localUserDataRepository.currentUserId;
    final changed = await _todosRepository.setCompletion(
      event.todo,
      event.isCompleted,
      context: context,
    );
    if (!changed) return;
    await _localUserDataRepository.updateUserData(
      expectedUserId: expectedUserId,
      update: (current) => current.copyWith(
        taskCompleted: event.isCompleted
            ? current.taskCompleted + 1
            : (current.taskCompleted - 1).clamp(0, 1 << 31).toInt(),
      ),
    );
  }

  Future<void> _onTodoDeleted(
    TodosOverviewTodoDeleted event,
    Emitter<TodosOverviewState> emit,
  ) async {
    final context = _todosRepository.captureAccountContext();
    final archived = await _todosRepository.moveTodoToHistory(
      event.todo,
      context: context,
    );
    if (!_todosRepository.isAccountContextCurrent(context)) return;
    _lastDeletedTodoContext = context;
    emit(state.copyWith(lastDeletedTodo: () => archived));
  }

  Future<void> _onUndoDeletionRequested(
    TodosOverviewUndoDeletionRequested event,
    Emitter<TodosOverviewState> emit,
  ) async {
    assert(
      state.lastDeletedTodo != null,
      'Last deleted todo can not be null.',
    );

    final todo = state.lastDeletedTodo!;
    final context = _lastDeletedTodoContext;
    if (!_todosRepository.isAccountContextCurrent(context)) {
      _lastDeletedTodoContext = null;
      emit(state.copyWith(lastDeletedTodo: () => null));
      return;
    }
    await _todosRepository.restoreTodoFromHistory(todo, context: context);
    _lastDeletedTodoContext = null;
    emit(state.copyWith(lastDeletedTodo: () => null));
  }

  void _onFilterChanged(
    TodosOverviewFilterChanged event,
    Emitter<TodosOverviewState> emit,
  ) {
    emit(state.copyWith(filter: () => event.filter));
  }

  // Future<void> _onToggleAllRequested(
  //   TodosOverviewToggleAllRequested event,
  //   Emitter<TodosOverviewState> emit,
  // ) async {
  //   final areAllCompleted = state.todos.every((todo) => todo.isCompleted);
  //   await _todosRepository.completeAll(isCompleted: !areAllCompleted);
  // }

  // Future<void> _onClearCompletedRequested(
  //   TodosOverviewClearCompletedRequested event,
  //   Emitter<TodosOverviewState> emit,
  // ) async {
  //   await _todosRepository.clearCompleted();
  // }
}
