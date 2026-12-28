part of 'workspace_screen.dart';

/// Archives in the window: Extract To, and the password an encrypted one
/// asks for before it lists, opens or extracts.
extension _ArchiveActions on _WorkspaceScreenState {
  /// The most files whose first bytes are read to find the archives among
  /// them (names already say for most).
  static const _detectAtMost = 64;

  /// A completed card may outlive its archive. Check on demand and leave
  /// the user where they are if they navigate during that check.
  Future<void> _revealArchive(String path) => _guarded(() async {
    final tab = _tab;
    if (tab == null || _restoringWorkspace) return;
    final entry = await widget.files.stat(path);
    if (!mounted || _restoringWorkspace) return;
    final current = _tab;
    if (current == null ||
        current.id != tab.id ||
        current.location != tab.location ||
        current.loading) {
      return;
    }
    if (entry.kind != EntryKind.file) {
      throw FerryxException(FerryxErrorKind.notFound, path);
    }
    final side = _workspace.state.active;
    final dock = _dock.state;
    if (dock.mode == TerminalPlace.panelTab &&
        dock.host == _terminalHost(side) &&
        dock.tabSelected) {
      _dock.selectTab(false);
      _dockChanged(focusTerminal: false);
    } else {
      _focusPanel(side);
    }
    await _active.reveal(
      Location.native(PathText.parentOf(path)!),
      focusName: entry.name,
    );
  });

  Future<List<ArchiveTool>> _archiveTools({bool refresh = false}) async {
    final load = widget.loadArchivers;
    if (load == null) return const [];
    try {
      final prefs = widget.preferences.current.archivers;
      final tools = await load(prefs.manual, refresh: refresh);
      return tools
          .where((t) => !prefs.disabled.contains(t.id))
          .toList(growable: false);
    } on FerryxException catch (error) {
      widget.logger.warn('archiver discovery failed', error: error);
      return const [];
    }
  }

  Future<List<ArchiveTool>> _manageArchivers() async {
    await (widget.navigation.openArchiverSettings ??
        widget.navigation.openSettings)(context);
    return _archiveTools(refresh: true);
  }

  // ─── Extract To ───

  /// ⌥F9, `:extract [dir]`: the archives among the targets, each into the
  /// destination or a folder of its own; inside an archive, the items
  /// picked. With [destination] given (`:extract dir`) no dialog asks
  /// unless a password is needed.
  Future<void> _extractTo({String? destination}) async {
    if (_onServer()) return;
    final tab = _tab;
    final targets = _targetsOrNotice();
    if (tab == null || targets.isEmpty) return;
    if (!tab.location.isNative) {
      await _extractMembers(tab, targets, destination: destination);
      return;
    }
    final tools = await _archiveTools();
    final archives = await _archivesAmong(targets, tools: tools);
    if (!mounted) return;
    if (archives.isEmpty) {
      showAppNotice(context, _l10n.archiveNoArchives);
      return;
    }
    final sources = [
      for (final archive in archives)
        ExtractSource(
          name: archive.name,
          path: archive.path,
          info: _archiveInfo(archive.path),
        ),
    ];
    ExtractChoice? choice;
    if (destination != null) {
      final infos = await Future.wait([for (final s in sources) s.info!]);
      if (!mounted) return;
      if (!infos.any((i) => i?.asksPassword ?? false)) {
        choice = ExtractChoice(
          destination: destination,
          intoFolders: infos.any((i) => i?.wantsFolder ?? true),
          password: null,
          conflicts: ConflictPolicy.ask,
          engineId: _prefs.archivers.extractTool,
          archiver: _prefs.archivers.extractTool == builtInArchiverId
              ? null
              : tools
                        .where(
                          (t) =>
                              t.id == _prefs.archivers.extractTool &&
                              archives.every((a) => t.engine.reads(a.path)),
                        )
                        .firstOrNull ??
                    (infos.any((info) => info == null)
                        ? tools
                              .where(
                                (t) =>
                                    archives.every(
                                      (a) => t.engine.reads(a.path),
                                    ) &&
                                    t.engine.extracts,
                              )
                              .firstOrNull
                        : null),
        );
      }
    }
    choice ??= await showExtractDialog(
      context,
      archives: sources,
      defaultDestination: destination ?? _extractDefault(tab),
      complete: _completeFolder,
      checkPassword: _tryArchivePassword,
      tools: tools,
      engineId: _prefs.archivers.extractTool,
      onManage: widget.loadArchivers == null ? null : _manageArchivers,
    );
    if (choice == null || !mounted) return;
    final chosen = choice;
    if (_prefs.archivers.extractTool != chosen.engineId) {
      unawaited(
        widget.preferences.update(
          (p) => p.copyWith(
            archivers: p.archivers.copyWith(extractTool: chosen.engineId),
          ),
        ),
      );
    }
    await _guarded(() async {
      await widget.operations.start(
        OperationRequest(
          kind: OpKind.extract,
          sources: [for (final a in archives) a.path],
          destination: _resolveTyped(chosen.destination),
          conflicts: chosen.conflicts,
          password: chosen.password,
          intoFolders: chosen.intoFolders,
          archiver: chosen.archiver,
          archiveOptions: _prefs.archivers.optionsFor(
            chosen.archiver?.id ?? builtInArchiverId,
          ),
        ),
      );
      _active.clearSelection();
    });
    if (mounted) _focusOf(_workspace.state.active).requestFocus();
  }

