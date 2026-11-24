import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/reports/domain/report_models.dart';
import 'package:fyp/features/reports/presentation/suggested_actions_section.dart';

void main() {
  testWidgets(
    'suggestion shows evidence and read-only detail on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final result = SuggestionResult.fromJson({
        'status': 'MATCHES',
        'actions': [
          {
            'kind': 'PRODUCTION',
            'title': 'Review Coconut Bun production',
            'evidence': 'Surplus on 5 of 7 days · 42 units',
            'why': 'Review the next production plan. Simulated results.',
            'actionLabel': 'Review production',
            'details': [
              {'label': 'Surplus', 'value': '42 units'},
            ],
          },
        ],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
                child: SuggestedActionsSection(result: result),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Review Coconut Bun production'), findsOneWidget);
      expect(find.textContaining('42 units'), findsOneWidget);
      await tester.tap(find.text('Why?'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Review the next production plan'),
        findsOneWidget,
      );
      await tester.tap(find.text('View evidence'));
      await tester.pumpAndSettle();
      expect(find.text('Simulated completed operations'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('insufficient evidence is not presented as no action needed', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SuggestedActionsSection(
            result: SuggestionResult('INSUFFICIENT_HISTORY', []),
          ),
        ),
      ),
    );
    expect(find.textContaining('Fewer than 7 completed days'), findsOneWidget);
    expect(find.textContaining('No actions match'), findsNothing);
  });
}
