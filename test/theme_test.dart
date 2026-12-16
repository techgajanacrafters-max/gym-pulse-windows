import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gympulse/core/theme.dart';
import 'package:gympulse/core/branding.dart';
import 'package:gympulse/main.dart' show saveThemeMode;

void main() {
  test('light theme uses white surfaces with violet and lime accents', () {
    final theme = buildTheme(Brightness.light);

    expect(theme.colorScheme.primary, gymAccent);
    expect(theme.scaffoldBackgroundColor, Colors.white);
    expect(theme.cardTheme.color, Colors.white);
    expect(theme.colorScheme.secondary, gymLime);
  });

  test('dark theme keeps primary buttons solid', () {
    final theme = buildTheme(Brightness.dark);

    expect(theme.filledButtonTheme.style?.backgroundBuilder, isNull);
  });

  test('theme selection is saved for the next launch', () async {
    SharedPreferences.setMockInitialValues({});

    await saveThemeMode(ThemeMode.dark);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('gympulse.theme_mode'), 'dark');
  });

  test('dashboard hero artwork is bundled for offline use', () async {
    final image = await rootBundle.load(
      'assets/images/admin_training_hero.jpg',
    );

    expect(image.lengthInBytes, greaterThan(0));
  });

  test('GymPulse brand mark is bundled for offline use', () async {
    final image = await rootBundle.load('assets/images/gympulse_logo.png');

    expect(image.lengthInBytes, greaterThan(0));
  });

  testWidgets('branded loading animation renders without a layout error', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: GymPulseLoader())),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Getting your gym ready'), findsOneWidget);
    expect(find.byType(CustomPaint), findsAtLeastNWidgets(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('GymCard uses a solid surface in both themes', (tester) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: brightness == Brightness.dark
              ? ThemeMode.dark
              : ThemeMode.light,
          home: const Scaffold(body: GymCard(child: Text('Gym card'))),
        ),
      );
      await tester.pumpAndSettle();

      final card = tester.widget<Card>(
        find.descendant(of: find.byType(GymCard), matching: find.byType(Card)),
      );
      expect(
        Theme.of(tester.element(find.byType(GymCard))).brightness,
        brightness,
      );
      expect(card.color, isNotNull);
    }
  });
}
