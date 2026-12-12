import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panels_feature/panels_feature.dart';
import 'package:panels_feature/src/panel/panel_header.dart';
import 'package:panels_feature/src/panel/recent_entries_legend.dart';

import 'support/workspace_harness.dart';

void main() {
  setUpAll(WorkspaceHarness.registerFallbacks);
  for (final locale in [const Locale('en'), const Locale('ru')]) {
    for (final size in [const Size(900, 600), const Size(1280, 800)]) {
      testWidgets(
        'same folder names, cursor and copy dialog at $size in $locale',
        (tester) async {
          final h = WorkspaceHarness();
          await h.setUp();
          addTearDown(h.tearDown);
          final l10n = lookupFerryxLocalizations(locale);
          const path = '/home/Документы/Reports/December';
          const other = '/home/Архив/Reports/December';
          h.addFolder(path, ['draft.txt', 'draft.txt ']);
          h.addFolder(other);
          await h.pump(
            tester,
            left: path,
            right: other,
            size: size,
            locale: locale,
            textScale: size.width == 900 ? 1.3 : 1,
            decor: const WindowDecor(leadingInset: 76),
          );
          final sort = l10n.panelSortSummary(
            l10n.sortFieldLabel(SortField.name),
            l10n.sortAscending,
          );
          expect(
            find.descendant(
              of: find.byType(PanelHeader),
              matching: find.byWidgetPredicate(
                (w) => w is AppTooltip && w.message == sort,
              ),
            ),
            findsNWidgets(2),
          );
          final panel = tester
              .element(find.byType(PanelView).first)
              .read<PanelCubit>();
          expect(PanelLayout.defaults[2].columns, [
            ListColumn.name,
            ListColumn.size,
            ListColumn.modified,
          ]);
          expect(find.byType(RecentEntriesLegend), findsNothing);
          expect(
            find.descendant(
              of: find.byType(Breadcrumbs),
              matching: find.text('Документы'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byType(Breadcrumbs),
              matching: find.text('Архив'),
            ),
            findsOneWidget,
          );
          panel.moveCursorTo(panel.state.active!.firstItemIndex);
          await h.settle(tester);
          final cursor = find.byWidgetPredicate(
            (w) =>
                w is Semantics &&
                w.properties.focused == true &&
                w.properties.selected != null,
          );
          expect(tester.widget<Semantics>(cursor).properties.selected, isFalse);
          await h.press(tester, LogicalKeyboardKey.f5);
          expect(
            find.byWidgetPredicate(
              (w) =>
                  w is AppMiddleEllipsis && w.text == l10n.transferSource(path),
            ),
            findsOneWidget,
          );
          final destination = find.byType(EditableText);
          expect(
            tester.widget<EditableText>(destination).controller.text,
            other,
          );
          await tester.enterText(destination, '$other ');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(h.started.single.destination, '$other ');
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
