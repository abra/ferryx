import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:preferences_service/preferences_service.dart';

void main() {
  testWidgets(
    'app preferences skip panel saves and keep theme and locale reactive',
    (tester) async {
      final service = await PreferencesService.create(
        storage: InMemoryPreferencesStorage(),
      );
      var app = 0, theme = 0, locale = 0, all = 0;
      await tester.pumpWidget(
        PreferencesScope(
          service: service,
          child: Column(
            children: [
              Builder(
                builder: (context) {
                  PreferencesScope.appOf(context);
                  app++;
                  return const SizedBox();
                },
              ),
              Builder(
                builder: (context) {
                  PreferencesScope.themeModeOf(context);
                  theme++;
                  return const SizedBox();
                },
              ),
              Builder(
                builder: (context) {
                  PreferencesScope.localeOf(context);
                  locale++;
                  return const SizedBox();
                },
              ),
              Builder(
                builder: (context) {
                  PreferencesScope.of(context);
                  all++;
                  return const SizedBox();
                },
              ),
            ],
          ),
        ),
      );
      await service.update((p) => p.copyWith(panelState: {'active': 'right'}));
      await tester.pump();
      expect((app, theme, locale, all), (1, 1, 1, 2));
      await service.update((p) => p.copyWith(themeMode: AppThemeMode.dark));
      await tester.pump();
      expect((app, theme, locale, all), (1, 2, 1, 3));
      await service.update((p) => p.copyWith(localeCode: 'ru', vimMode: true));
      await tester.pump();
      expect((app, theme, locale, all), (2, 2, 2, 4));
      await service.dispose();
    },
  );

  testWidgets('builds from the value it selects, again only when that value '
      'changes', (tester) async {
    final service = await PreferencesService.create(
      storage: InMemoryPreferencesStorage(),
    );
    var builds = 0;
    await tester.pumpWidget(
      PreferenceBuilder<bool>(
        service: service,
        select: (p) => p.singlePane,
        builder: (context, single) {
          builds++;
          return Text('$single', textDirection: TextDirection.ltr);
        },
      ),
    );
    expect(builds, 1);
    await service.update((p) => p.copyWith(splitFraction: 0.3));
    await tester.pump();
    expect(builds, 1);
    await service.update((p) => p.copyWith(singlePane: true));
    await tester.pump();
    expect(builds, 2);
    expect(find.text('true'), findsOneWidget);
    await service.dispose();
  });
}
