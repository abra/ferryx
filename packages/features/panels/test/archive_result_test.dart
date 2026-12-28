import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:panels_feature/panels_feature.dart';

import 'support/workspace_harness.dart';

const _path = '/archives/docs (2).zip';

OperationProgress _report({
  int id = 1,
  OpKind kind = OpKind.compress,
  OpState state = OpState.done,
  String? path = _path,
  List<OperationError> errors = const [],
}) => OperationProgress(
  id: id,
  kind: kind,
  state: state,
  destination: '/archives',
  sources: const ['/home/docs/a.txt', '/home/docs/b.txt'],
  resultPath: path,
  bytesTotal: 100,
  errors: errors,
);

void main() {
  setUpAll(WorkspaceHarness.registerFallbacks);
  late WorkspaceHarness h;
  final en = lookupFerryxLocalizations(const Locale('en'));
  final show = find.text(en.opShowInPanel);

  setUp(() async {
    h = WorkspaceHarness();
    await h.setUp();
    h.addFolder('/archives', ['docs.zip', 'docs (2).zip']);
  });
  tearDown(() => h.tearDown());

  PanelCubit left(WidgetTester tester) =>
      tester.element(find.byType(PanelView).first).read<PanelCubit>();

  testWidgets('only an explicit action reveals the actual archive name', (
    tester,
  ) async {
    await h.pump(tester);
    final panel = left(tester);
    h.progress.add(_report(state: OpState.running));
    await tester.pumpAndSettle();
    expect(show, findsNothing);
    await panel.open(const Location.native('/home/projects'));
    await tester.pumpAndSettle();
    final before = panel.state.active;
    final focus = FocusManager.instance.primaryFocus;
    h.progress.add(_report());
    await tester.pumpAndSettle();
    expect(find.text(en.opArchiveReady), findsOneWidget);
    expect(find.text('docs (2).zip'), findsOneWidget);
    expect(panel.state.active, before);
    expect(FocusManager.instance.primaryFocus, focus);
    verifyNever(() => h.files.stat(_path));
    await tester.tap(show);
    await tester.pumpAndSettle();
    verify(() => h.files.stat(_path)).called(1);
    expect(panel.state.active!.focused?.path, _path);
  });

  testWidgets('missing result leaves the panel intact and reports the error', (
    tester,
  ) async {
    await h.pump(tester);
    final before = left(tester).state.active;
    h.progress.add(_report());
    await tester.pumpAndSettle();
    h.folders['/archives']!.removeWhere((entry) => entry.path == _path);
    await tester.tap(show);
    await tester.pumpAndSettle();
    expect(left(tester).state.active, before);
    expect(
      find.text(
        en.errorMessage(const FerryxException(FerryxErrorKind.notFound, _path)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('navigation during the availability check wins', (tester) async {
    await h.pump(tester);
    final check = Completer<FileEntry>();
    when(() => h.files.stat(_path)).thenAnswer((_) => check.future);
    h.progress.add(_report());
    await tester.pumpAndSettle();
    await tester.tap(show);
    await tester.pump();
    final panel = left(tester);
    await panel.open(const Location.native('/home/projects'));
    check.complete(h.file('/archives', 'docs (2).zip'));
    await tester.pumpAndSettle();
    expect(panel.state.active!.location.path, '/home/projects');
  });

  testWidgets('incomplete, ambiguous and non-local results have no action', (
    tester,
  ) async {
    await h.pump(tester);
    for (final report in [
      _report(state: OpState.failed),
      _report(state: OpState.doneWithErrors),
      _report(state: OpState.cancelled),
      _report(
        errors: const [OperationError(path: _path, message: 'failed')],
      ),
      _report(kind: OpKind.copy),
      _report(kind: OpKind.extract),
      _report(path: null),
      _report(path: 'docs.zip'),
      _report(path: 'sftp://host/docs.zip'),
    ]) {
      h.progress.add(report);
      await tester.pumpAndSettle();
      expect(show, findsNothing);
    }
    verifyNever(() => h.files.stat(_path));
  });

  testWidgets('hover and keyboard focus each keep the action available', (
    tester,
  ) async {
    await h.pump(tester);
    h.progress.add(_report(state: OpState.running));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.byType(AppProgressBar)),
    );
    addTearDown(mouse.removePointer);
    await tester.pump();
    // The pointer stays put through completion and the next card's arrival.
    h.progress.add(_report());
    await tester.pumpAndSettle();
    h.progress.add(_report(id: 2));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    verify(() => h.operations.forget(2)).called(1);
    expect(show, findsOneWidget);
    final focus = Focus.of(tester.element(show));
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(seconds: 4));
    verifyNever(() => h.operations.forget(1));
    focus.unfocus();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(show, findsNothing);
    verify(() => h.operations.forget(1)).called(1);
  });

  testWidgets('a long name and larger Russian text fit the result card', (
    tester,
  ) async {
    const locale = Locale('ru');
    await h.pump(
      tester,
      locale: locale,
      size: const Size(900, 600),
      brightness: Brightness.dark,
      textScale: 1.6,
    );
    h.progress.add(_report(path: '/archives/${'document' * 15}.zip'));
    await tester.pumpAndSettle();
    final ru = lookupFerryxLocalizations(locale);
    expect(find.text(ru.opShowInPanel).hitTestable(), findsOneWidget);
    expect(find.textContaining('.zip'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('activating from the full list also closes its dialog', (
    tester,
  ) async {
    await h.pump(tester);
    for (var id = 1; id <= 4; id++) {
      h.progress.add(_report(id: id, state: OpState.running));
    }
    h.progress.add(_report(id: 5));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(en.opsAll(5)));
    await tester.tap(find.text(en.opsAll(5)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AppDialog), matching: show),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppDialog), findsNothing);
    expect(left(tester).state.active!.focused?.path, _path);
  });
}
