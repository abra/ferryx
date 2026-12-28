import 'dart:async';

import 'package:domain_models/domain_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:operations_service/operations_service.dart';
import 'package:panels_feature/panels_feature.dart';
import 'package:panels_feature/src/panel/panel_search_bar.dart';

import 'support/workspace_harness.dart';

class _Find extends Mock implements FindService {}

void main() {
  const request = FindRequest(
    root: '/home/docs',
    name: '*.log',
    content: ContentQuery(text: 'private text'),
    size: SizeCondition(op: SizeOp.greater, bytes: 10 * 1024 * 1024),
    modifiedWithinDays: 7,
    includeFolders: false,
  );
  late WorkspaceHarness h;
  late StreamController<FindUpdate> updates;
  setUpAll(() {
    WorkspaceHarness.registerFallbacks();
    registerFallbackValue(request);
  });
  setUp(() async {
    h = WorkspaceHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  Future<PanelCubit> start(
    WidgetTester t, {
    double scale = 1,
  }) async {
    final query = _Find();
    updates = StreamController<FindUpdate>.broadcast();
    addTearDown(updates.close);
    var id = 0;
    when(() => query.updates).thenAnswer((_) => updates.stream);
    when(() => query.start(any())).thenAnswer((_) async => ++id);
    when(() => query.cancel(any())).thenAnswer((_) async {});
    await h.pump(t, textScale: scale, find: query);
    final panel = t.element(find.byType(PanelView).first).read<PanelCubit>();
    await panel.newSearchTab(request);
    await h.settle(t);
    return panel;
  }

  testWidgets('hits and cursor moves leave the filter bar intact', (t) async {
    final panel = await start(t);
    final bar = t.widget<PanelSearchBar>(find.byType(PanelSearchBar));
    updates.add(
      const FindUpdate(
        findId: 1,
        scanned: 10,
        hits: [
          FindHit(path: '/home/docs/a.log', isDir: false, size: 123),
          FindHit(path: '/home/docs/b.log', isDir: false, size: 456),
        ],
      ),
    );
    await h.settle(t);
    panel.moveCursorTo(1);
    await h.settle(t);
    expect(panel.state.active!.focused!.name, 'b.log');
    expect(t.widget<PanelSearchBar>(find.byType(PanelSearchBar)), same(bar));
  });

  testWidgets(
    'two conditions stay visible and the menu keeps content private',
    (t) async {
      final panel = await start(t);
      expect(find.text('*.log'), findsOneWidget);
      expect(find.text('7 days'), findsOneWidget);
      expect(find.text('> 10 MB'), findsOneWidget);
      await t.tap(find.text('+1'));
      await h.settle(t);
      expect(find.textContaining('private text'), findsNothing);
      await t.tap(find.text('Remove filter: Text'));
      await h.settle(t);
      expect(panel.state.active!.search!.request.content, isNull);
      expect(find.text('+1'), findsNothing);
      Focus.of(t.element(find.text('> 10 MB'))).requestFocus();
      await t.pump();
      await h.press(t, LogicalKeyboardKey.enter);
      expect(panel.state.active!.search!.request.size, isNull);
      expect(find.text('Files only'), findsOneWidget);
    },
  );

  testWidgets(
    'at large text in a narrow panel all filters remain keyboard accessible',
    (t) async {
      final panel = await start(t, scale: 1.6);
      t
          .element(find.byType(PanelView).first)
          .read<WorkspaceCubit>()
          .setSplit(WorkspaceCubit.minFraction);
      await h.settle(t);
      expect(
        t.getSize(find.byType(PanelSearchBar)).width,
        lessThanOrEqualTo(240),
      );
      final menu = find.text('+3');
      expect(menu, findsOneWidget);
      Focus.of(t.element(menu)).requestFocus();
      await t.pump();
      await h.press(t, LogicalKeyboardKey.enter);
      expect(find.text('Remove filter: 7 days'), findsOneWidget);
      await h.press(t, LogicalKeyboardKey.arrowDown);
      await h.press(t, LogicalKeyboardKey.enter);
      expect(panel.state.active!.search!.request.modifiedWithinDays, isNull);
      expect(find.text('+2'), findsOneWidget);
    },
  );
}
