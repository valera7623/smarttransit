import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_transit/core/freshness/freshness.dart';
import 'package:smart_transit/core/theme.dart';
import 'package:smart_transit/features/arrivals/freshness_badge.dart';
import 'package:smart_transit/features/settings/onboarding_copy.dart';
import 'package:smart_transit/shared/empty_hint.dart';

void main() {
  testWidgets('badge shows stale label and age', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FreshnessBadge(freshness: Freshness.stale, age: 70),
        ),
      ),
    );
    expect(find.text('Данные устарели'), findsOneWidget);
    expect(find.text('1 мин назад'), findsOneWidget);
  });

  testWidgets('empty favorites explain the next step', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: EmptyHint(
            title: 'Избранных остановок нет',
            body: 'Откройте остановку на карте и нажмите звёздочку.',
            actionLabel: 'На карту',
            onAction: _noop,
          ),
        ),
      ),
    );
    expect(find.text('Избранных остановок нет'), findsOneWidget);
    expect(find.text('На карту'), findsOneWidget);
  });

  testWidgets('onboarding mentions the feed fallback', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: const Scaffold(body: SingleChildScrollView(child: OnboardingCopy())),
      ),
    );
    expect(find.text('Карта'), findsOneWidget);
    expect(find.textContaining('расписания'), findsWidgets);
  });

  testWidgets('dark theme keeps empty text on the dark ink', (tester) async {
    late TransitColors palette;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: Builder(
          builder: (context) {
            palette = context.transit;
            return const Scaffold(body: EmptyHint(title: 'Фид недоступен', body: 'Показано расписание'));
          },
        ),
      ),
    );
    expect(palette.background, TransitColors.dark.background);
    expect(palette.ink, TransitColors.dark.ink);
    expect(find.text('Фид недоступен'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text does not overflow the empty hint', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2), size: Size(320, 640)),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(
            body: EmptyHint(
              title: 'Расписание ещё грузится',
              body: 'Поездку уже можно строить, время без живого прогноза появится по расписанию.',
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Расписание ещё грузится'), findsOneWidget);
  });
}

void _noop() {}
