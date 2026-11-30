import 'package:bloc/bloc.dart';
import '../../../../../core/utils/function.dart';
import '../../../data/models/pomodoro_model.dart';
import 'package:equatable/equatable.dart';

import '../../../domain/pomodoros_repository.dart';
part 'add_pomodoro_state.dart';

class AddPomodoroCubit extends Cubit<AddPomodoroState> {
  AddPomodoroCubit(this._pomodorosRepository)
      : super(AddPomodoroState.initial());
  final PomodorosRepository _pomodorosRepository;

  void titleChanged(String value) {
    emit(state.copyWith(title: value, status: AddPomodoroStatus.initial));
  }

  void durationChanged(int value) {
    emit(state.copyWith(duration: value, status: AddPomodoroStatus.initial));
  }

  void sessionChanged(int value) {
    emit(state.copyWith(session: value, status: AddPomodoroStatus.initial));
  }

  void savePomodoro() async {
    if (state.status == AddPomodoroStatus.submitting) {
      return;
    }
    final candidate = PomodoroModel(
      pomodoroId: getRandomId(),
      title: state.title.trim(),
      durationMinutes: state.duration,
      session: state.session,
    );
    if (!candidate.isValid) {
      emit(state.copyWith(status: AddPomodoroStatus.error));
      return;
    }
    emit(state.copyWith(status: AddPomodoroStatus.submitting));
    try {
      await _pomodorosRepository.savePomodoro(candidate);
      emit(state.copyWith(status: AddPomodoroStatus.success));
    } catch (_) {
      emit(state.copyWith(status: AddPomodoroStatus.error));
    }
  }
}
