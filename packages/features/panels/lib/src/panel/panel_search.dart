part of 'panel_cubit.dart';

extension PanelSearchTabs on PanelCubit {
  static const maxHits = 10000;

  Future<void> newSearchTab(FindRequest request, {String? label}) async {
    if (_find == null || isClosed) return;
    final active = state.active;
    final tab = PanelTabState(
      id: _newTabId(),
      location: Location.native(request.root),
      sort: active?.sort ?? _p.defaultSort,
      layoutIndex: active?.layoutIndex ?? 2,
    );
    final index = (state.activeIndex + 1).clamp(0, state.tabs.length);
    final tabs = [...state.tabs]..insert(index, tab);
    _emitSearchState(state.copyWith(tabs: tabs, activeIndex: index));
    await _openSearch(index, request, label: label);
  }

  /// A menu can outlive the tab or the query that opened it. Editing a saved
  /// query detaches this tab from its label and leaves the saved search alone.
  Future<void> removeSearchFilter(
    int generation,
    PanelSearchFilter filter,
  ) async {
    final tab = state.active;
    final search = tab?.search;
    if (tab == null ||
        tab.loading ||
        search == null ||
        search.generation != generation ||
        !search.filters.contains(filter)) {
      return;
    }
    _stale.remove(tab.id);
    await _openSearch(state.activeIndex, search.without(filter));
  }

  Future<void> stopSearch() async {
    final tab = state.active;
    final search = tab?.search;
    if (tab == null || search == null || !search.running) return;
    await _searchTasks[tab.id]?.stop();
    final index = state.tabs.indexWhere((item) => item.id == tab.id);
    if (isClosed ||
        index < 0 ||
        state.tabs[index].search?.generation != search.generation) {
      return;
    }
    final current = state.tabs[index];
    _emitSearchState(
      state.withTab(
        index,
        current.copyWith(search: current.search!.copyWith(running: false)),
      ),
    );
    await _sortSearch(tab.id, search.generation, current.sort, finished: true);
  }

  Future<void> _stopSearch(String id) async {
    _searchSorts.remove(id);
    _searchHits.remove(id);
    await _searchTasks.remove(id)?.close();
  }

  Future<void> _openSearch(
    int index,
    FindRequest request, {
    String? label,
    bool refreshing = false,
  }) async {
    final service = _find;
    final tab = state.tabs.elementAtOrNull(index);
    if (service == null || tab == null || isClosed) return;
    // TaskSession invalidates the old run synchronously. Install its
    // replacement before awaiting cleanup so a slow cancel cannot overtake
    // a second edit or a stop.
    final stopping = _stopSearch(tab.id);
    final generation = ++_searchGeneration;
    final search = PanelSearchState(
      request: request,
      generation: generation,
      label: label,
    );
    _emitSearchState(
      state.withTab(
        index,
        tab.copyWith(
          location: Location.native(request.root),
          search: search,
          loading: false,
          clearError: true,
          clearFlat: true,
          listing: refreshing
              ? tab.listing
              : Listing(
                  location: Location.native(request.root),
                  entries: const [],
                  watched: false,
                ),
          rows: refreshing ? null : const [],
          cursor: refreshing ? null : -1,
          selected: refreshing ? null : const {},
          clearRenaming: true,
          clearRange: true,
          clearVisual: true,
        ),
      ),
    );
    final hits = <FindHit>[];
    final seen = <String>{};
    final entries = <FileEntry>[];
    _searchHits[tab.id] = (
      hits: hits,
      entries: entries,
      refreshing: refreshing,
    );
    var finished = false;
    final paths = localPaths(request.root);
    final root = paths.normalize(request.root);
    late final TaskSession<FindUpdate> task;
    task = TaskSession<FindUpdate>(
      updates: service.updates,
      idOf: (update) => update.findId,
      isDone: (update) => update.done,
      cancel: service.cancel,
      onCleanupError: (error, stack) =>
          logger.warn('search cleanup', error: error, stackTrace: stack),
      onError: (error, stack) {
        logger.warn('search tab', error: error, stackTrace: stack);
        final at = state.tabs.indexWhere((item) => item.id == tab.id);
        if (isClosed ||
            at < 0 ||
            state.tabs[at].search?.generation != generation) {
          return;
        }
        final current = state.tabs[at];
        _emitSearchState(
          state.withTab(
            at,
            current.copyWith(
              search: current.search!.copyWith(running: false),
              error: error is FerryxException
                  ? error
                  : FerryxException(FerryxErrorKind.io, error.toString()),
            ),
          ),
        );
      },
      onUpdate: (update) {
        if (finished || isClosed) return;
        final at = state.tabs.indexWhere((item) => item.id == tab.id);
        if (at < 0 || state.tabs[at].search?.generation != generation) return;
        final current = state.tabs[at];
        var capped = current.search!.capped;
        for (final hit in update.hits) {
          if (!paths.isWithin(root, paths.normalize(hit.path))) continue;
          if (!seen.add(hit.path)) continue;
          if (hits.length == maxHits) {
            capped = true;
            break;
          }
          hits.add(hit);
        }
        final search = current.search!.copyWith(
          scanned: update.scanned,
          capped: capped,
          running: !(update.done || capped),
        );
        var updated = current.copyWith(search: search);
        if (hits.length != entries.length) {
          final added = _searchEntries(hits.skip(entries.length), root, paths);
          entries.addAll(added);
          if (!refreshing) {
            updated = _appendRows(updated, added, [
              ...current.listing!.entries,
              ...added,
            ]);
          }
        }
        _emitSearchState(state.withTab(at, updated));
        if (update.done || capped) {
          finished = true;
          if (capped && !update.done) unawaited(task.stop());
          unawaited(
            _sortSearch(
              tab.id,
              generation,
              current.sort,
              finished: true,
              failure: update.error == null
                  ? null
                  : FerryxException(
                      FerryxErrorKind.invalidPattern,
                      update.error!,
                    ),
            ),
          );
        }
      },
    );
    _searchTasks[tab.id] = task;
    await Future.wait([stopping, task.start(() => service.start(request))]);
  }

