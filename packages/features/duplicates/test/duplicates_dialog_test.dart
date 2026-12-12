import 'dart:async';

import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:duplicates_feature/duplicates_feature.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:operations_service/operations_service.dart';
import 'package:shortcuts/shortcuts.dart';

class _Service extends Mock implements DuplicatesService {}

class _Operations extends Mock implements OperationsService {}

void main() {
  late _Service service;
  late StreamController<OperationProgress> progress;
  late _Operations operations;
  late StreamController<DuplicatesUpdate> updates;
  final en = lookupFerryxLocalizations(const Locale('en'));

  setUpAll(() {
    registerFallbackValue(const DuplicatesRequest(roots: []));
    registerFallbackValue(
      const OperationRequest(kind: OpKind.trash, sources: []),
    );
  });

  setUp(() {
    service = _Service();
    progress = StreamController<OperationProgress>.broadcast();
    addTearDown(progress.close);
    operations = _Operations();
    updates = StreamController<DuplicatesUpdate>.broadcast();
    when(() => service.updates).thenAnswer((_) => updates.stream);
    when(() => service.start(any())).thenAnswer((_) async => 1);
    when(() => service.cancel(any())).thenAnswer((_) async {});
    when(() => service.unchanged(any())).thenAnswer((_) async => true);
    when(() => operations.current).thenReturn({});
    when(() => operations.progress).thenAnswer((_) => progress.stream);
    when(() => operations.start(any())).thenAnswer((_) async => 77);
  });

  tearDown(() => updates.close());

  Future<DuplicatesCubit> pump(
    WidgetTester tester, {
    ShortcutMap? shortcutMap,
  }) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cubit = DuplicatesCubit(service: service);
    addTearDown(cubit.close);
    const platform = TargetPlatform.macOS;
    final map = shortcutMap ?? ShortcutMap.defaults(platform);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(AppPlatformStyle.macos),
        localizationsDelegates: FerryxSupportedLocales.delegates,
        supportedLocales: FerryxSupportedLocales.locales,
        home: CommandShortcuts(
          shortcuts: map.toShortcuts(
            platform,
            scopes: const {CommandScope.global},
          ),
          child: Scaffold(
            body: BlocProvider.value(
              value: cubit,
              child: DuplicatesDialog(
                root: '/home',
                other: '/backup',
                operations: operations,
                shortcutMap: map,
              ),
            ),
          ),
        ),
      ),
    );
    return cubit;
  }

  Future<void> search(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    updates.add(
      DuplicatesUpdate(
        taskId: 1,
        groups: [
          DuplicateGroup(
            size: 2048,
            files: [
              DuplicateFile(
                path: '/home/a.jpg',
                version: 'a',
                modified: DateTime(2026),
              ),
              DuplicateFile(
                path: '/home/b.jpg',
                version: 'b',
                modified: DateTime(2025),
              ),
            ],
          ),
        ],
        done: true,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Return searches the folder, the other one on request', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text(en.dupesStartHint), findsOneWidget);
    await tester.tap(find.text(en.dupesAlsoIn('/backup')));
    await tester.pump();
    await search(tester);
    final request =
        verify(() => service.start(captureAny())).captured.single
            as DuplicatesRequest;
    expect(request.roots, ['/home', '/backup']);
    expect(request.minSize, 1);
    expect(find.text('a.jpg'), findsOneWidget);
    expect(find.textContaining(en.dupesGroups(1)), findsOneWidget);
  });

  testWidgets('Space marks; Move to Trash asks, then trashes the marked', (
    tester,
  ) async {
    final cubit = await pump(tester);
    await search(tester);
    // ↓ to the heading, ↓ to the first file, Space marks it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AppKeyHints>(find.byType(AppKeyHints))
          .hints
          .map((hint) => hint.label),
      isNot(contains(en.dupesMark)),
      reason: 'Space cannot mark a group heading',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AppKeyHints>(find.byType(AppKeyHints))
          .hints
          .map((hint) => hint.label),
      contains(en.dupesMark),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(cubit.state.marked, {'/home/a.jpg'});
    expect(find.textContaining(en.dupesMarked(1)), findsOneWidget);

    await tester.tap(find.text(en.cmdMoveToTrash));
    await tester.pumpAndSettle();
    expect(find.text(en.dupesTrashTitle(1)), findsOneWidget);
    await tester.tap(find.text(en.cmdMoveToTrash).last);
    await tester.pumpAndSettle();
    final request =
        verify(() => operations.start(captureAny())).captured.single
            as OperationRequest;
    expect(request.kind, OpKind.trash);
    expect(request.sources, ['/home/a.jpg']);
    expect(request.sourceIdentities, ['a']);
    expect(cubit.state.groups, hasLength(1));
    expect(find.text(en.dupesTrashing), findsOneWidget);
    progress.add(
      const OperationProgress(id: 77, kind: OpKind.trash, state: OpState.done),
    );
    await tester.pumpAndSettle();
    // The group is down to one file: gone from the results.
    expect(cubit.state.groups, isEmpty);
  });

  for (final changed in [true, false]) {
    testWidgets('rescan on ${changed ? "changed copy" : "cancelled trash"}', (
      tester,
    ) async {
      final cubit = await pump(tester);
      await search(tester);
      cubit.toggleMarks([1]);
      await tester.pumpAndSettle();
      expect(cubit.state.marked, hasLength(1));
      when(() => service.unchanged(any())).thenAnswer((_) async => !changed);
      await tester.tap(find.text(en.cmdMoveToTrash));
      await tester.pumpAndSettle();
      await tester.tap(find.text(en.cmdMoveToTrash).last);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final checked =
          verify(() => service.unchanged(captureAny())).captured.single
              as List<DuplicateFile>;
      expect(checked, hasLength(2));
      if (changed) {
        verifyNever(() => operations.start(any()));
      } else {
        progress.add(
          const OperationProgress(
            id: 77,
            kind: OpKind.trash,
            state: OpState.cancelled,
          ),
        );
        await tester.pump();
      }
      await tester.pump();
      verify(() => service.start(any())).called(2);
    });
  }

  testWidgets('streamed groups keep the selected file when inserted ahead', (
    tester,
  ) async {
    final cubit = await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    updates.add(
      DuplicatesUpdate(
        taskId: 1,
        groups: [
          DuplicateGroup(
            size: 10,
            files: [
              DuplicateFile(path: '/home/selected'),
              DuplicateFile(path: '/home/other'),
            ],
          ),
        ],
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    updates.add(
      DuplicatesUpdate(
        taskId: 1,
        groups: [
          DuplicateGroup(
            size: 100,
            files: [
              DuplicateFile(path: '/home/new'),
              DuplicateFile(path: '/home/new2'),
            ],
          ),
        ],
        done: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(cubit.state.marked, {'/home/selected'});
  });

  testWidgets('streaming preserves the range anchor for subsequent extension', (
    tester,
  ) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    updates.add(
      DuplicatesUpdate(
        taskId: 1,
        groups: [
          DuplicateGroup(
            size: 10,
            files: [
              for (var i = 0; i < 4; i++) DuplicateFile(path: '/home/old$i'),
            ],
          ),
        ],
      ),
    );
    await tester.pump();
    final rows = tester.widget<AppRowList>(find.byType(AppRowList)).controller;
    rows.moveTo(1);
    rows.moveTo(2, extend: true);
    updates.add(
      DuplicatesUpdate(
        taskId: 1,
        groups: [
          DuplicateGroup(
            size: 100,
            files: [
              DuplicateFile(path: '/home/new1'),
              DuplicateFile(path: '/home/new2'),
            ],
          ),
        ],
        done: true,
      ),
    );
    await tester.pumpAndSettle();
    rows.moveTo(6, extend: true);
    expect(rows.selected, {4, 5, 6});
  });

  testWidgets('streaming remaps a large selection with one notification', (
    tester,
  ) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    updates.add(
      DuplicatesUpdate(
        taskId: 1,
        groups: [
          for (var i = 0; i < 100; i++)
            DuplicateGroup(
              size: 10,
              files: [
                DuplicateFile(path: '/home/$i-a'),
                DuplicateFile(path: '/home/$i-b'),
              ],
            ),
        ],
      ),
    );
    await tester.pump();
    final rows = tester.widget<AppRowList>(find.byType(AppRowList)).controller;
    rows.moveTo(1);
    rows.selectAll();
    var notifications = 0;
    void count() => notifications++;
    rows.addListener(count);
    updates.add(
      DuplicatesUpdate(
        taskId: 1,
        groups: [
          DuplicateGroup(
            size: 100,
            files: [
              DuplicateFile(path: '/home/new1'),
              DuplicateFile(path: '/home/new2'),
            ],
          ),
        ],
        done: true,
      ),
    );
    await tester.pumpAndSettle();
    rows.removeListener(count);
    expect(notifications, 1);
    expect(rows.lead, 4);
    expect(rows.selected, {for (var i = 3; i < 303; i++) i});
  });

  testWidgets('marking every copy warns before trashing', (tester) async {
    final cubit = await pump(tester);
    await search(tester);
    cubit.toggleMarks([1, 2]);
    // The state reaches the dialog, then its frame.
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.cmdMoveToTrash));
    await tester.pumpAndSettle();
    // The warning follows the message, on a line of its own.
    expect(find.textContaining(en.dupesTrashAllCopies(1)), findsOneWidget);
    // Destructive: Return cancels.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    verifyNever(() => operations.start(any()));
  });

  testWidgets(
    'visible Actions exposes row and selection operations without bindings',
    (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      var map = ShortcutMap.defaults(TargetPlatform.macOS);
      for (final command in [
        AppCommand.contextMenu,
        AppCommand.copyPaths,
        AppCommand.selectAll,
        AppCommand.deselectAll,
      ]) {
        map = map.rebind(command, []);
      }
      final cubit = await pump(tester, shortcutMap: map);
      final actions = find.widgetWithText(OutlinedButton, en.contextActions);
      expect(tester.widget<OutlinedButton>(actions).onPressed, isNull);
      await search(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.tap(actions);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AppMenuItem>(find.widgetWithText(AppMenuItem, en.dupesMark))
            .enabled,
        isFalse,
      );
      await tester.tap(find.widgetWithText(AppMenuItem, en.cmdSelectAll));
      await tester.pumpAndSettle();
      final rows = tester
          .widget<AppRowList>(find.byType(AppRowList))
          .controller;
      expect(rows.selected, {0, 1, 2});
      cubit.toggleMarks([1]);
      await tester.pumpAndSettle();
      await tester.tap(actions);
      await tester.pumpAndSettle();
      for (final label in [
        en.dupesMark,
        en.dupesReveal,
        en.dupesCopyPaths,
        en.cmdSelectAll,
        en.cmdDeselectAll,
      ]) {
        expect(find.widgetWithText(AppMenuItem, label), findsOneWidget);
      }
      expect(
        find.widgetWithText(AppMenuItem, en.dupesUnmark),
        findsNothing,
        reason: 'a mixed set will be marked, even when its first file was already marked',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(cubit.state.marked, {'/home/a.jpg'});
      expect(copied, isEmpty);
      await tester.tap(actions);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppMenuItem, en.dupesMark));
      await tester.pumpAndSettle();
      expect(cubit.state.marked, {'/home/a.jpg', '/home/b.jpg'});
      await tester.tap(actions);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppMenuItem, en.dupesCopyPaths));
      await tester.pumpAndSettle();
      expect(copied.single.split('\n'), ['/home/a.jpg', '/home/b.jpg']);
      await tester.tap(actions);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppMenuItem, en.cmdDeselectAll));
      await tester.pumpAndSettle();
      expect(rows.selected, isEmpty);
      expect(cubit.state.marked, {'/home/a.jpg', '/home/b.jpg'});
      verifyNever(() => operations.start(any()));
      expect(tester.takeException(), isNull);
    },
  );
}
