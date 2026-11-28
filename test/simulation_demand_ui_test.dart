import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/core/theme/bakery_theme.dart';
import 'package:fyp/features/administration/data/simulation_configuration_service.dart';
import 'package:fyp/features/administration/presentation/simulation_configuration_screen.dart';
import 'package:fyp/features/inventory/data/recommendation_service.dart';
import 'package:fyp/features/pos_simulation/data/pos_simulation_service.dart';
import 'package:fyp/features/pos_simulation/domain/simulation_result.dart';
import 'package:fyp/features/pos_simulation/presentation/pos_simulation_screen.dart';
import 'package:fyp/features/profile/domain/user_profile.dart';
import 'package:fyp/features/prediction/data/prediction_service.dart';
import 'package:fyp/features/prediction/domain/daily_prediction.dart';

class _UnusedPredictionGateway implements PredictionGateway {
  @override
  Future<NextPredictionState> getNextDayState() async =>
      const NextPredictionState(targetDate: '2026-11-13', predictions: []);
  @override
  Future<List<DailyPrediction>> getByDate(String date) async => [];
  @override
  Future<void> generateNextDay() async {}
  @override
  Future<void> generateForDate(String date) async {}
}

class _ConfigGateway implements SimulationConfigurationGateway {
  int importedSaves = 0;
  @override
  Future<Map<String, dynamic>> load() async => {
    'categories': [
      {'id': 'bread-a', 'name': 'Wholemeal Bread', 'baseline': null},
    ],
    'scenario': {
      'scenarioVersion': 1,
      'weekdayFactors': {
        for (final day in [
          'MONDAY',
          'TUESDAY',
          'WEDNESDAY',
          'THURSDAY',
          'FRIDAY',
          'SATURDAY',
          'SUNDAY',
        ])
          day: 1,
      },
      'weatherFactors': {
        for (final condition in [
          'NEUTRAL',
          'CLEAR',
          'CLOUDY',
          'RAIN',
          'STORM',
          'OTHER',
        ])
          condition: 1,
      },
      'holidayFactor': 1,
      'nonHolidayFactor': 1,
      'variationMaxPct': 10,
    },
  };
  @override
  Future<void> saveImported(String categoryId) async {
    expect(categoryId, 'bread-a');
    importedSaves++;
  }

  @override
  Future<void> saveManual(String categoryId, double value) async {}
  @override
  Future<void> saveScenario(Map<String, dynamic> value) async {}
}

class _PosGateway implements PosSimulationGateway {
  _PosGateway({
    this.categoryName = 'Wholemeal Bread',
    this.snapshotOverrides = const {},
    this.extraBread = false,
  });
  final bool extraBread;
  final String categoryName;
  final Map<String, dynamic> snapshotOverrides;
  @override
  Future<String> getBakeryToday() async => '2026-11-12';
  @override
  Future<SimulationResult> getResult(String date) async =>
      SimulationResult.fromJson({
        'date': date,
        'items': [
          for (final name in [categoryName, if (extraBread) 'Butter Bun'])
            {
              'breadCategoryName': name,
              'predictedUnitsSold': 20,
              'simulatedDemand': 30,
              'simulationMethod': 'INDEPENDENT_CURRENT_WEATHER_V3',
              'simulationSnapshot': {
                'baseline': {'value': 30, 'source': 'MANUAL'},
                'scenarioVersion': 1,
                'weatherCondition': 'RAIN',
                'currentWeather': {
                  'provider': 'OPENWEATHER_CURRENT',
                  'condition': 'RAIN',
                  'providerTimestamp': '2026-11-12T03:55:00.000Z',
                  'fetchedAt': '2026-11-12T04:00:00.000Z',
                  'location': {'latitude': 3.203, 'longitude': 101.723},
                  'requestedLocation': {
                    'latitude': 3.203,
                    'longitude': 101.723,
                  },
                },
                'holiday': false,
                'weekdayFactor': 1,
                'holidayFactor': 1,
                'weatherFactor': 1,
                'variationPct': 0,
                ...snapshotOverrides,
              },
              'predictionMode': 'COLD_START',
              'confidence': null,
              'modelVersionId': null,
              'produced': 25,
              'unitsSold': 25,
              'lostSales': 5,
              'leftover': 0,
              'remainingUnallocatedLeftover': 0,
              'salesPredictionError': 5,
              'revenue': 50,
              'ingredientCost': 10,
              'grossProfit': 40,
              'dataOrigin': 'SIMULATION_GENERATED',
            },
        ],
      });
  @override
  Future<SimulationResult> run(String date) => throw UnimplementedError();
}