  List<FileEntry> _searchEntries(
    Iterable<FindHit> hits,
    String root,
    path.Context paths,
  ) => [
    for (final hit in hits)
      FileEntry(
        name: paths.basename(hit.path),
        path: hit.path,
        kind: hit.isDir ? EntryKind.directory : EntryKind.file,
        isDir: hit.isDir,
        size: hit.isDir ? null : hit.size,
        modified: hit.modified,
        extension: paths.extension(hit.path).replaceFirst(RegExp(r'^\.'), ''),
        folder: paths.equals(paths.dirname(hit.path), root)
            ? ''
            : paths
                  .relative(paths.dirname(hit.path), from: root)
                  .replaceAll(paths.separator, '/'),
        isHidden: paths.basename(hit.path).startsWith('.'),
      ),
  ];

  Future<void> _sortSearch(
    String id,
    int generation,
    SortOptions sort, {
    bool finished = false,
    FerryxException? failure,
  }) async {
    final hits = _searchHits[id];
    final service = _find;
    final at = state.tabs.indexWhere((item) => item.id == id);
    if (service == null || at < 0 || isClosed) return;
    final before = state.tabs[at];
    if (before.search?.generation != generation) return;
    _emitSearchState(state.withTab(at, before.copyWith(sort: sort)));
    // A refresh keeps the previous results visible until the new set is ready.
    if (hits == null ||
        (hits.refreshing && before.search!.running && !finished)) {
      return;
    }
    final revision = (_searchSorts[id] ?? 0) + 1;
    _searchSorts[id] = revision;
    final snapshot = List<FindHit>.of(hits.hits, growable: false);
    try {
      final order = await service.order(snapshot, sort);
      if (isClosed || _searchSorts[id] != revision) return;
      final index = state.tabs.indexWhere((item) => item.id == id);
      if (index < 0 || state.tabs[index].search?.generation != generation) {
        return;
      }
      final current = state.tabs[index];
      if (current.sort != sort) {
        return await _sortSearch(
          id,
          generation,
          current.sort,
          finished: finished,
          failure: failure,
        );
      }
      if (order.length != snapshot.length ||
          order.toSet().length != snapshot.length ||
          order.any((index) => index < 0 || index >= snapshot.length)) {
        throw StateError('Incomplete search order');
      }
      // Keep hits that arrived while the backend was sorting the snapshot.
      final entries = [
        for (final index in order) hits.entries[index],
        ...hits.entries.skip(snapshot.length),
      ];
      final updated = current.copyWith(
        search: current.search!.copyWith(running: finished ? false : null),
        error: failure,
        clearError: failure == null,
      );
      final listed = _withListing(
        updated.copyWith(
          listing: Listing(
            location: current.location,
            entries: entries,
            watched: false,
          ),
        ),
      );
      _emitSearchState(
        state.withTab(
          index,
          listed.cursor == current.cursor &&
                  listed.focused?.key == current.focused?.key
              ? listed.copyWith(scrollRequest: current.scrollRequest)
              : listed,
        ),
      );
      if (finished && _stale.contains(id) && state.active?.id == id) {
        unawaited(_refreshTab(index));
      }
    } on Object catch (error, stack) {
      logger.warn('sort search', error: error, stackTrace: stack);
      final index = state.tabs.indexWhere((item) => item.id == id);
      if (isClosed ||
          index < 0 ||
          _searchSorts[id] != revision ||
          state.tabs[index].search?.generation != generation) {
        return;
      }
      final current = state.tabs[index];
      _emitSearchState(
        state.withTab(
          index,
          current.copyWith(
            search: current.search!.copyWith(running: finished ? false : null),
            error: error is FerryxException
                ? error
                : const FerryxException(FerryxErrorKind.io, ''),
          ),
        ),
      );
    }
  }
}
