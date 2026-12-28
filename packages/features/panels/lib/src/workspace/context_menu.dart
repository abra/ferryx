import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shortcuts/shortcuts.dart';

import 'panel_actions.dart';

/// In an archive, Copy is the short route to extraction.
AppCommand rowMenuCapability(AppCommand command, Location location) =>
    location.kind == LocationKind.archive && command == AppCommand.copyTo
    ? AppCommand.extractTo
    : command;

/// What a right click on a row offers; every item is a command the
/// window handles, so the menu and the keys never disagree. Every item
/// carries an icon, so the labels line up.
List<AppMenuEntry<AppCommand>> rowMenuEntries(
  BuildContext context, {
  required FileEntry entry,
  required Location location,
  required bool severalSelected,
  required ShortcutMap map,
  PanelActionContext? actionContext,
  bool archive = false,
  bool tags = false,
  bool isFavorite = false,
}) {
  final l10n = context.l10n;
  final platform = Theme.of(context).platform;
  String? chord(AppCommand command) => map.labelOf(command, platform);
  AppMenuAction<AppCommand> action(
    AppCommand command,
    String label, {
    required IconData icon,
    bool danger = false,
  }) => AppMenuAction(
    value: command,
    label: label,
    icon: icon,
    shortcut: chord(command),
    danger: danger,
  );
  final native = location.isNative;
  // A server's items: read, copied, moved, renamed and deleted (for good:
  // servers have no trash); the rest is this computer's.
  final remote = location.isRemote;
  final fileManager = switch (context.metrics.style.fileManager) {
    FileManager.finder => l10n.menuShowInFinder,
    FileManager.explorer => l10n.menuShowInExplorer,
    FileManager.files => l10n.menuShowInFiles,
  };
  final entries = <AppMenuEntry<AppCommand>>[
    if (entry.isDir)
      action(AppCommand.enterItem, l10n.cmdEnterItem, icon: AppIcons.folderOpen)
    else
      action(AppCommand.openItem, l10n.menuOpen, icon: AppIcons.externalLink),
    if (!entry.isDir && (native || remote))
      action(
        AppCommand.internalViewer,
        l10n.cmdInternalViewer,
        icon: AppIcons.preview,
      ),
    if (native && !entry.isDir)
      action(AppCommand.openWith, l10n.cmdOpenWith, icon: AppIcons.application),
    if (native)
      action(
        AppCommand.revealInFileManager,
        fileManager,
        icon: AppIcons.reveal,
      ),
    // What this desktop has of its own: hidden where it has none.
    if (!remote && map.isAvailable(AppCommand.quickLook))
      action(AppCommand.quickLook, l10n.cmdQuickLook, icon: AppIcons.quickLook),
    if (!remote && map.isAvailable(AppCommand.share))
      action(AppCommand.share, l10n.cmdShare, icon: AppIcons.share),
    const AppMenuSeparator(),
    if (native) ...[
      action(AppCommand.copyTo, l10n.cmdCopyTo, icon: AppIcons.copy),
      action(AppCommand.moveTo, l10n.cmdMoveTo, icon: AppIcons.scissors),
      action(AppCommand.renameInPlace, l10n.actionRename, icon: AppIcons.edit),
      action(AppCommand.duplicate, l10n.cmdDuplicate, icon: AppIcons.documents),
      if (severalSelected)
        action(
          AppCommand.batchRename,
          l10n.cmdBatchRename,
          icon: AppIcons.numberedList,
        ),
      action(AppCommand.compress, l10n.cmdCompress, icon: AppIcons.fileArchive),
      action(AppCommand.checksums, l10n.cmdChecksums, icon: AppIcons.checksum),
      if (archive && !entry.isDir)
        action(
          AppCommand.extractTo,
          l10n.cmdExtractTo,
          icon: AppIcons.fileArchive,
        ),
    ] else if (remote) ...[
      action(AppCommand.copyTo, l10n.cmdCopyTo, icon: AppIcons.copy),
      action(AppCommand.moveTo, l10n.cmdMoveTo, icon: AppIcons.scissors),
      action(AppCommand.renameInPlace, l10n.actionRename, icon: AppIcons.edit),
    ] else ...[
      action(
        AppCommand.copyTo,
        l10n.menuExtractToOpposite,
        icon: AppIcons.fileArchive,
      ),
    ],
    const AppMenuSeparator(),
    if (entry.isDir && (native || remote))
      action(
        isFavorite ? AppCommand.removeFromFavorites : AppCommand.addToFavorites,
        isFavorite ? l10n.cmdRemoveFromFavorites : l10n.cmdAddToFavorites,
        icon: AppIcons.star,
      ),
    if (tags) action(AppCommand.editTags, l10n.cmdEditTags, icon: AppIcons.tag),
    action(
      AppCommand.copyItemPath,
      severalSelected ? l10n.menuCopyPaths : l10n.menuCopyPath,
      icon: AppIcons.link,
    ),
    action(
      AppCommand.copyItemName,
      severalSelected ? l10n.menuCopyNames : l10n.menuCopyName,
      icon: AppIcons.text,
    ),
    if (native) ...[
      const AppMenuSeparator(),
      action(
        AppCommand.fileAttributes,
        l10n.cmdFileAttributes,
        icon: AppIcons.lock,
      ),
      if (entry.isSymlink)
        action(
          AppCommand.editSymlink,
          l10n.cmdEditSymlink,
          icon: AppIcons.fileSymlink,
        ),
      const AppMenuSeparator(),
      action(AppCommand.moveToTrash, l10n.cmdMoveToTrash, icon: AppIcons.trash),
      action(
        AppCommand.deletePermanently,
        l10n.cmdDeletePermanently,
        icon: AppIcons.cancel,
        danger: true,
      ),
    ],
    if (remote) ...[
      const AppMenuSeparator(),
      action(
        AppCommand.deletePermanently,
        l10n.cmdDeletePermanently,
        icon: AppIcons.cancel,
        danger: true,
      ),
    ],
  ];
  final available = actionContext == null
      ? null
      : {for (final action in panelActionsFor(actionContext)) action.command};
  final visible = <AppMenuEntry<AppCommand>>[];
  for (final entry in entries) {
    if (entry is AppMenuSeparator<AppCommand>) {
      if (visible.isNotEmpty && visible.last is! AppMenuSeparator<AppCommand>) {
        visible.add(entry);
      }
      continue;
    }
    if (entry case AppMenuAction<AppCommand>(:final value)) {
      // Copy from an archive is the existing immediate extraction alias;
      // the full picker offers Extract To with an explicit destination.
      final capability = rowMenuCapability(value, location);
      if (!map.isAvailable(value) ||
          (available != null && !available.contains(capability))) {
        continue;
      }
    }
    visible.add(entry);
  }
  if (visible.isNotEmpty && visible.last is AppMenuSeparator<AppCommand>) {
    visible.removeLast();
  }
  return [
    ...visible,
    if (visible.isNotEmpty) const AppMenuSeparator(),
    // The context-menu shortcut opens this menu, not the expanded picker.
    AppMenuAction(
      value: AppCommand.contextMenu,
      label: l10n.contextActions,
      icon: AppIcons.more,
    ),
  ];
}

