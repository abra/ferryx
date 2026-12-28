import 'dart:async';

import 'package:domain_models/domain_models.dart';
import 'package:file_repository/file_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:monitoring/monitoring.dart';
import 'package:operations_service/operations_service.dart';
import 'package:panels_feature/panels_feature.dart';
import 'package:panels_feature/src/panel/panel_search_state.dart';
import 'package:preferences_service/preferences_service.dart';

class _Files extends Mock implements FileRepository {}

class _Operations extends Mock implements OperationsService {}

class _Find extends Mock implements FindService {}

void main() {
  const request = FindRequest(
    root: '/root',
    name: '*.txt',
    modifiedWithinDays: 7,
  );
  late _Files files;
  late _Find find;
  late PanelCubit panel;
  late PreferencesService preferences;
  late StreamController<FindUpdate> updates;
  var nextId = 0;

  setUpAll(() {
    registerFallbackValue(request);
    registerFallbackValue(const SortOptions());
    registerFallbackValue(const ListingOptions());
    registerFallbackValue(const Location.native('/'));
    registerFallbackValue(<FindHit>[]);
  });
  setUp(() async {
    files = _Files();
    find = _Find();
    updates = StreamController.broadcast();
    nextId = 0;
    final operations = _Operations();
    preferences = await PreferencesService.create(
      storage: InMemoryPreferencesStorage(),
    );
    when(() => files.directoryChanges).thenAnswer((_) => const Stream.empty());
    when(() => files.closeListing(any())).thenAnswer((_) async {});
    when(() => operations.progress).thenAnswer((_) => const Stream.empty());
    when(() => find.updates).thenAnswer((_) => updates.stream);
    when(() => find.start(any())).thenAnswer((_) async => ++nextId);
    when(() => find.cancel(any())).thenAnswer((_) async {});
    when(() => find.order(any(), any())).thenAnswer(
      (call) async =>
          List.generate((call.positionalArguments[0] as List).length, (i) => i),
    );
    panel = PanelCubit(
      side: PanelSide.left,
      files: files,
      find: find,
      operations: operations,
      preferences: preferences,
      logger: Logger(),
    );
  });
  tearDown(() async {
    await panel.close();
    await preferences.dispose();
    await updates.close();
  });

  Future<void> settle() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'a startup snapshot keeps the search waiting behind a folder load',
    () async {
      const home = Location.native('/root');
      final folder = Completer<Listing>();
      when(() => files.openListing(any(), home, any()))
          .thenAnswer((_) => folder.future);

      final starting = panel.start(
        const SavedPanel(
          tabs: [
            SavedTab(location: home),
            SavedTab(location: home, search: request, searchLabel: 'Notes'),
          ],
        ),
        home,
      );
      final immediate = panel.saved();
      folder.complete(
        const Listing(location: home, entries: [], watched: false),
      );
      await starting;

      expect(immediate.tabs.last.search?.name, '*.txt');
      expect(immediate.tabs.last.searchLabel, 'Notes');
    },
  );

  test(
    'a failed folder navigation keeps search results and the live task',
    () async {
      await panel.newSearchTab(request, label: 'Notes');
      updates.add(
        FindUpdate(
          findId: 1,
          hits: [FindHit(path: '/root/one.txt', isDir: false, size: 1)],
        ),
      );
      await settle();
      final before = panel.state.active!;
      const target = Location.native('/root/missing');
      when(() => files.openListing(any(), target, any())).thenThrow(
        const FerryxException(FerryxErrorKind.notFound, '/root/missing'),
      );
      await panel.open(target);
      expect(panel.state.active!.search, before.search);
      expect(panel.state.active!.rows, before.rows);
      expect(panel.state.active!.failedLocation, target);
      verifyNever(() => find.cancel(1));
      updates.add(
        FindUpdate(
          findId: 1,
          hits: [FindHit(path: '/root/two.txt', isDir: false, size: 1)],
        ),
      );
      await settle();
      expect(
        panel.state.active!.rows.map((row) => row.name),
        containsAll(['one.txt', 'two.txt']),
      );
    },
  );

  FindHit hit(String path) => FindHit(path: path, isDir: false, size: 12);

  test(
    'removing a filter restarts only its tab and rejects stale menu actions',
    () async {
      await panel.newSearchTab(request, label: 'Notes');
      await panel.newSearchTab(request, label: 'Notes');
      final before = panel.state.active!;
      final generation = before.search!.generation;
      panel.showTab(0);
      await panel.removeSearchFilter(generation, PanelSearchFilter.modified);
      expect(nextId, 2);
      panel.showTab(1);
      updates.add(FindUpdate(findId: 2, hits: [hit('/root/old.txt')]));
      await settle();
      expect(panel.state.active!.rows.single.name, 'old.txt');

      await panel.removeSearchFilter(generation, PanelSearchFilter.modified);
      verify(() => find.cancel(2)).called(1);
      verifyNever(() => find.cancel(1));
      expect(panel.state.tabs, hasLength(2));
      expect(panel.state.active!.id, before.id);
      expect(panel.state.active!.rows, isEmpty);
      expect(panel.saved().tabs.first.searchLabel, 'Notes');
      expect(panel.saved().tabs.first.search, request);
      expect(panel.saved().tabs.last.searchLabel, isNull);
      expect(
        panel.saved().tabs.last.search,
        const FindRequest(root: '/root', name: '*.txt'),
      );
      updates
        ..add(FindUpdate(findId: 2, hits: [hit('/root/late.txt')], done: true))
        ..add(FindUpdate(findId: 3, hits: [hit('/root/new.txt')], done: true));
      await settle();
      expect(panel.state.active!.rows.single.name, 'new.txt');
    },
  );

  test('slow cancellation cannot replace a subsequent filter edit', () async {
    const filters = FindRequest(
      root: '/root',
      name: '*.txt',
      modifiedWithinDays: 7,
      content: ContentQuery(text: 'private'),
      includeFolders: false,
      includeHidden: true,
    );
    final cancel = Completer<void>();
    when(() => find.cancel(1)).thenAnswer((_) => cancel.future);
    await panel.newSearchTab(filters);
    final generation = panel.state.active!.search!.generation;
    final first = panel.removeSearchFilter(
      generation,
      PanelSearchFilter.modified,
    );
    await settle();
    final current = panel.state.active!.search!;
    expect(current.filters, [
      PanelSearchFilter.content,
      PanelSearchFilter.hidden,
    ]);
    await panel.removeSearchFilter(generation, PanelSearchFilter.hidden);
    expect(nextId, 2);
    await panel.removeSearchFilter(
      current.generation,
      PanelSearchFilter.content,
    );
    cancel.complete();
    await first;
    expect(nextId, 3);
    final latest = panel.state.active!.search!;
    expect(latest.filters, [
      PanelSearchFilter.filesOnly,
      PanelSearchFilter.hidden,
    ]);
    expect(
      latest.request,
      const FindRequest(
        root: '/root',
        name: '*.txt',
        includeFolders: false,
        includeHidden: true,
      ),
    );
  });

  test('results keep distinct relative paths, reject paths outside the root '
      'and retain ordinary file command locations', () async {
    await panel.newSearchTab(request, label: 'Notes');
    updates.add(
      FindUpdate(
        findId: 1,
        hits: [
          hit('/root/one/shared.txt'),
          hit('/root/two/shared.txt'),
          hit('/root/one/shared.txt'),
          hit('/outside/no.txt'),
        ],
      ),
    );
    updates.add(const FindUpdate(findId: 1, done: true, scanned: 10));
    await settle();
    final tab = panel.state.active!;
    expect(tab.rows.map((row) => row.key), [
      'one/shared.txt',
      'two/shared.txt',
    ]);
    expect(
      tab.locationOf(tab.rows[1]),
      const Location.native('/root/two/shared.txt'),
    );
    expect(tab.search!.running, isFalse);
    expect(tab.search!.label, 'Notes');
    final restored = SavedPanel.decode(panel.saved().encode())!;
    expect(restored.tabs.single.search, request);
    expect(restored.tabs.single.searchLabel, 'Notes');
    verifyNever(() => files.openListing(any(), any(), any()));
  });

  test('sorting a refreshing tab waits for its new results', () async {
    await panel.newSearchTab(request);
    updates.add(
      FindUpdate(findId: 1, hits: [hit('/root/old.txt')], done: true),
    );
    await settle();
    await panel.refresh();
    await panel.sortReverse();
    final sort = panel.state.active!.sort;
    expect(sort.descending, isTrue);
    expect(panel.state.active!.rows.single.name, 'old.txt');
    updates.add(FindUpdate(findId: 2, hits: [hit('/root/new.txt')]));
    await settle();
    expect(panel.state.active!.rows.single.name, 'old.txt');
    verifyNever(() => find.order(any(), sort));
    updates.add(const FindUpdate(findId: 2, done: true));
    await settle();
    expect(panel.state.active!.rows.single.name, 'new.txt');
    verify(() => find.order(any(), sort)).called(1);
  });

  test('an immediate sort survives restarting the query', () async {
    await panel.newSearchTab(request);
    updates.add(
      FindUpdate(findId: 1, hits: [hit('/root/old.txt')], done: true),
    );
    await settle();
    final refreshing = panel.refresh();
    await panel.sortReverse();
    await refreshing;
    expect(panel.state.active!.sort.descending, isTrue);
    expect(panel.state.active!.rows.single.name, 'old.txt');
  });

  test('flat view leaves running and finished search tabs intact', () async {
    await panel.newSearchTab(request);
    await panel.toggleFlatView();
    expect(panel.state.active!.search!.running, isTrue);
    updates.add(
      FindUpdate(findId: 1, hits: [hit('/root/one.txt')], done: true),
    );
    await settle();
    await panel.toggleFlatView();
    final tab = panel.state.active!;
    expect(tab.isFlat, isFalse);
    expect(tab.search!.running, isFalse);
    expect(tab.rows.single.name, 'one.txt');
    verifyNever(() => files.openFlatListing(any(), any(), any()));
  });

  test(
    'refresh keeps the shown results until the replacement query completes',
    () async {
      await panel.newSearchTab(request);
      updates.add(FindUpdate(findId: 1, hits: [hit('/root/old.txt')]));
      updates.add(const FindUpdate(findId: 1, done: true));
      await settle();
      await panel.refresh();
      expect(panel.state.active!.rows.single.name, 'old.txt');
      updates.add(FindUpdate(findId: 2, hits: [hit('/root/new.txt')]));
      await settle();
      expect(panel.state.active!.rows.single.name, 'old.txt');
      updates.add(const FindUpdate(findId: 2, done: true));
      await settle();
      expect(panel.state.active!.rows.single.name, 'new.txt');
    },
  );

  test(
    'closing a search tab cancels only its task and drops late events',
    () async {
      await panel.newSearchTab(request);
      await panel.newSearchTab(request);
      await panel.closeTab();
      verify(() => find.cancel(2)).called(1);
      updates.add(FindUpdate(findId: 2, hits: [hit('/root/late.txt')]));
      await settle();
      expect(panel.state.tabs.length, 1);
      expect(panel.state.active!.rows, isEmpty);
      verifyNever(() => find.cancel(1));
    },
  );

  test(
    'search cap stops native work and exposes that results are incomplete',
    () async {
      await panel.newSearchTab(request);
      updates.add(
        FindUpdate(
          findId: 1,
          hits: List.generate(10001, (i) => hit('/root/$i.txt')),
        ),
      );
      await settle();
      expect(panel.state.active!.rows.length, 10000);
      expect(panel.state.active!.search!.capped, isTrue);
      expect(panel.state.active!.search!.running, isFalse);
      verify(() => find.cancel(1)).called(1);
    },
  );

  test(
    'progress, repeated hits and new batches keep rows and manual scroll',
    () async {
      await panel.newSearchTab(request);
      final first = hit('/root/a/x.txt');
      updates.add(FindUpdate(findId: 1, hits: [first]));
      await settle();
      final before = panel.state.active!;
      panel.toggleSelectionAt(0);
      updates.add(const FindUpdate(findId: 1, scanned: 200));
      updates.add(FindUpdate(findId: 1, hits: [first], scanned: 300));
      await settle();
      expect(panel.state.active!.rows, same(before.rows));
      expect(panel.state.active!.search!.scanned, 300);
      updates.add(FindUpdate(findId: 1, hits: [hit('/root/b/x.txt')]));
      await settle();
      final after = panel.state.active!;
      expect(after.scrollRequest, before.scrollRequest);
      expect(after.rows.first, same(before.rows.first));
      expect(after.selected, {'a/x.txt'});
      expect(before.rows, hasLength(1));
      when(() => find.order(any(), any())).thenAnswer((_) async => [1, 0]);
      updates.add(const FindUpdate(findId: 1, done: true));
      await settle();
      final sorted = panel.state.active!;
      expect(sorted.rows.last, same(before.rows.first));
      expect(sorted.cursor, 1);
      expect(sorted.selected, after.selected);
    },
  );

  test(
    'finishing without moving the cursor leaves manual scrolling alone',
    () async {
      await panel.newSearchTab(request);
      updates.add(FindUpdate(findId: 1, hits: [hit('/root/a.txt')]));
      await settle();
      final before = panel.state.active!;
      when(() => find.order(any(), any())).thenAnswer((_) async => [0]);
      updates.add(const FindUpdate(findId: 1, done: true));
      await settle();
      expect(panel.state.active!.scrollRequest, before.scrollRequest);
    },
  );

  test('an old sort cannot replace results from a newer query', () async {
    final sorting = Completer<List<int>>();
    when(() => find.order(any(), any())).thenAnswer((_) => sorting.future);
    await panel.newSearchTab(request);
    updates.add(FindUpdate(findId: 1, hits: [hit('/root/old.txt')]));
    updates.add(const FindUpdate(findId: 1, done: true));
    await settle();
    await panel.refresh();
    when(() => find.order(any(), any())).thenAnswer((_) async => [0]);
    updates.add(FindUpdate(findId: 2, hits: [hit('/root/new.txt')]));
    updates.add(const FindUpdate(findId: 2, done: true));
    await settle();
    sorting.complete([0]);
    await settle();
    expect(panel.state.active!.rows.single.name, 'new.txt');
  });
}
