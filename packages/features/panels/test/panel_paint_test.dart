import 'dart:async';

import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:operations_service/operations_service.dart';
import 'package:panels_feature/panels_feature.dart';
import 'package:panels_feature/src/panel/inline_rename.dart';
import 'package:panels_feature/src/panel/panel_header.dart';
import 'package:panels_feature/src/panel/rows_list.dart';

import 'support/workspace_harness.dart';

class _Find extends Mock implements FindService {}

// Count text actually painted inside a row. Flutter also reports cached
// boundaries when compositing them, so counting those would overstate paints.
class _Paints {
  final rows = <String>{};
  final headers = <PanelHeader>{};
  void record(RenderObject child) {
    if (child is! RenderParagraph || child.isRepaintBoundary) return;
    final element = (child.debugCreator as DebugCreator).element;
    final row = element.findAncestorWidgetOfExactType<RowDragArea>();
    if (row != null) rows.add(row.entry.path);
    final header = element.findAncestorWidgetOfExactType<PanelHeader>();
    if (header != null) headers.add(header);
  }
}

Future<_Paints> _paints(
  WidgetTester tester,
  FutureOr<void> Function() act,
) async {
  final result = _Paints();
  final old = debugOnProfilePaint;
  debugOnProfilePaint = result.record;
  try {
    await act();
    for (var i = 0; i < 18; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  } finally {
    debugOnProfilePaint = old;
  }
  return result;
}

void main() {
  late WorkspaceHarness h;
  setUpAll(WorkspaceHarness.registerFallbacks);
  setUp(() async {
    h = WorkspaceHarness();
    await h.setUp();
    for (final path in ['/left', '/right']) {
      h.addFolder(
        path,
        List.generate(240, (i) => '${i.toString().padLeft(3, '0')}.txt'),
      );
    }
  });
  tearDown(() => h.tearDown());
  PanelCubit left(WidgetTester t) =>
      t.element(find.byType(PanelView).first).read<PanelCubit>();

  Future<PanelCubit> editDraft(WidgetTester t) async {
    when(() => h.files.rename(any(), any()))
        .thenAnswer((_) async => '/home/docs/draft.txt');
    await h.pump(t, left: '/home/docs', right: '/right');
    final panel = left(t)
      ..setLayout(PanelLayout.thumbnailIndex)
      ..moveCursorTo(2);
    await t.pumpAndSettle();
    expect(panel.state.active!.focused!.name, 'b.txt');
    panel.startRenaming();
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText).first, 'draft.txt');
    return panel;
  }

  testWidgets('a removed file cannot redirect an inline rename', (t) async {
    final panel = await editDraft(t);
    h.folders['/home/docs']!.removeWhere((e) => e.name == 'b.txt');
    h.changes.add(panel.state.active!.id);
    await h.settle(t);
    expect(panel.state.active!.focused!.name, 'c.md');
    expect(panel.state.active!.renaming, isNull);
    expect(find.text('draft.txt'), findsNothing);
    verifyNever(() => h.files.rename(any(), any()));
  });

  testWidgets('a stale editor cannot rename the same row in another tab', (
    t,
  ) async {
    final panel = await editDraft(t);
    final editor = t.widget<InlineRename>(find.byType(InlineRename));
    final first = panel.state.active!;
    await panel.newTab(location: first.location);
    panel.moveCursorTo(first.cursor);
    panel.startRenaming();
    expect(panel.state.active!.id, isNot(first.id));
    expect(panel.state.active!.focused!.path, first.focused!.path);
    editor.onCommit('draft.txt');
    editor.onCancel();
    await h.settle(t);
    expect(panel.state.active!.renaming, first.cursor);
    expect(find.text('draft.txt'), findsNothing);
    verifyNever(() => h.files.rename(any(), any()));
  });

  testWidgets('an inline rename follows its row through a refresh', (t) async {
    final panel = await editDraft(t);
    h.folders['/home/docs']!.removeWhere((e) => e.name == 'a.txt');
    h.changes.add(panel.state.active!.id);
    await h.settle(t);
    expect(panel.state.active!.renaming, 1);
    expect(panel.state.active!.focused!.name, 'b.txt');
    expect(find.text('draft.txt'), findsOneWidget);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await h.settle(t);
    verify(() => h.files.rename('/home/docs/b.txt', 'draft.txt')).called(1);
  });

  for (final mode in [2, 0, 1, PanelLayout.thumbnailIndex]) {
    testWidgets('layout $mode changes the drop action without painting rows', (
      t,
    ) async {
      when(() => h.files.volumeOf(any())).thenReturn(1);
      await h.pump(t, left: '/left', right: '/right');
      left(t).setLayout(mode);
      await t.pumpAndSettle();
      final row = find.byWidgetPredicate(
        (w) => w is RowDragArea && w.entry.path == '/left/001.txt',
      );
      final target = FileDropTarget.at(t.element(row), t.getCenter(row))!;
      FileDropOperation hover(FileDropOperation operation) => target.onOver(
        FileDragInfo(
          paths: const ['/right/001.txt'],
          itemCount: 1,
          allowed: {operation},
        ),
      );
      expect(hover(FileDropOperation.move), FileDropOperation.move);
      await t.pumpAndSettle();
      final paint = await _paints(t, () {
        expect(hover(FileDropOperation.copy), FileDropOperation.copy);
      });
      expect(find.text('Copy 1 item → /left'), findsOneWidget);
      expect(paint.rows, isEmpty);
      target.onLeave();
      await t.pumpAndSettle();
    });

    testWidgets(
      'layout $mode paints only the moving cursor and changed marks',
      (t) async {
        await h.pump(t, left: '/left', right: '/right');
        final p = left(t)
          ..setLayout(mode)
          ..moveCursorTo(2);
        await t.pumpAndSettle();
        final step = await _paints(t, () => p.moveCursorTo(3));
        expect(step.rows, unorderedEquals(['/left/001.txt', '/left/002.txt']));
        final mark = await _paints(t, p.toggleSelection);
        expect(mark.rows, {'/left/002.txt'});
        expect(p.state.active!.selected, {'002.txt'});
        final back = await _paints(t, () => p.moveCursorTo(2));
        expect(back.rows, step.rows);
        expect(back.headers, isEmpty);
        p.moveLast();
        await t.pumpAndSettle();
        h.addFolder('/short', ['before.txt', 'fresh.txt']);
        await p.open(const Location.native('/short'));
        await t.pumpAndSettle();
        final fresh = find.byWidgetPredicate(
          (w) => w is RowDragArea && w.entry.name == 'fresh.txt',
        );
        expect(fresh, findsOneWidget);
        await t.tap(fresh);
        // Let the double-tap recognizer release the single click.
        await h.settle(t);
        expect(p.state.active!.focused?.path, '/short/fresh.txt');

        // The same cell now has a different index, and its old one is gone.
        h.folders['/short']!.removeAt(0);
        await p.refresh();
        await t.pumpAndSettle();
        expect(p.state.active!.focused?.name, 'fresh.txt');
        expect(p.state.active!.cursor, 1);
        expect(p.state.active!.layoutIndex, mode);
        final unchanged = await _paints(t, () => p.moveCursorTo(1));
        expect(unchanged.rows, isEmpty);
        final shifted = await _paints(t, p.toggleSelection);
        expect(shifted.rows, {'/short/fresh.txt'});
        p.moveFirst();
        await t.pumpAndSettle();
        expect(p.state.active!.cursor, 0);
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets('unchanged directory events keep the manual scroll offset', (
    t,
  ) async {
    await h.pump(t, left: '/left', right: '/right');
    final panel = left(t);
    final scroll = t
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(RowsList).first,
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    scroll.jumpTo(900);
    await t.pumpAndSettle();
    final event = await _paints(t, () => h.changes.add(panel.state.active!.id));
    expect(scroll.pixels, 900);
    expect(event.rows, isEmpty);
    h.addFolder('/left', ['new.txt']);
    h.changes.add(panel.state.active!.id);
    await t.pumpAndSettle();
    expect(panel.state.active!.rows.last.name, 'new.txt');
    expect(scroll.pixels, 900);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(scroll.pixels, lessThan(900));
  });
  testWidgets(
    'copy preferences and operation progress leave both panels alone',
    (t) async {
      await h.pump(t, left: '/left', right: '/right');
      final pref = await _paints(t, () {
        unawaited(
          h.preferences.update(
            (p) => p.copyWith(verifyCopies: !p.verifyCopies),
          ),
        );
      });
      expect(pref.rows, isEmpty);
      expect(pref.headers, isEmpty);
      void progress(int amount) => h.progress.add(
        OperationProgress(
          id: 1,
          kind: OpKind.copy,
          state: OpState.running,
          bytesDone: amount,
          bytesTotal: 100,
        ),
      );
      progress(10);
      await h.settle(t);
      final update = await _paints(t, () => progress(30));
      expect(update.rows, isEmpty);
      expect(update.headers, isEmpty);
    },
  );
  testWidgets(
    'active and background search counters do not paint the listing',
    (t) async {
      final query = _Find();
      const request = FindRequest(root: '/left', name: '*.txt');
      final updates = StreamController<FindUpdate>.broadcast();
      addTearDown(updates.close);
      when(() => query.updates).thenAnswer((_) => updates.stream);
      when(() => query.start(request)).thenAnswer((_) async => 1);
      when(() => query.cancel(any())).thenAnswer((_) async {});
      await h.pump(t, left: '/left', right: '/right', find: query);
      final panel = left(t);
      await panel.newSearchTab(request);
      updates.add(
        FindUpdate(
          findId: 1,
          hits: [FindHit(path: '/left/a.txt', isDir: false, size: 1)],
        ),
      );
      await h.settle(t);
      expect(panel.state.active!.rows.single.name, 'a.txt');
      final active = await _paints(
        t,
        () => updates.add(const FindUpdate(findId: 1, scanned: 10)),
      );
      expect(panel.state.active!.search!.scanned, 10);
      expect(active.rows, isEmpty);
      panel.showTab(0);
      await h.settle(t);
      final hidden = await _paints(
        t,
        () => updates.add(
          FindUpdate(
            findId: 1,
            scanned: 20,
            hits: [FindHit(path: '/left/b.txt', isDir: false, size: 1)],
          ),
        ),
      );
      expect(hidden.rows, isEmpty);
      expect(hidden.headers, isEmpty);
      panel.showTab(1);
      await h.settle(t);
      expect(find.text('b.txt'), findsWidgets);
    },
  );
}
