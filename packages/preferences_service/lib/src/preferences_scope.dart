import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'preferences.dart';
import 'preferences_service.dart';

enum _Aspect { theme, locale, app }

/// Rebuilds dependents whenever the [PreferencesService] snapshot changes.
///
/// Read with [PreferencesScope.of] (rebuilds on any change) or the typed
/// helpers such as [themeModeOf] when only one aspect matters.
class PreferencesScope extends StatefulWidget {
  const PreferencesScope({
    required this.service,
    required this.child,
    super.key,
  });

  final PreferencesService service;
  final Widget child;

  static Preferences of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_PreferencesInherited>()!
      .preferences;

  static Preferences _watch(BuildContext context, _Aspect aspect) =>
      InheritedModel.inheritFrom<_PreferencesInherited>(
        context,
        aspect: aspect,
      )!.preferences;

  /// Text scale, key hints and the global shortcut table used by the app.
  static Preferences appOf(BuildContext context) =>
      _watch(context, _Aspect.app);

  static PreferencesService serviceOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_PreferencesInherited>()!.service;

  static ThemeMode themeModeOf(BuildContext context) =>
      switch (_watch(context, _Aspect.theme).themeMode) {
        AppThemeMode.system => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
      };

  static Locale? localeOf(BuildContext context) {
    final code = _watch(context, _Aspect.locale).localeCode;
    return code == null ? null : Locale(code);
  }

  @override
  State<PreferencesScope> createState() => _PreferencesScopeState();
}

class _PreferencesScopeState extends State<PreferencesScope> {
  late Preferences _preferences = widget.service.current;
  StreamSubscription<Preferences>? _subscription;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(PreferencesScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.service, widget.service)) {
      _preferences = widget.service.current;
      _listen();
    }
  }

  void _listen() {
    _subscription?.cancel();
    _subscription = widget.service.stream.listen((next) {
      if (mounted) setState(() => _preferences = next);
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _PreferencesInherited(
    preferences: _preferences,
    service: widget.service,
    child: widget.child,
  );
}

class _PreferencesInherited extends InheritedModel<_Aspect> {
  const _PreferencesInherited({
    required this.preferences,
    required this.service,
    required super.child,
  });

  final Preferences preferences;
  final PreferencesService service;

  @override
  bool updateShouldNotify(_PreferencesInherited oldWidget) =>
      !identical(service, oldWidget.service) ||
      preferences != oldWidget.preferences;

  @override
  bool updateShouldNotifyDependent(
    _PreferencesInherited old,
    Set<_Aspect> aspects,
  ) {
    if (!identical(service, old.service)) return true;
    final a = old.preferences, b = preferences;
    return aspects.any(
      (aspect) => switch (aspect) {
        _Aspect.theme => a.themeMode != b.themeMode,
        _Aspect.locale => a.localeCode != b.localeCode,
        _Aspect.app =>
          a.textScale != b.textScale ||
              a.showKeyHints != b.showKeyHints ||
              a.vimMode != b.vimMode ||
              !identical(a.shortcutOverrides, b.shortcutOverrides),
      },
    );
  }
}
