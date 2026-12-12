import 'dart:async';

import 'package:domain_models/domain_models.dart';
import 'package:flutter/foundation.dart';
import 'package:operations_service/operations_service.dart';

import '../panel/panel_side.dart';

/// The window's operation cards, questions and delayed dismissals.
class WorkspaceOperationsController extends ChangeNotifier {
  WorkspaceOperationsController({
    required OperationsService service,
    required this._ask,
    required this._onFinished,
  }) : _service = service {
    _progress = service.progress.listen(_onProgress);
    for (final progress in service.current.values) {
      _onProgress(progress);
    }
  }

  static const shownAtMost = 4;
  final _stacks = {
    for (final side in <PanelSide?>[null, ...PanelSide.values])
      side: _StackChanges(),
  };

  /// The full list observes this controller. Each overlay only needs its
  /// visible cards and the total count on its overflow button.
  Listenable stackChanges(PanelSide? side) => _stacks[side]!;

  void _changed({int? updated}) {
    if (updated == null) {
      for (final stack in _stacks.values) {
        stack.refresh();
      }
    } else {
      final side = _panels[updated];
      final newer = _shownOperations.keys.where(
        (id) => id > updated && _panels[id] == side,
      );
      if (newer.take(shownAtMost).length < shownAtMost) {
        _stacks[side]!.refresh();
      }
    }
    notifyListeners();
  }

  final OperationsService _service;
  final Future<Answer?> Function(OperationQuestion question) _ask;
  final VoidCallback _onFinished;
  late final StreamSubscription<OperationProgress> _progress;
  final _shownOperations = <int, OperationProgress>{};
  final _dismissTimers = <int, Timer>{};
  final _operationTitles = <int, String>{};
  final _panels = <int, PanelSide>{};

  // The core starts question numbers over for each operation.
  final _askedQuestions = <(int, int)>{};
  final _openQuestions = <(int, int)>{};
  bool _disposed = false;

  List<OperationProgress> get operations =>
      _shownOperations.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  Map<int, String> get titles => Map.unmodifiable(_operationTitles);

  List<OperationProgress> operationsFor(PanelSide? side) => [
    for (final operation in operations)
      if (_panels[operation.id] == side) operation,
  ];

  /// A panel-started deletion keeps its card there through completion.
  void setPanel(int id, PanelSide side) {
    if (_disposed || _panels[id] == side) return;
    _panels[id] = side;
    _changed();
  }

  void setTitle(int id, String title) {
    if (_disposed || _operationTitles[id] == title) return;
    _operationTitles[id] = title;
    _changed(updated: id);
  }

  void _onProgress(OperationProgress progress) {
    if (_disposed || progress.kind == OpKind.calcSizes) return;
    final existing = _shownOperations.containsKey(progress.id);
    _shownOperations[progress.id] = progress;
    final question = progress.question;
    if (progress.state == OpState.waiting &&
        question != null &&
        !_askedQuestions.contains((progress.id, question.id))) {
      unawaited(ask(progress.id));
    }
    if (progress.state.isFinished) {
      _onFinished();
      _dismissTimers.remove(progress.id)?.cancel();
      final keep =
          progress.errors.isNotEmpty ||
          progress.state == OpState.failed ||
          progress.state == OpState.doneWithErrors;
      if (!keep) {
        _dismissTimers[progress.id] = Timer(
          const Duration(seconds: 3),
          () => dismiss(progress.id),
        );
      }
    }
    _changed(updated: existing ? progress.id : null);
  }

  /// Opens a waiting card's question again, unless its dialog is still open.
  Future<void> ask(int id) async {
    if (_disposed) return;
    final progress = _shownOperations[id];
    final question = progress?.question;
    if (progress?.state != OpState.waiting || question == null) return;
    final key = (id, question.id);
    if (!_openQuestions.add(key)) return;
    _askedQuestions.add(key);
    try {
      final answer = await _ask(question);
      if (_disposed) return;
      final current = _shownOperations[id];
      if (current?.state != OpState.waiting ||
          current?.question?.id != question.id) {
        return;
      }
      await _service.answer(id, question.id, answer ?? Answer.abort);
    } finally {
      _openQuestions.remove(key);
    }
  }

  void dismiss(int id) {
    if (_disposed) return;
    _dismissTimers.remove(id)?.cancel();
    _operationTitles.remove(id);
    _panels.remove(id);
    _askedQuestions.removeWhere((asked) => asked.$1 == id);
    if (_shownOperations.remove(id) == null) return;
    _changed();
    unawaited(_service.forget(id));
  }

  @override
  void dispose() {
    _disposed = true;
    for (final stack in _stacks.values) {
      stack.dispose();
    }
    unawaited(_progress.cancel());
    for (final timer in _dismissTimers.values) {
      timer.cancel();
    }
    _dismissTimers.clear();
    _shownOperations.clear();
    _operationTitles.clear();
    _panels.clear();
    _askedQuestions.clear();
    _openQuestions.clear();
    super.dispose();
  }
}

class _StackChanges extends ChangeNotifier {
  void refresh() => notifyListeners();
}