/// The panel's own menu (the ⋯ in its bar). An option that is on shows a
/// check mark; its icon stays the same either way.
List<AppMenuEntry<AppCommand>> panelMenuEntries(
  BuildContext context, {
  required bool showHidden,
  required bool singlePane,
  required bool stacked,
  required bool native,
  required ShortcutMap map,
  JournalSummary journal = JournalSummary.empty,
  bool flat = false,
  bool search = false,
  bool remote = false,
  bool isFavorite = false,
  bool canGoBack = false,
  bool canGoForward = false,
}) {
  final l10n = context.l10n;
  final platform = Theme.of(context).platform;
  String? chord(AppCommand command) => map.labelOf(command, platform);
  final undo = journal.undo;
  final redo = journal.redo;
  return [
    AppMenuAction(
      value: AppCommand.goBack,
      label: l10n.cmdGoBack,
      icon: AppIcons.back,
      shortcut: chord(AppCommand.goBack),
      enabled: canGoBack,
    ),
    AppMenuAction(
      value: AppCommand.goForward,
      label: l10n.cmdGoForward,
      icon: AppIcons.forward,
      shortcut: chord(AppCommand.goForward),
      enabled: canGoForward,
    ),
    AppMenuAction(
      value: AppCommand.goToFolder,
      label: l10n.cmdGoToFolder,
      icon: AppIcons.folderOpen,
      shortcut: chord(AppCommand.goToFolder),
    ),
    const AppMenuSeparator(),
    // ─── Operations ───
    // Named by what they would do, greyed when there is nothing.
    AppMenuAction(
      value: AppCommand.undo,
      label: undo == null ? l10n.cmdUndo : l10n.undoMenu(l10n.stepLabel(undo)),
      icon: AppIcons.undo,
      shortcut: chord(AppCommand.undo),
      enabled: undo != null,
    ),
    AppMenuAction(
      value: AppCommand.redo,
      label: redo == null ? l10n.cmdRedo : l10n.redoMenu(l10n.stepLabel(redo)),
      icon: AppIcons.redo,
      shortcut: chord(AppCommand.redo),
      enabled: redo != null,
    ),
    const AppMenuSeparator(),
    AppMenuAction(
      value: AppCommand.compareFolders,
      label: l10n.cmdCompareFolders,
      icon: AppIcons.compareFolders,
      shortcut: chord(AppCommand.compareFolders),
      enabled: !remote,
    ),
    AppMenuAction(
      value: AppCommand.compareFiles,
      label: l10n.cmdCompareFiles,
      shortcut: chord(AppCommand.compareFiles),
    ),
    AppMenuAction(
      value: AppCommand.synchronizeFolders,
      label: l10n.cmdSynchronizeFolders,
      icon: AppIcons.synchronize,
      shortcut: chord(AppCommand.synchronizeFolders),
      enabled: !remote,
    ),
    AppMenuAction(
      value: AppCommand.findDuplicates,
      label: l10n.cmdFindDuplicates,
      icon: AppIcons.duplicates,
      shortcut: chord(AppCommand.findDuplicates),
      enabled: !remote,
    ),
    const AppMenuSeparator(),
    // ─── Network ───
    if (remote) ...[
      AppMenuAction(
        value: AppCommand.disconnectServer,
        label: l10n.cmdDisconnectServer,
        icon: AppIcons.disconnect,
        shortcut: chord(AppCommand.disconnectServer),
      ),
      const AppMenuSeparator(),
    ],
    AppMenuAction(
      value: AppCommand.newTab,
      label: l10n.cmdNewTab,
      icon: AppIcons.add,
      shortcut: chord(AppCommand.newTab),
    ),
    AppMenuAction(
      value: AppCommand.closeTab,
      label: l10n.cmdCloseTab,
      icon: AppIcons.close,
      shortcut: chord(AppCommand.closeTab),
    ),
    const AppMenuSeparator(),
    AppMenuAction(
      value: AppCommand.newFolder,
      label: l10n.menuNewFolder,
      icon: AppIcons.folder,
      shortcut: chord(AppCommand.newFolder),
      enabled: native || remote,
    ),
    AppMenuAction(
      value: AppCommand.newFile,
      label: l10n.menuNewFile,
      icon: AppIcons.file,
      shortcut: chord(AppCommand.newFile),
      enabled: native || remote,
    ),
    const AppMenuSeparator(),
    AppMenuAction(
      value: AppCommand.toggleHiddenFiles,
      label: l10n.cmdToggleHiddenFiles,
      icon: AppIcons.hidden,
      shortcut: chord(AppCommand.toggleHiddenFiles),
      checked: showHidden,
    ),
    AppMenuAction(
      value: AppCommand.manageWorkspaces,
      label: l10n.cmdManageWorkspaces,
      shortcut: chord(AppCommand.manageWorkspaces),
    ),
    AppMenuAction(
      value: AppCommand.refresh,
      label: l10n.cmdRefresh,
      icon: AppIcons.refresh,
      shortcut: chord(AppCommand.refresh),
    ),
    AppMenuAction(
      value: AppCommand.toggleFlatView,
      label: l10n.cmdToggleFlatView,
      icon: AppIcons.layoutList,
      shortcut: chord(AppCommand.toggleFlatView),
      checked: flat,
      enabled: !remote && !search,
    ),
    AppMenuAction(
      value: AppCommand.toggleSinglePane,
      label: l10n.cmdToggleSinglePane,
      icon: AppIcons.singlePane,
      shortcut: chord(AppCommand.toggleSinglePane),
      checked: singlePane,
    ),
    AppMenuAction(
      value: AppCommand.togglePanelsStacked,
      label: l10n.cmdTogglePanelsStacked,
      icon: AppIcons.stackedPanes,
      shortcut: chord(AppCommand.togglePanelsStacked),
      checked: stacked,
      enabled: !singlePane,
    ),
    const AppMenuSeparator(),
    AppMenuAction(
      value: isFavorite
          ? AppCommand.removeFromFavorites
          : AppCommand.addToFavorites,
      label: isFavorite ? l10n.cmdRemoveFromFavorites : l10n.cmdAddToFavorites,
      icon: AppIcons.star,
      shortcut: chord(
        isFavorite ? AppCommand.removeFromFavorites : AppCommand.addToFavorites,
      ),
    ),
    AppMenuAction(
      value: AppCommand.manageFavorites,
      label: l10n.cmdManageFavorites,
      icon: AppIcons.bookmark,
      shortcut: chord(AppCommand.manageFavorites),
    ),
    const AppMenuSeparator(),
    AppMenuAction(
      value: AppCommand.cheatSheet,
      label: l10n.cmdCheatSheet,
      icon: AppIcons.keyboard,
      shortcut: chord(AppCommand.cheatSheet),
    ),
    AppMenuAction(
      value: AppCommand.openSettings,
      label: l10n.cmdOpenSettings,
      icon: AppIcons.settings,
      shortcut: chord(AppCommand.openSettings),
    ),
    const AppMenuSeparator(),
    AppMenuAction(
      value: AppCommand.contextMenu,
      label: l10n.contextActions,
      icon: AppIcons.more,
    ),
  ];
}
