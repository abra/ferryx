import 'package:component_library/component_library.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:domain_models/domain_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart' hide Answer;
import 'package:panels_feature/panels_feature.dart';
import 'package:panels_feature/src/operations/operations_cards.dart';

import 'support/workspace_harness.dart';

/// The core numbers each operation's questions from 1: the window asks
/// every operation's question, not only the first operation's.
void main() {
  setUpAll(() {
    WorkspaceHarness.registerFallbacks();
    registerFallbackValue(Answer.skip);
  });

  late WorkspaceHarness h;
  late List<(int, int, Answer)> answered;

  setUp(() async {
    h = WorkspaceHarness();
    await h.setUp();
    answered = [];
    when(() => h.operations.answer(any(), any(), any())).thenAnswer((call) {
      answered.add((
        call.positionalArguments[0] as int,
        call.positionalArguments[1] as int,
        call.positionalArguments[2] as Answer,
      ));
      return Future<void>.value();
    });
  });

  tearDown(() => h.tearDown());

  OperationProgress waiting(int operation) => OperationProgress(
    id: operation,
    kind: OpKind.copy,
    state: OpState.waiting,
    question: const OperationQuestion(
      id: 1,
      kind: QuestionKind.conflict,
      message: '“notes.txt” already exists',
      answers: [Answer.overwrite, Answer.skip, Answer.keepBoth, Answer.abort],
    ),
  );

  testWidgets('overflow opens a live list and reveals every error path', (
    tester,
  ) async {
    await h.pump(tester);
    final en = lookupFerryxLocalizations(const Locale('en'));
    for (var id = 1; id <= 5; id++) {
      h.progress.add(
        OperationProgress(
          id: id,
          kind: OpKind.copy,
          state: OpState.doneWithErrors,
          errors: [
            OperationError(path: '/from/first$id', message: 'failed'),
            OperationError(path: '/from/second$id', message: 'unreadable'),
          ],
        ),
      );
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(en.opsAll(5)));
    await tester.tap(find.text(en.opsAll(5)));
    await tester.pumpAndSettle();
    expect(find.text(en.operationsTitle), findsOneWidget);
    final info = find.descendant(
      of: find.byType(AppDialog),
      matching: find.byWidgetPredicate(
        (w) => w is AppIconButton && w.tooltip == en.operationDetails,
      ),
    );
    await tester.tap(info.first);
    await tester.pumpAndSettle();
    expect(find.textContaining('/from/second5'), findsOneWidget);
    expect(find.text(en.copyDetails), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    h.progress.add(
      const OperationProgress(
        id: 6,
        kind: OpKind.move,
        state: OpState.doneWithErrors,
        errors: [OperationError(path: '/six', message: 'updated')],
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AppDialog),
        matching: find.textContaining('updated'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a second operation\'s question 1 is asked too', (tester) async {
    await h.pump(tester);
    h.progress.add(waiting(1));
    await tester.pumpAndSettle();
    // Esc stops the operation: the dialog answers abort.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(answered, [(1, 1, Answer.abort)]);

    h.progress.add(waiting(2));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(answered, [(1, 1, Answer.abort), (2, 1, Answer.abort)]);

    // The same question reported again is not asked twice.
    h.progress.add(waiting(2));
    await tester.pumpAndSettle();
    expect(answered, hasLength(2));
  });

  testWidgets('waiting freezes real progress and never invents a percentage', (
    tester,
  ) async {
    await h.pump(tester);
    final panels = tester
        .widgetList<PanelView>(find.byType(PanelView))
        .toList();
    final bar = find.descendant(
      of: find.byType(OperationsCards),
      matching: find.byType(AppProgressBar),
    );
    for (final (state, done, total) in [
      (OpState.running, 73, 100),
      (OpState.waiting, 73, 100),
      (OpState.running, 75, 100),
      (OpState.waiting, 0, 0),
    ]) {
      h.progress.add(
        OperationProgress(
          id: 1,
          kind: OpKind.copy,
          state: state,
          bytesDone: done,
          bytesTotal: total,
        ),
      );
      await tester.pumpAndSettle();
      final progress = tester.widget<AppProgressBar>(bar);
      expect(progress.animate, state == OpState.running);
      expect(progress.value, total == 0 ? isNull : done / total);
      final semantics = tester.widget<Semantics>(
        find.descendant(of: bar, matching: find.byType(Semantics)).first,
      );
      expect(semantics.properties.value, total == 0 ? isNull : '$done%');
      if (total == 0) {
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.descendant(
                  of: bar,
                  matching: find.byType(LinearProgressIndicator),
                ),
              )
              .value,
          isNotNull,
        );
      }
      expect(tester.widgetList<PanelView>(find.byType(PanelView)), panels);
    }
  });

  testWidgets('progress updates cards without rebuilding either panel', (
    tester,
  ) async {
    await h.pump(tester);
    final before = tester
        .widgetList<PanelView>(find.byType(PanelView))
        .toList();
    for (final bytes in [10, 20, 30]) {
      h.progress.add(
        OperationProgress(
          id: 1,
          kind: OpKind.copy,
          state: OpState.running,
          bytesDone: bytes,
          bytesTotal: 100,
        ),
      );
      await tester.pump();
      await tester.pump();
      final after = tester
          .widgetList<PanelView>(find.byType(PanelView))
          .toList();
      expect(after, hasLength(2));
      for (var i = 0; i < after.length; i++) {
        expect(after[i], same(before[i]));
      }
      final cards = tester.widget<OperationsCards>(
        find.byType(OperationsCards),
      );
      expect(cards.operations.single.bytesDone, bytes);
    }
  });
}
