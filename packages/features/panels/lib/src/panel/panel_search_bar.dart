import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shortcuts/shortcuts.dart';

import 'panel_search_state.dart';

class PanelSearchBar extends StatelessWidget {
  const PanelSearchBar({
    required this.search,
    required this.onRemoveFilter,
    required this.onStop,
    required this.onRefresh,
    required this.onOpenRoot,
    super.key,
  });
  final PanelSearchState search;
  final ValueChanged<PanelSearchFilter> onRemoveFilter;
  final VoidCallback onStop, onRefresh, onOpenRoot;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final filters = search.filters;
    final buttons = [
      for (final filter in filters.take(2))
        _RemoveFilterButton(
          key: ValueKey(filter),
          label: filter.label(l10n, search.request),
          onPressed: () => onRemoveFilter(filter),
        ),
    ];
    final actions = [
      AppMenuAction<VoidCallback>(
        icon: AppIcons.search,
        label: l10n.searchEdit,
        value: () =>
            Actions.invoke(context, const CommandIntent(AppCommand.findFiles)),
      ),
      AppMenuAction<VoidCallback>(
        icon: AppIcons.bookmark,
        label: l10n.savedSearchesTitle,
        value: () => Actions.invoke(
          context,
          const CommandIntent(AppCommand.manageSavedSearches),
        ),
      ),
      AppMenuAction<VoidCallback>(
        icon: AppIcons.folderOpen,
        label: l10n.searchOpenRoot,
        value: onOpenRoot,
      ),
    ];
    final shortcuts = [
      for (final action in actions)
        AppIconButton(
          icon: action.icon!,
          tooltip: action.label,
          onPressed: action.value,
        ),
    ];
    final title =
        search.label ??
        (search.request.name.isEmpty
            ? l10n.searchResultsTitle
            : search.request.name);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      decoration: BoxDecoration(
        color: context.appColors.windowChrome,
        border: AppBorder(bottom: BorderSide(color: context.appColors.line)),
      ),
      child: AppTopBarRow(
        measureKey: search.request,
        titleMinWidth: AppSpacing.xxl,
        forms: [
          for (var visible = buttons.length; visible >= 0; visible--)
            [
              ...buttons.take(visible),
              if (visible < filters.length)
                _MoreFilters(
                  key: ValueKey(search.generation),
                  filters: filters.sublist(visible),
                  search: search,
                  onRemove: onRemoveFilter,
                ),
              ...shortcuts,
            ],
          // Even on a narrow split the menu and the stop button stay usable.
          [
            _MoreFilters(
              key: ValueKey(search.generation),
              filters: filters,
              search: search,
              onRemove: onRemoveFilter,
              actions: actions,
            ),
          ],
        ],
        title: AppTooltip(
          message: search.capped
              ? l10n.searchLimit
              : l10n.joinedDetails(title, search.request.root),
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall,
          ),
        ),
        leading: [
          if (search.running)
            const RepaintBoundary(child: AppSpinner(size: AppIconSize.xs))
          else
            Icon(
              search.capped ? AppIcons.warning : AppIcons.search,
              size: AppIconSize.sm,
              color: context.appColors.textMuted,
            ),
        ],
        trailing: [
          if (search.running)
            AppIconButton(
              icon: AppIcons.cancel,
              tooltip: l10n.searchStop,
              onPressed: onStop,
            )
          else
            AppIconButton(
              icon: AppIcons.refresh,
              tooltip: l10n.cmdRefresh,
              onPressed: onRefresh,
            ),
        ],
      ),
    );
  }
}

extension on PanelSearchFilter {
  String label(FerryxLocalizations l10n, FindRequest request) => switch (this) {
    PanelSearchFilter.modified => l10n.searchFilterDays(
      request.modifiedWithinDays!,
    ),
    PanelSearchFilter.size => _sizeLabel(l10n, request.size!),
    // Never put the actual content query in a label, menu or tooltip.
    PanelSearchFilter.content =>
      request.content!.notContaining
          ? l10n.joinedDetails(l10n.cmdViewerText, l10n.findNotContaining)
          : l10n.cmdViewerText,
    PanelSearchFilter.filesOnly => l10n.searchFilesOnly,
    PanelSearchFilter.regex => l10n.findRegex,
    PanelSearchFilter.hidden => l10n.findIncludeHidden,
    PanelSearchFilter.spotlight => l10n.findSpotlight,
  };

  String _sizeLabel(FerryxLocalizations l10n, SizeCondition size) {
    final op = switch (size.op) {
      SizeOp.less => '<',
      SizeOp.equal => '=',
      SizeOp.greater => '>',
    };
    return '$op ${l10n.fileSize(size.bytes)}';
  }
}

class _RemoveFilterButton extends StatelessWidget {
  const _RemoveFilterButton({
    required this.label,
    required this.onPressed,
    super.key,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => AppTooltip(
    message: context.l10n.searchRemoveFilter(label),
    child: OutlinedButton(
      style: AppButtonStyles.small(context),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.xs,
        children: [
          Text(label, maxLines: 1),
          const Icon(AppIcons.close, size: AppIconSize.xs),
        ],
      ),
    ),
  );
}

class _MoreFilters extends StatelessWidget {
  const _MoreFilters({
    super.key,
    required this.filters,
    required this.search,
    required this.onRemove,
    this.actions = const [],
  });

  final List<PanelSearchFilter> filters;
  final PanelSearchState search;
  final ValueChanged<PanelSearchFilter> onRemove;
  final List<AppMenuAction<VoidCallback>> actions;

  Future<void> _open(BuildContext context) async {
    final l10n = context.l10n;
    final box = context.findRenderObject()! as RenderBox;
    final run = await showAppMenu<VoidCallback>(
      context: context,
      anchor: box.localToGlobal(Offset.zero) & box.size,
      entries: [
        for (final filter in filters)
          AppMenuAction(
            value: () => onRemove(filter),
            label: l10n.searchRemoveFilter(filter.label(l10n, search.request)),
          ),
        if (filters.isNotEmpty && actions.isNotEmpty) const AppMenuSeparator(),
        ...actions,
      ],
    );
    if (context.mounted) run?.call();
  }

  @override
  Widget build(BuildContext context) => AppIconButton(
    icon: AppIcons.more,
    tooltip: filters.isEmpty
        ? context.l10n.contextActions
        : context.l10n.searchMoreFilters(filters.length),
    onPressed: () => _open(context),
    glyph: filters.isEmpty
        ? null
        : Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '+${filters.length}',
                style: context.text.bodySmall?.copyWith(
                  color: context.appColors.textMuted,
                ),
              ),
            ),
          ),
  );
}
