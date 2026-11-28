import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/profile/domain/user_profile.dart';
import 'package:fyp/features/inventory/data/inventory_admin_service.dart';
import 'package:fyp/features/inventory/presentation/stock_expiry_screen.dart';

class _StockGateway implements StockExpiryGateway {
  final requests = <String>[];
  Completer<List<String>>? cheese;

  @override
  Future<Map<String, dynamic>> stockExpiry({
    String? ingredientId,
    int page = 1,
  }) async {
    requests.add(
      ingredientId == null ? 'summary' : 'usable $ingredientId $page',
    );
    return {
      'today': '2026-11-26',
      'items': <Map<String, dynamic>>[
        if (ingredientId == null && cheese != null)
          {
            'id': 'cheese',
            'name': 'Cheese Topping',
            'isActive': true,
            'usableGrams': 0,
            'expiringSoonCount': 0,
          },
        if (ingredientId == null)
          {
            'id': 'flour',
            'name': 'Bread Flour',
            'isActive': true,
            'usableGrams': 0,
            'expiringSoonCount': 0,
            'expiredWithStock': true,
            'firstBatch': null,
          },
      ],
    };
  }

  @override
  Future<List<Map<String, dynamic>>> ingredientHistory(
    String id,
    int page,
  ) async {
    requests.add('history $id $page');
    return [
      for (var i = 0; i < (page == 1 ? 50 : 1); i++)
        {
          'receivedDate': page == 1 ? '2026-11-20' : '2026-11-19',
          'expiryDate': '2026-11-24',
          'remainingQuantityGrams': i == 0 ? 5 : 0,
          'status': 'ACTIVE',
        },
    ];
  }

  @override
  Future<List<String>> recipesUsingIngredient(String id) async {
    requests.add('recipes $id');
    if (id == 'cheese') return cheese!.future;
    return List.generate(30, (i) => 'Flour recipe ${i + 1}');
  }
}

void main() {
  testWidgets(
    'recipe sheet opens before results and scrolls above nested navigation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final gateway = _StockGateway()..cheese = Completer<List<String>>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => StockExpiryScreen(gateway: gateway),
              ),
            ),
            bottomNavigationBar: const SizedBox(
              key: ValueKey('role bar'),
              height: 70,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.requests, ['summary']);
      await tester.tap(find.text('View recipes').first);
      await tester.pumpAndSettle();
      expect(find.text('Loading recipes…'), findsOneWidget);
      expect(tester.getSize(find.byType(BottomSheet)).width, 360);
      expect(gateway.requests, ['summary', 'recipes cheese']);
      gateway.cheese!.complete(['Cheese Bun']);
      await tester.pumpAndSettle();
      expect(find.text('Cheese Bun'), findsOneWidget);
      expect(tester.getSize(find.byType(BottomSheet)).height, lessThan(250));
      await tester.tap(find.byTooltip('Close recipes'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Bread Flour');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text('View recipes'));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      final scroller = find.descendant(
        of: sheet,
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('Flour recipe 30'),
        250,
        scrollable: scroller,
      );
      expect(find.text('Flour recipe 30').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(sheet).dy,
        greaterThan(
          tester
              .getTopLeft(
                find.byKey(const ValueKey('role bar'), skipOffstage: false),
              )
              .dy,
        ),
      );
      expect(gateway.requests, ['summary', 'recipes cheese', 'recipes flour']);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('stock summary and paged history load independently', (
    tester,
  ) async {
    final gateway = _StockGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: StockExpiryScreen(
          gateway: gateway,
          role: UserRole.systemAdministrator,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(gateway.requests, ['summary']);
    expect(find.byTooltip('Batch options'), findsNothing);
    expect(find.text('Usable stock · 0 g'), findsOneWidget);
    expect(find.text('Expired stock remaining'), findsOneWidget);
    expect(find.text('Out of stock'), findsOneWidget);
    await tester.tap(find.text('Expiring soon'));
    await tester.pumpAndSettle();
    expect(find.text('No matching ingredients.'), findsOneWidget);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(gateway.requests, ['summary']);
    await tester.tap(find.text('View batches'));
    await tester.pumpAndSettle();
    expect(gateway.requests, ['summary', 'usable flour 1']);
    expect(find.text('No usable batches.'), findsOneWidget);
    await tester.tap(find.text('View batch history'));
    await tester.pumpAndSettle();
    expect(gateway.requests, ['summary', 'usable flour 1', 'history flour 1']);
    expect(find.text('Expired'), findsWidgets);
    expect(find.text('Used up'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Load more batches'), 450);
    await tester.tap(find.text('Load more batches'));
    await tester.pumpAndSettle();
    expect(gateway.requests.last, 'history flour 2');
  });
}
