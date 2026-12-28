import 'dart:collection';

import 'package:component_library/component_library.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panels_feature/src/dialogs/simple_dialogs.dart';

class _TrackedPaths extends UnmodifiableListView<String> {
  _TrackedPaths(super.source);

  final accessed = <int>{};

  @override
  String operator [](int index) {
    accessed.add(index);
    return super[index];
  }
}

void main() {
  final en = lookupFerryxLocalizations(const Locale('en'));

  Future<Future<DeleteChoice?>> open(
    WidgetTester tester,
    List<String> paths, {
    AppPlatformStyle platform = AppPlatformStyle.macos,
    Locale locale = const Locale('en'),
    bool trashDefault = true,
  }) async {
    late Future<DeleteChoice?> result;
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: AppTheme.light(platform),
        localizationsDelegates: FerryxSupportedLocales.delegates,
        supportedLocales: FerryxSupportedLocales.locales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showDeleteDialog(
              context,
              paths: paths,
              trashDefault: trashDefault,
              trashAvailable: true,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('same names show both folders and the actions repeat the count', (
    tester,
  ) async {
    final result = await open(tester, const [
      '/home/docs/report.pdf',
      '/home/old/report.pdf',
    ]);
    expect(find.text('report.pdf'), findsNWidgets(2));
    expect(find.text('/home/docs'), findsOneWidget);
    expect(find.text('/home/old'), findsOneWidget);
    expect(
      find.text(en.deleteActionCount(en.deleteToTrash, '2')),
      findsOneWidget,
    );
    expect(
      find.text(en.deleteActionCount(en.deletePermanently, '2')),
      findsOneWidget,
    );
    expect(find.text(en.deleteShowMore(0)), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(await result, DeleteChoice.trash);
  });

  testWidgets('ten thousand paths expand lazily and Return remains safe', (
    tester,
  ) async {
    final paths = _TrackedPaths(
      List.generate(10000, (i) => '/home/docs/file-$i.txt'),
    );
    final result = await open(tester, paths, trashDefault: false);

    expect(paths.accessed, {0, 1, 2});
    expect(find.text('file-3.txt'), findsNothing);
    expect(find.text(en.deleteShowMore(paths.length - 3)), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('file-3.txt'), findsOneWidget);
    expect(paths.accessed, hasLength(lessThan(100)));
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(
      tester.widget<ListView>(find.byType(ListView)).controller!.offset,
      greaterThan(0),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(find.text('file-9999.txt'), findsOneWidget);
    expect(paths.accessed, hasLength(lessThan(100)));
    await tester.ensureVisible(find.text(en.deleteShowLess));
    await tester.tap(find.text(en.deleteShowLess));
    await tester.pumpAndSettle();
    expect(find.text('file-0.txt'), findsOneWidget);
    expect(find.text('file-3.txt'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  for (final platform in AppPlatformStyle.values) {
    testWidgets(
      '${platform.name} keeps long names out of the alert title in a low window',
      (tester) async {
        tester.view.physicalSize = const Size(800, 460);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final path = '/home/${'projects/' * 20}docs/${'Отчёт' * 48}.pdf';
        final result = await open(
          tester,
          [path],
          platform: platform,
          locale: const Locale('ru'),
        );
        expect(
          find.byWidgetPredicate((w) => w is AppTooltip && w.message == path),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(await result, isNull);
      },
    );
  }
}
