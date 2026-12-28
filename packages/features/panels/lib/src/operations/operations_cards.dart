import 'dart:async';

import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_service/operations_service.dart';

import '../path_text.dart';
import '../workspace/workspace_operations_controller.dart';

/// The operations under way, as cards floating over the panels' corner:
/// a title, a progress bar, the speed and the time left, pause and stop.
/// A finished one stays until dismissed when it had errors, else goes
/// after a moment.
class OperationsCards extends StatelessWidget {
  const OperationsCards({
    required this.operations,
    required this.controller,
    required this.service,
    super.key,
  });

  final WorkspaceOperationsController controller;
  final OperationsService service;

  /// A card's width: room for a title with its destination and the
  /// buttons beside it.
  static const double cardWidth = AppSizes.operationCardWidth;

  /// Cards shown at once, the latest first; older ones wait their turn.
  static const int shownAtMost = WorkspaceOperationsController.shownAtMost;

  final List<OperationProgress> operations;
  Future<void> _showAll(BuildContext context) => showAppDialog<void>(
    context,
    (context) => AppDialog(
      title: context.l10n.operationsTitle,
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final all = controller.operations;
          if (all.isEmpty) return Text(context.l10n.operationsEmpty);
          final titles = controller.titles;
          return SizedBox(
            height: appDialogBodyMaxHeight(context),
            child: ListView.separated(
              itemCount: all.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
              itemBuilder: (context, index) {
                final operation = all[all.length - 1 - index];
                return _OperationCard(
                  key: ValueKey(operation.id),
                  progress: operation,
                  title: titles[operation.id],
                  controller: controller,
                  service: service,
                  inDialog: true,
                );
              },
            ),
          );
        },
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.actionClose),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (operations.isEmpty) return const SizedBox.shrink();
    final shown = operations.reversed.take(shownAtMost);
    final titles = controller.titles;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: AppSpacing.sm,
      children: [
        if (operations.length > shownAtMost)
          FilledButton(
            onPressed: () => unawaited(_showAll(context)),
            child: Text(context.l10n.opsAll(controller.operations.length)),
          ),
        for (final operation in shown)
          _OperationCard(
            key: ValueKey(operation.id),
            progress: operation,
            title: titles[operation.id],
            controller: controller,
            service: service,
          ),
      ],
    );
  }
}

class _OperationCard extends StatelessWidget {
  const _OperationCard({
    required this.progress,
    this.title,
    required this.controller,
    required this.service,
    this.inDialog = false,
    super.key,
  });

  final OperationProgress progress;

  /// The title instead of the kind's own, when there is one.
  final String? title;
  final WorkspaceOperationsController controller;
  final OperationsService service;
  final bool inDialog;

  void onAnswer() => unawaited(controller.ask(progress.id));

  // Compression reports its path before creating the file. Other operations
  // may report only the last of several results.
  String? get _archivePath {
    final path = progress.resultPath;
    if (progress.kind != OpKind.compress ||
        progress.state != OpState.done ||
        progress.errors.isNotEmpty ||
        path == null ||
        !PathText.isLocalAbsolute(path)) {
      return null;
    }
    return path;
  }

