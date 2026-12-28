import 'dart:async';

import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panels_feature/src/dialogs/archive_password_dialog.dart';
import 'package:panels_feature/src/dialogs/extract_dialog.dart';

void main() {
  final en = lookupFerryxLocalizations(const Locale('en'));

  Future<void> host(WidgetTester tester, Widget dialog) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(AppPlatformStyle.macos),
        localizationsDelegates: FerryxLocalizations.localizationsDelegates,
        supportedLocales: FerryxSupportedLocales.locales,
        home: Scaffold(body: Center(child: dialog)),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Opens the dialog through [showExtractDialog] and answers its result
  /// once it closes.
  Future<Future<ExtractChoice?>> open(
    WidgetTester tester, {
    required List<ExtractSource> archives,
    Future<List<String>> Function(String text)? complete,
    Future<FerryxException?> Function(String, String)? check,
    int? members,
  }) async {
    late Future<ExtractChoice?> result;
    await host(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => result = showExtractDialog(
            context,
            archives: archives,
            defaultDestination: '/dest',
            complete: complete ?? (_) async => const [],
            checkPassword: check ?? (_, _) async => null,
            members: members,
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  AppCheckbox checkbox(WidgetTester tester) =>
      tester.widget<AppCheckbox>(find.byType(AppCheckbox));

  testWidgets('one archive of one item goes straight into the destination', (
    tester,
  ) async {
    final result = await open(
      tester,
      archives: [
        ExtractSource(
          name: 'site.tar.gz',
          path: '/a/site.tar.gz',
          info: Future.value(
            const ArchiveInfo(format: 'tar.gz', topLevelCount: 1),
          ),
        ),
      ],
    );
    expect(find.text(en.archiveExtractOneTitle('site.tar.gz')), findsOneWidget);
    expect(find.text(en.archiveIntoFolder('site')), findsOneWidget);
    expect(checkbox(tester).value, isFalse);
    expect(find.text(en.archivePasswordLabel), findsNothing);
    await tester.tap(find.text(en.archiveExtractAction));
    await tester.pumpAndSettle();
    final choice = await result;
    expect(choice?.destination, '/dest');
    expect(choice?.intoFolders, isFalse);
    expect(choice?.password, isNull);
  });

  testWidgets('an archive of many items wants a folder; the user decides', (
    tester,
  ) async {
    final info = Completer<ArchiveInfo?>();
    final result = await open(
      tester,
      archives: [
        ExtractSource(name: 'a.zip', path: '/a.zip', info: info.future),
        ExtractSource(
          name: 'b.zip',
          path: '/b.zip',
          info: Future.value(
            const ArchiveInfo(format: 'zip', topLevelCount: 1),
          ),
        ),
      ],
    );
    expect(find.text(en.archiveExtractManyTitle(2)), findsOneWidget);
    info.complete(const ArchiveInfo(format: 'zip', topLevelCount: 3));
    await tester.pumpAndSettle();
    expect(checkbox(tester).value, isTrue);
    await tester.tap(find.text(en.archiveIntoFolders));
    await tester.pump();
    expect(checkbox(tester).value, isFalse);
    // Return submits from the field.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect((await result)?.intoFolders, isFalse);
  });

  testWidgets('a wrong password is said in the dialog, a right one closes it', (
    tester,
  ) async {
    final tried = <String>[];
    final result = await open(
      tester,
      archives: [
        ExtractSource(
          name: 'locked.7z',
          path: '/locked.7z',
          info: Future.value(
            const ArchiveInfo(format: '7z', topLevelCount: 2, encrypted: true),
          ),
        ),
      ],
      check: (archive, password) async {
        tried.add(password);
        return password == 'right'
            ? null
            : const FerryxException(FerryxErrorKind.wrongPassword, 'no');
      },
    );
    final field = find.widgetWithText(AppTextField, '').last;
    expect(find.text(en.archivePasswordLabel), findsOneWidget);
    await tester.enterText(field, 'wrong');
    await tester.tap(find.text(en.archiveExtractAction));
    await tester.pumpAndSettle();
    expect(find.text(en.archiveWrongPasswordFor('locked.7z')), findsOneWidget);
    expect(find.byType(ExtractDialog), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'right');
    await tester.tap(find.text(en.archiveExtractAction));
    await tester.pumpAndSettle();
    expect(tried, ['wrong', 'right']);
    final choice = await result;
    expect(choice?.password, 'right');
    expect(choice?.intoFolders, isTrue);
  });

  testWidgets('members of an archive have no folder option', (tester) async {
    await open(
      tester,
      archives: [ExtractSource(name: 'a.zip', path: '/a.zip')],
      members: 3,
    );
    expect(find.text(en.archiveExtractMembersTitle(3)), findsOneWidget);
    expect(find.byType(AppCheckbox), findsNothing);
  });

  group('destination completion', () {
    const sources = [ExtractSource(name: 'a.zip', path: '/a.zip')];
    const paths = ['/data/My work/', '/data/My photos/'];
    final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
    final field = find.byType(EditableText).first;
    EditableText entry(WidgetTester tester) =>
        tester.widget<EditableText>(field);
    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('Tab previews only the suffix, then moves on', (tester) async {
      final asked = <String>[];
      await open(
        tester,
        archives: sources,
        complete: (text) async {
          asked.add(text);
          return paths;
        },
      );
      const prefix = '/data/My ';
      await tester.enterText(field, prefix);
      await press(tester, LogicalKeyboardKey.tab);
      final controller = entry(tester).controller;
      expect(controller.text, paths.first);
      expect(controller.selection.textInside(controller.text), 'work/');
      expect(find.text('My work'), findsOneWidget);
      expect(find.text('My photos'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.tab);
      expect(controller.text, paths.last);
      expect(controller.selection.textInside(controller.text), 'photos/');
      await press(tester, LogicalKeyboardKey.tab);
      expect(entry(tester).focusNode.hasFocus, isFalse);
      expect(find.byType(AppMenuPanel), findsNothing);
      expect(asked, [prefix]);
    }, variant: mac);

    testWidgets(
      'arrows reuse the listing and Return chooses without extracting',
      (tester) async {
        var calls = 0;
        final result = await open(
          tester,
          archives: sources,
          complete: (_) async {
            calls++;
            return List.generate(10000, (i) => '/data/Folder $i/');
          },
        );
        await tester.enterText(field, '/data/');
        await press(tester, LogicalKeyboardKey.tab);
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(find.byType(AppMenuItem), findsNWidgets(4));
        expect(find.text('Folder 9999'), findsOneWidget);
        await press(tester, LogicalKeyboardKey.arrowDown);
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(entry(tester).controller.text, '/data/Folder 1/');
        await press(tester, LogicalKeyboardKey.enter);
        expect(find.byType(AppMenuPanel), findsNothing);
        expect(entry(tester).focusNode.hasFocus, isTrue);
        expect(entry(tester).controller.selection.isCollapsed, isTrue);
        expect(calls, 1);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect((await result)?.destination, '/data/Folder 1/');
      },
      variant: mac,
    );

    testWidgets('Escape restores the exact input, then cancels the dialog', (
      tester,
    ) async {
      final result = await open(
        tester,
        archives: sources,
        complete: (_) async => paths,
      );
      await tester.enterText(field, '/data/my');
      final controller = entry(tester).controller;
      controller.selection = const TextSelection(
        baseOffset: 6,
        extentOffset: 8,
      );
      final original = controller.value;
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(AppMenuPanel), findsNothing);
      expect(entry(tester).focusNode.hasFocus, isTrue);
      expect(controller.value, original);
      await press(tester, LogicalKeyboardKey.escape);
      expect(await result, isNull);
    }, variant: mac);

    testWidgets('clicking a suggestion accepts it and keeps the field active', (
      tester,
    ) async {
      await open(tester, archives: sources, complete: (_) async => paths);
      await tester.enterText(field, '/data/');
      await press(tester, LogicalKeyboardKey.tab);
      await tester.tap(find.text('My photos'));
      await tester.pumpAndSettle();
      expect(find.byType(AppMenuPanel), findsNothing);
      expect(entry(tester).focusNode.hasFocus, isTrue);
      expect(entry(tester).controller.text, paths.last);
      expect(entry(tester).controller.selection.isCollapsed, isTrue);
    }, variant: mac);

    testWidgets('an empty result moves focus without changing the text', (
      tester,
    ) async {
      await open(tester, archives: sources);
      await press(tester, LogicalKeyboardKey.tab);
      expect(entry(tester).focusNode.hasFocus, isFalse);
      expect(entry(tester).controller.text, '/dest');
      expect(find.byType(AppMenuPanel), findsNothing);
    }, variant: mac);

    testWidgets(
      'a late result cannot replace edits, even after retyping the same prefix',
      (tester) async {
        final first = Completer<List<String>>();
        final second = Completer<List<String>>();
        var calls = 0;
        await open(
          tester,
          archives: sources,
          complete: (_) => calls++ == 0 ? first.future : second.future,
        );
        await tester.enterText(field, '/data/');
        await press(tester, LogicalKeyboardKey.tab);
        await press(tester, LogicalKeyboardKey.tab);
        expect(calls, 1);
        await tester.enterText(field, '/data/x');
        await tester.enterText(field, '/data/');
        await press(tester, LogicalKeyboardKey.tab);
        expect(calls, 2);
        second.complete(paths);
        await tester.pumpAndSettle();
        first.complete(['/data/old/']);
        await tester.pumpAndSettle();
        expect(entry(tester).controller.text, paths.first);
        await tester.enterText(field, '/data/My projects');
        await tester.pumpAndSettle();
        expect(entry(tester).controller.text, '/data/My projects');
        expect(find.byType(AppMenuPanel), findsNothing);
      },
      variant: mac,
    );

    testWidgets('a late result is ignored after focus left and returned', (
      tester,
    ) async {
      final pending = Completer<List<String>>();
      await open(tester, archives: sources, complete: (_) => pending.future);
      await tester.enterText(field, '/data/');
      await press(tester, LogicalKeyboardKey.tab);
      final focus = entry(tester).focusNode;
      focus.nextFocus();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
      focus.requestFocus();
      await tester.pumpAndSettle();
      pending.complete(paths);
      await tester.pumpAndSettle();
      expect(entry(tester).controller.text, '/data/');
      expect(find.byType(AppMenuPanel), findsNothing);
    }, variant: mac);
  });

  test('completions are the folders under the one typed into', () async {
    Future<List<String>> peek(String folder) async => switch (folder) {
      '/home/me/' => ['Documents', 'Downloads', 'Music'],
      '/work' => ['src', 'Docs'],
      _ => const [],
    };
    expect(
      await completeFolderPath(
        '~/Do',
        home: '/home/me',
        base: '/work',
        peek: peek,
      ),
      ['~/Documents/', '~/Downloads/'],
    );
    expect(
      await completeFolderPath(
        'd',
        home: '/home/me',
        base: '/work',
        peek: peek,
      ),
      ['Docs/'],
    );
    expect(
      await completeFolderPath(
        '~',
        home: '/home/me',
        base: '/work',
        peek: peek,
      ),
      ['~/'],
    );
  });

  test('an archive is named without its archive extensions', () {
    expect(archiveStem('site.tar.gz'), 'site');
    expect(archiveStem('photos.zip'), 'photos');
    expect(archiveStem('log.txt.gz'), 'log.txt');
    expect(archiveStem('README'), 'README');
  });

  testWidgets('the password dialog stays until a password opens the archive', (
    tester,
  ) async {
    late Future<bool> result;
    await host(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => result = showArchivePasswordDialog(
            context,
            name: 'hidden.7z',
            submit: (password) async => password == 'pw'
                ? null
                : const FerryxException(FerryxErrorKind.wrongPassword, ''),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(en.archivePasswordTitle('hidden.7z')), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'nope');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text(en.archiveWrongPasswordFor('hidden.7z')), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'pw');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });

  testWidgets('the password field keeps the keys while a password is tried '
      'and after a wrong one, so typing again goes into it', (tester) async {
    final tries = <Completer<FerryxException?>>[];
    await host(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showArchivePasswordDialog(
            context,
            name: 'hidden.7z',
            submit: (password) {
              tries.add(Completer());
              return tries.last.future;
            },
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    EditableTextState field() =>
        tester.state<EditableTextState>(find.byType(EditableText));
    expect(field().widget.focusNode.hasPrimaryFocus, isTrue);
    await tester.enterText(find.byType(EditableText), 'nope');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(tries, hasLength(1));
    // Tried: read-only meanwhile, but the focus stays.
    expect(field().widget.readOnly, isTrue);
    expect(field().widget.focusNode.hasPrimaryFocus, isTrue);
    tries.last.complete(
      const FerryxException(FerryxErrorKind.wrongPassword, ''),
    );
    await tester.pumpAndSettle();
    expect(find.text(en.archiveWrongPasswordFor('hidden.7z')), findsOneWidget);
    expect(field().widget.focusNode.hasPrimaryFocus, isTrue);
    expect(field().widget.readOnly, isFalse);
    // What was typed is selected, for typing over.
    expect(
      field().textEditingValue.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );
  });
}
