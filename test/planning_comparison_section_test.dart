import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/reports/domain/report_models.dart';
import 'package:fyp/features/reports/presentation/planning_comparison_section.dart';

void main() {
  testWidgets('planning comparison shows tradeoff and keeps methods collapsed',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const comparison = PlanningComparison(
      status: 'MATCHES', pairs: 7, categories: 1,
      modelSurplus: 25, meanSurplus: 20,
      modelLostSales: 5, meanLostSales: 12,
      demandUnits: 450, importedProxyPairs: 2, excluded: {},
    );
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body:
      SingleChildScrollView(child: PlanningComparisonSection(
        comparison: comparison)))));
    expect(find.textContaining('5 more surplus units'), findsOneWidget);
    expect(find.textContaining('7 fewer lost sales'), findsOneWidget);
    expect(find.textContaining('Hypothetical surplus'), findsNothing);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hypothetical surplus'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