  /// ⌥F9 inside an archive: the items picked, written out to a folder.
  Future<void> _extractMembers(
    PanelTabState tab,
    List<FileEntry> targets, {
    String? destination,
  }) async {
    final archive = tab.location.archive;
    if (archive == null) return;
    final source = ExtractSource(
      name: PathText.baseName(archive),
      path: archive,
      info: _archiveInfo(archive),
    );
    ExtractChoice? choice;
    if (destination != null && !((await source.info)?.asksPassword ?? false)) {
      choice = ExtractChoice(
        destination: destination,
        intoFolders: false,
        password: null,
        conflicts: ConflictPolicy.ask,
      );
    }
    if (!mounted) return;
    choice ??= await showExtractDialog(
      context,
      archives: [source],
      members: targets.length,
      defaultDestination: destination ?? _extractDefault(tab),
      complete: _completeFolder,
      checkPassword: _tryArchivePassword,
    );
    if (choice == null || !mounted) return;
    final chosen = choice;
    await _guarded(() async {
      await widget.operations.start(
        OperationRequest(
          kind: OpKind.extract,
          sources: [for (final t in targets) t.path],
          archive: archive,
          destination: _resolveTyped(chosen.destination),
          conflicts: chosen.conflicts,
          password: chosen.password,
        ),
      );
      _active.clearSelection();
    });
    if (mounted) _focusOf(_workspace.state.active).requestFocus();
  }

  /// The archives among [targets]: by their names, else (for a few) by
  /// their first bytes.
  Future<List<FileEntry>> _archivesAmong(
    List<FileEntry> targets, {
    List<ArchiveTool> tools = const [],
  }) async {
    final archives = <FileEntry>[];
    var detected = 0;
    for (final target in targets) {
      if (target.isDir || target.isParent) continue;
      if (widget.files.isArchive(target.path) ||
          tools.any((tool) => tool.engine.reads(target.path))) {
        archives.add(target);
      } else if (detected++ < _detectAtMost) {
        try {
          if (await widget.files.detectArchive(target.path)) {
            archives.add(target);
          }
        } on FerryxException {
          // Unreadable: not one to extract.
        }
      }
    }
    return archives;
  }

  Future<ArchiveInfo?> _archiveInfo(String path) async {
    try {
      return await widget.files.archiveInfo(path);
    } on FerryxException catch (error) {
      widget.logger.warn('archive info $path', error: error);
      return null;
    }
  }

  /// Where an extraction goes unless told: the other panel's folder, or
  /// this one's when the other is inside an archive.
  String _extractDefault(PanelTabState tab) {
    final opposite = _opposite.state.active;
    if (opposite != null && opposite.location.isNative) {
      return opposite.location.path;
    }
    return tab.location.isNative
        ? tab.location.path
        : PathText.parentOf(tab.location.archive ?? '') ??
              widget.files.standardFolders().home;
  }

  /// A typed folder as the core takes it: `~` is home, a relative one is
  /// under the active folder.
  String _resolveTyped(String typed) {
    final home = widget.files.standardFolders().home;
    if (typed == '~') return home;
    if (typed.startsWith('~/')) return '$home${typed.substring(1)}';
    if (PathText.isAbsolute(typed)) return typed;
    final tab = _tab;
    final base = tab != null && tab.location.isNative
        ? tab.location.path
        : home;
    return PathText.join(base, typed);
  }

  Future<List<String>> _completeFolder(String text) {
    final tab = _tab;
    final home = widget.files.standardFolders().home;
    return completeFolderPath(
      text,
      home: home,
      base: tab != null && tab.location.isNative ? tab.location.path : home,
      peek: (folder) async {
        try {
          final rows = await widget.files.peek(
            Location.native(folder),
            showHidden: _prefs.showHiddenFiles,
          );
          return [
            for (final row in rows)
              if (row.isDir && !row.isParent) row.name,
          ];
        } on FerryxException {
          return const [];
        }
      },
    );
  }

  // ─── Passwords ───

  /// Tries [password] on [archive] and keeps it in the core when it opens
  /// it; answers the error otherwise.
  Future<FerryxException?> _tryArchivePassword(
    String archive,
    String password,
  ) async {
    try {
      await widget.files.setArchivePassword(archive, password);
      return null;
    } on FerryxException catch (error) {
      return error;
    }
  }

  /// Asks the password of [archive]; answers whether one opened it.
  Future<bool> _askArchivePassword(String archive) => showArchivePasswordDialog(
    context,
    name: PathText.baseName(archive),
    submit: (password) => _tryArchivePassword(archive, password),
  );

  /// A panel's archive folder asked for its password: asked, then the
  /// folder opens; dismissed, the panel stays with the error saying why.
  Future<void> _passwordForPanel(PanelSide side, Location location) async {
    final archive = location.archive;
    if (archive == null) return;
    final opened = await _askArchivePassword(archive);
    if (!mounted) return;
    final panel = _cubitOf(side);
    if (opened) await panel.openAfterPassword();
    if (mounted) _focusOf(side).requestFocus();
  }

  /// Before an archive member is opened, viewed or copied out: its
  /// password, when it is encrypted and none was given. Answers whether
  /// to go on.
  Future<bool> _ensureArchivePassword(String archive) async {
    final info = await _archiveInfo(archive);
    if (info == null || !info.asksPassword || !mounted) return true;
    return _askArchivePassword(archive);
  }
}
