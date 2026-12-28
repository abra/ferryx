import 'dart:async';
import 'dart:math' as math;

import 'package:component_library/component_library.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../path_text.dart';

/// Tab asks for matches once, then previews each one in turn. The next
/// Tab leaves the field. Arrows cycle, Return accepts and Esc restores.
class PathField extends StatefulWidget {
  const PathField({
    required this.label,
    required this.controller,
    required this.complete,
    this.hint,
    this.completionHint,
    this.autofocus = false,
    this.onSubmitted,
    super.key,
  });

  final String label;
  final TextEditingController controller;

  /// The whole texts the field's text completes to (folders end in `/`).
  final Future<List<String>> Function(String text) complete;

  /// Said under the field, in the secondary colour.
  final String? hint;
  final String? completionHint;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PathField> createState() => _PathFieldState();
}

class _PathFieldState extends State<PathField> {
  final _focus = FocusNode(debugLabel: 'path field');
  final _menu = OverlayPortalController();
  final _scroll = ScrollController(keepScrollOffset: false);
  late final _follow = AppScrollReveal(_scroll);
  Object? _pending;
  TextEditingValue? _original;
  List<String> _options = const [];
  int _index = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_invalidate);
    _focus
      ..onKeyEvent = _onKey
      ..addListener(_onFocus);
  }

  @override
  void didUpdateWidget(PathField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_invalidate);
      widget.controller.addListener(_invalidate);
      _invalidate();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_invalidate);
    _follow.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (!_focus.hasFocus) _invalidate();
  }

  void _invalidate() {
    _pending = null;
    if (_options.isEmpty) return;
    _menu.hide();
    setState(() {
      _original = null;
      _options = const [];
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        keyboard.isShiftPressed ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        !widget.controller.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.tab:
        if (_options.isEmpty) {
          if (_pending == null) unawaited(_complete());
        } else if (_index + 1 < _options.length) {
          _preview(_index + 1);
        } else {
          _accept(_index);
          _focus.nextFocus();
        }
      case LogicalKeyboardKey.arrowUp when _options.isNotEmpty:
        _preview((_index - 1) % _options.length);
      case LogicalKeyboardKey.arrowDown when _options.isNotEmpty:
        _preview((_index + 1) % _options.length);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter
          when _options.isNotEmpty:
        _accept(_index);
      case LogicalKeyboardKey.escape
          when _pending != null || _options.isNotEmpty:
        final original = _original;
        _invalidate();
        if (original != null) widget.controller.value = original;
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _complete() async {
    // A new request for the same text after an edit is still a different
    // request. Neither a stale result nor a stale miss may move the focus.
    final request = _pending = Object();
    final original = widget.controller.value;
    final options = await widget.complete(original.text);
    if (!mounted || _pending != request) return;
    _pending = null;
    if (!_focus.hasFocus || widget.controller.value != original) return;
    if (options.isEmpty) {
      _focus.nextFocus();
      return;
    }
    _original = original;
    _options = options;
    _preview(0);
    _menu.show();
  }

  void _preview(int index) {
    setState(() => _index = index);
    final text = _options[index];
    // Only our preview may change the value without closing the list.
    widget.controller
      ..removeListener(_invalidate)
      ..value = TextEditingValue(
        text: text,
        selection: TextSelection(
          baseOffset: math.min(_original!.text.length, text.length),
          extentOffset: text.length,
        ),
      )
      ..addListener(_invalidate);
    _follow.schedule(() {
      if (_options.isEmpty) return;
      final extent = _rowHeight;
      _follow.reveal(
        start: _index * extent,
        end: (_index + 1) * extent,
        reduceMotion: context.reduceMotion,
      );
    });
  }

  void _accept(int index) {
    final text = _options[index];
    _invalidate();
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  double get _rowHeight =>
      math.max(
        context.metrics.menuItemHeight,
        AppRowList.extentOf(context),
      ) +
      context.metrics.menuItemMargin.vertical;

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _menu,
    overlayChildBuilder: (context, info) {
      final field = MatrixUtils.transformRect(
        info.childPaintTransform,
        Offset.zero & info.childSize,
      );
      final below = info.overlaySize.height - field.bottom;
      final openBelow = below >= field.top;
      final options = _options;
      final extent = _rowHeight;
      final available =
          math.max(below, field.top) -
          2 * AppMenuPanel.menuPadding(context) -
          AppSpacing.sm;
      final height = math.min(4, options.length) * extent;
      return Positioned(
        left: field.left,
        top: openBelow ? field.bottom + AppSpacing.xs : null,
        bottom: openBelow
            ? null
            : info.overlaySize.height - field.top + AppSpacing.xs,
        child: TextFieldTapRegion(
          child: AppMenuPanel(
            width: field.width,
            children: [
              SizedBox(
                height: height.clamp(0.0, math.max(0.0, available)),
                child: NotificationListener<UserScrollNotification>(
                  onNotification: _follow.onUserScroll,
                  child: AppScrollbar(
                    controller: _scroll,
                    child: ListView.builder(
                      controller: _scroll,
                      padding: EdgeInsets.zero,
                      itemExtent: extent,
                      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                      itemCount: options.length,
                      itemBuilder: (context, i) => AppTooltip(
                        message: options[i],
                        child: AppMenuItem(
                          label: PathText.baseName(options[i]),
                          leading: const Icon(AppIcons.folder),
                          selected: i == _index,
                          onTap: () => _accept(i),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
    child: AppFormField(
      label: widget.label,
      helpText: _options.isNotEmpty ? widget.completionHint : widget.hint,
      child: AppTextField(
        selectAllOnFocus: false,
        controller: widget.controller,
        focusNode: _focus,
        autofocus: widget.autofocus,
        monospace: true,
        onSubmitted: (text) {
          if (_options.isNotEmpty) {
            _accept(_index);
          } else {
            widget.onSubmitted?.call(text);
          }
        },
      ),
    ),
  );
}