class _UnusedPlanningGateway implements RecommendationGateway {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('completion requires saved results for the requested date', () async {
    const date = '2026-11-25';
    final before = SimulationResult.fromJson({'date': date, 'items': []});
    final after = await _PosGateway().getResult(date);
    expect(before.isCompleteFor(date), isFalse);
    expect(after.isCompleteFor(date), isTrue);
    expect(after.isCompleteFor('2026-11-24'), isFalse);
    expect(after.items.single.leftover, 0);
  });

  testWidgets(
    'today and saved dates open the saved weather explanation above manager navigation',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: const Text('Manager navigation'),
            body: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => PosSimulationScreen(
                  role: UserRole.bakeryManager,
                  gateway: _PosGateway(
                    extraBread: true,
                    snapshotOverrides: {'weatherFactor': 0.95},
                  ),
                  planningGateway: _UnusedPlanningGateway(),
                  predictionGateway: _UnusedPredictionGateway(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final day in ['2026-11-12', '2026-11-11']) {
        if (day.endsWith('11')) {
          await tester.scrollUntilVisible(
            find.text('Change date'),
            -300,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.tap(find.text('Change date'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('11').last);
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
        }
        expect(find.text(day), findsOneWidget);
        expect(find.text('Butter Bun'), findsOneWidget);
        expect(find.text('Wholemeal Bread'), findsOneWidget);
        expect(find.text('Revenue'), findsNothing);
        await tester.tap(find.text('View details').first);
        await tester.pumpAndSettle();
        final info = find.byTooltip('About weather and calendar');
        await tester.scrollUntilVisible(
          info.hitTestable(),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(info);
        await tester.pumpAndSettle();
        final dialog = tester.element(find.byType(AlertDialog));
        expect(
          Navigator.of(dialog),
          same(Navigator.of(dialog, rootNavigator: true)),
        );
        expect(
          find.text(
            'Rain reduced simulated demand by 5%. No KL public holiday adjustment was applied.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('scenario adjustments preserve missing and separate variation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: BakeryTheme.light,
        home: PosSimulationScreen(
          role: UserRole.bakeryManager,
          gateway: _PosGateway(
            snapshotOverrides: {
              'weatherFactor': 0.95,
              'monsoonFactor': 1.10,
              'holiday': null,
              'holidayFactor': null,
              'variationPct': -2.27,
            },
          ),
          planningGateway: _UnusedPlanningGateway(),
          predictionGateway: _UnusedPredictionGateway(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('About this simulation'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This is a demo simulation. No real customer transactions are recorded.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    final details = find.text('View details');
    await tester.scrollUntilVisible(
      details,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('-5%'), findsOneWidget);
    expect(find.text('+10%'), findsOneWidget);
    expect(find.text('-2.27%'), findsOneWidget);
    expect(find.text('Unknown'), findsWidgets);
    expect(find.text('No'), findsNothing);
  });

  testWidgets('completed categories combine local search and outcome filters', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: BakeryTheme.light,
        home: PosSimulationScreen(
          role: UserRole.bakeryManager,
          gateway: _PosGateway(),
          planningGateway: _UnusedPlanningGateway(),
          predictionGateway: _UnusedPredictionGateway(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 of 1 categories'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'wholeMEAL');
    await tester.pumpAndSettle();
    expect(find.text('1 of 1 categories'), findsOneWidget);
    await tester.tap(find.text('Leftovers'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 1 categories'), findsOneWidget);
    expect(
      find.text('No bread categories match this search and filter.'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Stockout'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 1 categories'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 1 categories'), findsOneWidget);
  });

  testWidgets('T-POS-UI-01 [FR-POS-02]: admin sees saved-baseline setup form', (
    tester,
  ) async {
    final gateway = _ConfigGateway();
    await tester.pumpWidget(
      MaterialApp(home: SimulationConfigurationScreen(gateway: gateway)),
    );
    await tester.pumpAndSettle();
    expect(find.text('No baseline configured'), findsOneWidget);
    expect(find.text('Use imported average'), findsOneWidget);
    await tester.tap(find.text('Use imported average'));
    await tester.pumpAndSettle();
    expect(gateway.importedSaves, 1);
  });

  testWidgets(
    'T-POS-UI-02 [FR-POS-02]: completed card distinguishes three quantities',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: BakeryTheme.light,
          home: PosSimulationScreen(
            role: UserRole.bakeryManager,
            gateway: _PosGateway(),
            planningGateway: _UnusedPlanningGateway(),
            predictionGateway: _UnusedPredictionGateway(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Predicted demand'), findsNothing);
      expect(
        find.text('25 sold · 0 leftover · 5 unmet demand'),
        findsOneWidget,
      );
      expect(find.text('INDEPENDENT_CURRENT_WEATHER_V3'), findsNothing);
      final details = find.text('View details');
      await tester.scrollUntilVisible(
        details,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.text('Weather at run time'), findsOneWidget);
      expect(find.text('Rain'), findsOneWidget);
      expect(find.text('12 Nov 2026, 11:55 MYT'), findsOneWidget);
      final weather = tester.getTopLeft(find.text('Rain'));
      final timestamp = tester.getTopLeft(find.text('12 Nov 2026, 11:55 MYT'));
      expect((weather.dx - timestamp.dx).abs(), lessThan(2));
      expect(timestamp.dy, greaterThan(weather.dy));
      final baselineLabel = tester.getTopLeft(find.text('Base demand'));
      final baselineValue = tester.getTopLeft(find.text('30 units').at(1));
      final heading = tester.getTopLeft(find.text('Baseline and scenario'));
      expect((baselineLabel.dx - heading.dx).abs(), lessThan(2));
      expect(baselineValue.dx, greaterThan(baselineLabel.dx + 100));
      expect((baselineValue.dy - baselineLabel.dy).abs(), lessThan(12));
      expect(find.text('-0%'), findsNothing);
      expect(find.text('0%'), findsWidgets);
      expect(find.text('Source details'), findsOneWidget);
    },
  );

  testWidgets('T-POS-UI-03 [NFR-USA-03]: narrow screen and large text wrap', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: BakeryTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: PosSimulationScreen(
          role: UserRole.bakeryManager,
          gateway: _PosGateway(
            categoryName:
                'Extra Long Wholemeal Bread With Coconut Filling And Topping',
          ),
          planningGateway: _UnusedPlanningGateway(),
          predictionGateway: _UnusedPredictionGateway(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final details = find.text('View details');
    await tester.scrollUntilVisible(
      details,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Extra Long Wholemeal'), findsOneWidget);
    final baselineLabel = tester.getTopLeft(find.text('Base demand'));
    final baselineValue = tester.getTopLeft(find.text('30 units').at(1));
    final heading = tester.getTopLeft(find.text('Baseline and scenario'));
    expect((baselineLabel.dx - heading.dx).abs(), lessThan(2));
    expect((baselineValue.dx - baselineLabel.dx).abs(), lessThan(2));
    expect(baselineValue.dy, greaterThan(baselineLabel.dy));
    await tester.ensureVisible(find.text('Source details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Source details'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('INDEPENDENT_CURRENT_WEATHER_V3'), findsOneWidget);
    final sourceLabel = tester.getTopLeft(find.text('Baseline source'));
    final sourceValue = tester.getTopLeft(find.text('MANUAL'));
    expect((sourceValue.dx - sourceLabel.dx).abs(), lessThan(2));
  });
}
