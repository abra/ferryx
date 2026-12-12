part of 'workspace_screen.dart';

extension _ClipboardActions on _WorkspaceScreenState {
  Future<void> _copyFiles() async {
    if (_tab?.location.isNative != true) return _copyPaths();
    final targets = _targetsOrNotice();
    if (targets.isEmpty) return;
    await _platformGuarded(() async {
      await widget.platformServices.writeFilePaths([
        for (final entry in targets) entry.path,
      ]);
      if (mounted) {
        showAppNotice(context, _l10n.noticeFilesCopied(targets.length));
      }
    });
  }

  Future<void> _copyPaths() => _copyText(
    (t) => _shownPath(t.path),
    notice: _l10n.noticePathsCopied,
  );

  Future<void> _copyText(
    String Function(FileEntry entry) pick, {
    required String Function(int count) notice,
    bool single = false,
  }) => _platformGuarded(() async {
    final targets = _targetsOrNotice();
    if (targets.isEmpty) return;
    final items = single ? [targets.first] : targets;
    await Clipboard.setData(ClipboardData(text: items.map(pick).join('\n')));
    if (mounted) {
      showAppNotice(context, notice(items.length));
    }
  });

  Future<void> _pasteItems({required bool move}) => _platformGuarded(
    () => _guarded(() async {
      final tab = _tab;
      if (tab == null || !(tab.location.isNative || tab.location.isRemote)) {
        showAppNotice(context, _l10n.noticeNotInArchive);
        return;
      }
      final native = await widget.platformServices.readFilePaths();
      if (!mounted) return;
      final List<String> paths;
      if (native != null) {
        paths = native;
      } else {
        final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        if (!mounted) return;
        if (text == null || text.isEmpty) {
          showAppNotice(context, _l10n.noticeClipboardEmpty);
          return;
        }
        paths = text.split(RegExp(r'\r?\n'));
        if (paths.last.isEmpty) paths.removeLast();
      }
      final windows = Theme.of(context).platform == TargetPlatform.windows;
      if (paths.isEmpty ||
          paths.any(
            (path) =>
                !PathText.isLocalAbsolute(path) ||
                (localPaths(path).separator == r'\') != windows ||
                path.contains('\x00'),
          ) ||
          paths.toSet().length != paths.length) {
        showAppNotice(context, _l10n.noticeInvalidPaths);
        return;
      }
      if (move && native == null && paths.length > 1) {
        final confirmed = await AppDialog.confirm(
          context,
          title: _l10n.cmdMoveItemsHere,
          message: paths.join('\n'),
          confirmLabel: _l10n.actionMove,
          cancelLabel: _l10n.actionCancel,
        );
        if (!mounted || !confirmed) return;
      }
      for (final path in paths) {
        await widget.files.stat(path);
        if (!mounted) return;
      }
      if (_tab?.id != tab.id || _tab?.location != tab.location) return;
      await widget.operations.start(
        OperationRequest(
          kind: move ? OpKind.move : OpKind.copy,
          sources: paths,
          destination: tab.location.path,
          preserveAttributes: _prefs.preserveAttributes,
          verify: _prefs.verifyCopies && !tab.location.isRemote,
          destinationServer: tab.location.server,
        ),
      );
    }),
  );
}
