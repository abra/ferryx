import 'package:component_library/component_library.dart';
import 'package:domain_models/domain_models.dart';
import 'package:ferryx_localizations/ferryx_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../native/drop_plan.dart';
import 'shelf_strip.dart';

/// Offered only during a drag of local rows. It takes references, never
/// ownership of the source files, even on a volume where a drop would move.
class ShelfDropTarget extends StatefulWidget {
  const ShelfDropTarget({
    required this.entries,
    required this.overShelf,
    required this.onAdd,
    super.key,
  });

  final List<FileEntry> entries;
  final bool overShelf;
  final ValueChanged<List<FileEntry>> onAdd;

  @override
  State<ShelfDropTarget> createState() => _ShelfDropTargetState();
}

class _ShelfDropTargetState extends State<ShelfDropTarget> {
  bool _active = false;

  void _highlight(bool active) {
    if (mounted && active != _active) setState(() => _active = active);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final entries = widget.entries;
    final onAdd = widget.onAdd;
    return FileDropTarget(
      id: entries,
      onOver: (drag) {
        final accepts =
            drag.isLocal && drag.allowed.contains(FileDropOperation.copy);
        _highlight(accepts);
        return accepts ? FileDropOperation.copy : FileDropOperation.forbidden;
      },
      onLeave: () => _highlight(false),
      onDrop: (drag, operation) {
        if (operation != FileDropOperation.copy ||
            !drag.allowed.contains(FileDropOperation.copy)) {
          return;
        }
        final payload = PanelDragPayload.decode(drag.local);
        if (payload == null || !payload.folder.isNative) return;
        if (listEquals(payload.paths, [for (final e in entries) e.path])) {
          onAdd(entries);
        }
      },
      child: AnimatedContainer(
        duration: context.motion(AppMotion.quick),
        curve: AppMotion.curve,
        height: widget.overShelf
            ? ShelfStrip.heightOf(context)
            : AppStatusBar.heightOf(context),
        decoration: BoxDecoration(
          color: _active ? colors.selectionAccent : colors.windowChrome,
          border: AppBorder(
            top: BorderSide(color: _active ? colors.accent : colors.line),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(AppIcons.paste, size: AppIconSize.sm, color: colors.accent),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(
                context.l10n.cmdAddToShelf,
                style: context.text.labelMedium!
                    .weight(FontWeight.w600)
                    .copyWith(
                      color: _active ? colors.onSelection : colors.accent,
                    ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