  Future<void> _details(BuildContext context) async {
    final l10n = context.l10n;
    final lines = [
      if (progress.destination case final destination?)
        l10n.joinedDetails(l10n.destinationLabel, destination),
      if (progress.current.isNotEmpty) progress.current,
      if (progress.errors.isNotEmpty)
        l10n.opErrorsCount(progress.errors.length),
      for (final error in progress.errors)
        l10n.opFirstError(error.path, error.message),
      ...progress.sources,
    ];
    await showAppDialog<void>(
      context,
      (context) => AppDialog(
        title: l10n.operationDetails,
        width: AppSizes.panelDialogWidth,
        body: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: appDialogBodyMaxHeight(context),
          ),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: lines.length,
            itemBuilder: (_, index) => SelectableText(lines[index]),
            separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: lines.join('\n')));
              } on PlatformException catch (error) {
                if (context.mounted) {
                  showAppNotice(
                    context,
                    l10n.errorMessage(
                      FerryxException(FerryxErrorKind.io, error.message ?? ''),
                    ),
                  );
                }
              }
            },
            child: Text(l10n.copyDetails),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.actionClose),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = context.appColors;
    final finished = progress.state.isFinished;
    final waiting = progress.state == OpState.waiting;
    final paused = progress.state == OpState.paused;
    final failed =
        progress.state == OpState.failed ||
        progress.state == OpState.doneWithErrors;
    final destination = progress.destination;
    final archive = _archivePath;
    final title = archive == null
        ? this.title ?? l10n.operationTitle(progress)
        : l10n.opArchiveReady;
    final state = l10n.operationState(progress.state);
    void reveal() {
      if (archive == null) return;
      if (inDialog) Navigator.of(context).pop();
      unawaited(controller.revealArchive(archive));
    }

    final detail = finished || waiting
        ? state
        : [
            if (progress.bytesTotal > 0)
              l10n.opProgressBytes(
                l10n.fileSize(progress.bytesDone),
                l10n.fileSize(progress.bytesTotal),
              )
            else if (progress.itemsTotal > 0)
              l10n.opProgressItems(progress.itemsDone, progress.itemsTotal),
            if (progress.bytesPerSecond > 0 && !paused)
              l10n.opSpeed(l10n.fileSize(progress.bytesPerSecond)),
            if (progress.remaining != null && !paused)
              l10n.opRemaining(l10n.duration(progress.remaining!)),
            if (paused) l10n.opStatePaused,
          ].fold<String?>(
            null,
            (a, b) => a == null ? b : l10n.joinedDetails(a, b),
          );
    final firstError = progress.errors.firstOrNull;
    final card = PixelSnap(
      child: Container(
        width: OperationsCards.cardWidth,
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.sm,
          AppSpacing.sm,
        ),
        // The menus' plate, rounded as a card is.
        decoration: AppMenuPanel.plate(
          context,
          radius: context.metrics.radius.card,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  finished
                      ? (failed ? AppIcons.warning : AppIcons.checkCircle)
                      : waiting
                      ? AppIcons.info
                      : _iconOf(progress.kind),
                  size: AppIconSize.md,
                  color: failed ? colors.danger : colors.textMuted,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  // Announce state transitions without reading each byte tick.
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    label: archive == null ? state : null,
                    child: Text(
                      destination != null && !finished
                          ? l10n.opTitleTo(
                              title,
                              PathText.baseName(destination),
                            )
                          : title,
                      style: context.text.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (firstError != null ||
                    destination != null ||
                    progress.current.isNotEmpty ||
                    progress.sources.isNotEmpty)
                  AppIconButton(
                    icon: AppIcons.info,
                    tooltip: l10n.operationDetails,
                    onPressed: () => unawaited(_details(context)),
                  ),
                if (archive != null || waiting)
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: OperationsCards.cardWidth / 2,
                    ),
                    child: HintTarget(
                      onActivate: waiting ? onAnswer : reveal,
                      child: OutlinedButton(
                        style: AppButtonStyles.small(context),
                        onPressed: waiting ? onAnswer : reveal,
                        child: Text(
                          waiting ? l10n.actionView : l10n.opShowInPanel,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  )
                else if (!finished) ...[
                  AppIconButton(
                    icon: paused ? AppIcons.play : AppIcons.pause,
                    tooltip: paused ? l10n.actionResume : l10n.actionPause,
                    onPressed: () => unawaited(
                      paused
                          ? service.resume(progress.id)
                          : service.pause(progress.id),
                    ),
                  ),
                  AppIconButton(
                    icon: AppIcons.cancel,
                    tooltip: l10n.actionStop,
                    onPressed: () => unawaited(service.cancel(progress.id)),
                  ),
                ],
                if (finished)
                  AppIconButton(
                    icon: AppIcons.close,
                    tooltip: l10n.actionClose,
                    onPressed: () => controller.dismiss(progress.id),
                  ),
              ],
            ),
            if (!finished) ...[
              const SizedBox(height: AppSpacing.sm),
              AppProgressBar(
                value: progress.fraction,
                animate: !paused && !waiting,
              ),
            ],
            if (archive != null) ...[
              const SizedBox(height: AppSpacing.xs),
              AppMiddleEllipsis(
                PathText.baseName(archive),
                style: context.text.bodySmall!.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ] else if (detail != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                detail,
                style: context.text.bodySmall?.copyWith(
                  color: colors.textMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (!finished && progress.current.isNotEmpty)
              AppMiddleEllipsis(
                PathText.baseName(progress.current),
                style: context.text.bodySmall!.copyWith(
                  color: colors.textFaint,
                ),
              ),
            if (firstError != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                l10n.joinedDetails(
                  l10n.opErrorsCount(progress.errors.length),
                  l10n.opFirstError(
                    PathText.baseName(firstError.path),
                    firstError.message,
                  ),
                ),
                style: context.text.bodySmall?.copyWith(color: colors.danger),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      ),
    );
    // Keep the same focus subtree if compression finishes while the user
    // is already on the card's Details button.
    if (progress.kind != OpKind.compress) return card;
    return _KeepResultVisible(
      controller: controller,
      id: progress.id,
      child: card,
    );
  }

  static IconData _iconOf(OpKind kind) => switch (kind) {
    OpKind.copy => AppIcons.copy,
    OpKind.move => AppIcons.scissors,
    OpKind.delete || OpKind.trash => AppIcons.trash,
    OpKind.duplicate => AppIcons.documents,
    OpKind.compress => AppIcons.fileArchive,
    OpKind.extract => AppIcons.fileArchive,
    OpKind.calcSizes => AppIcons.calculator,
    OpKind.synchronize => AppIcons.synchronize,
    OpKind.compareContents => AppIcons.compareFolders,
    OpKind.undo => AppIcons.undo,
    OpKind.redo => AppIcons.redo,
  };
}

class _KeepResultVisible extends StatefulWidget {
  const _KeepResultVisible({
    required this.controller,
    required this.id,
    required this.child,
  });

  final WorkspaceOperationsController controller;
  final int id;
  final Widget child;

  @override
  State<_KeepResultVisible> createState() => _KeepResultVisibleState();
}

class _KeepResultVisibleState extends State<_KeepResultVisible> {
  bool _hovered = false;
  bool _focused = false;

  void _update() => widget.controller.holdResult(
    widget.id,
    this,
    held: _hovered || _focused,
  );

  @override
  void dispose() {
    // A card may scroll out of the full list without a pointer exit.
    widget.controller.holdResult(widget.id, this, held: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onFocusChange: (focused) {
      _focused = focused;
      _update();
    },
    child: MouseRegion(
      onEnter: (_) {
        _hovered = true;
        _update();
      },
      onExit: (_) {
        _hovered = false;
        _update();
      },
      child: widget.child,
    ),
  );
}
