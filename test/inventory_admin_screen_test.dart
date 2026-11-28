import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/inventory/data/inventory_admin_service.dart';
import 'package:fyp/features/inventory/data/restock_service.dart';
import 'package:fyp/features/inventory/presentation/bulk_restock_screen.dart';
import 'package:fyp/features/inventory/presentation/manager_restock_screen.dart';
import 'package:fyp/features/inventory/presentation/inventory_admin_screen.dart';
import 'package:fyp/features/inventory/presentation/recipe_editor_screen.dart';
import 'package:fyp/features/inventory/presentation/restock_admin_screen.dart';
import 'package:fyp/features/profile/domain/user_profile.dart';

class FakeInventoryAdminGateway implements InventoryAdminGateway {
  @override
  Future<void> receiveBatches(List<Map<String, dynamic>> rows) =>
      throw UnimplementedError();
  @override
  Future<Map<String, dynamic>> categoryLifecycleStatus(
    String categoryId,
  ) async => {
    'recipes': 1,
    'models': 0,
    'predictions': 1,
    'decisions': 1,
    'production': 0,
    'results': 0,
    'sales': 0,
    'simulationBaselines': 0,
    'experimentModels': 0,
    'settingsReferences': 0,
    'pendingDecisions': 1,
    'pendingPredictions': 1,
  };
  @override
  Future<void> deleteUnusedCategory(String categoryId) async {}
  @override
  Future<int> scanAlerts() async => 0;
  @override
  Future<List<Map<String, dynamic>>> categories() async => [
    {
      'id': 'category',
      'name': 'Wholemeal Bread',
      'displayOrder': 1,
      'isActive': true,
      'sellingPrice': 5.5,
      'description': null,
      'shelfLifeHours': 24,
    },
  ];
  @override
  Future<List<Map<String, dynamic>>> ingredients() async => [
    {
      'id': 'ingredient',
      'name': 'Flour',
      'unit': 'KG',
      'referenceUnitCost': 4.5,
      'reorderThresholdGrams': 500,
      'snapshotQuantityGrams': 1000,
      'isActive': true,
    },
  ];
  @override
  Future<List<Map<String, dynamic>>> batches(int page) async => [
    {
      'id': 'batch',
      'ingredientId': 'ingredient',
      'receivedDate': '2026-11-01',
      'expiryDate': '2026-11-10',
      'remainingQuantityGrams': 1000,
      'unitCostSnapshot': 4.5,
      'status': 'ACTIVE',
    },
  ];
  @override
  Future<List<Map<String, dynamic>>> recipe(String categoryId) async => [
    {'ingredientId': 'ingredient', 'gramsPerUnit': 100},
  ];
  @override
  Future<void> saveCategory(Map<String, dynamic> data, {String? id}) async {}
  @override
  Future<void> saveIngredient(Map<String, dynamic> data, {String? id}) async {}
  @override
  Future<void> replaceRecipe(
    String categoryId,
    List<Map<String, dynamic>> items,
  ) async {}
  @override
  Future<void> receiveBatch(Map<String, dynamic> data) async {}
  @override
  Future<void> removeBatchStock(
    String batchId,
    Map<String, dynamic> data,
  ) async {}
}

class DeletableCategoryGateway extends FakeInventoryAdminGateway {
  final deleted = <String>[];
  @override
  Future<Map<String, dynamic>> categoryLifecycleStatus(
    String categoryId,
  ) async => {'simulationBaselines': 0};
  @override
  Future<void> deleteUnusedCategory(String categoryId) async {
    deleted.add(categoryId);
  }
}

class ManagerInventoryGateway extends FakeInventoryAdminGateway {
  final receipts = <Map<String, dynamic>>[];
  int batchReads = 0;

  @override
  Future<List<Map<String, dynamic>>> ingredients() async => [
    ...await super.ingredients(),
    {
      'id': 'cheese',
      'name': 'Cheese Topping',
      'unit': 'KG',
      'referenceUnitCost': 8.0,
      'reorderThresholdGrams': 100,
      'snapshotQuantityGrams': 0,
      'isActive': true,
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> batches(int page) async {
    batchReads++;
    return super.batches(page);
  }

  @override
  Future<void> receiveBatch(Map<String, dynamic> data) async =>
      receipts.add(data);
}

class FilterInventoryGateway extends FakeInventoryAdminGateway {
  @override
  Future<List<Map<String, dynamic>>> categories() async => [
    {
      'id': 'a',
      'name': 'Butter Sugar Bun',
      'displayOrder': 1,
      'isActive': true,
      'sellingPrice': 3,
      'description': null,
      'shelfLifeHours': 24,
    },
    {
      'id': 'b',
      'name': 'Long Inactive Bun',
      'displayOrder': 2,
      'isActive': false,
      'sellingPrice': 2.5,
      'description': null,
      'shelfLifeHours': 24,
    },
  ];
}

class IngredientListGateway extends FakeInventoryAdminGateway {
  final items = <Map<String, dynamic>>[
    {
      'id': 'a',
      'name': 'Bread Flour',
      'unit': 'KG',
      'referenceUnitCost': 5,
      'reorderThresholdGrams': 1000,
      'snapshotQuantityGrams': 1250.5,
      'isActive': true,
    },
    {
      'id': 'b',
      'name': 'Cheese Topping',
      'unit': 'KG',
      'referenceUnitCost': 7,
      'reorderThresholdGrams': 500,
      'snapshotQuantityGrams': 500,
      'isActive': true,
    },
    {
      'id': 'c',
      'name': 'Inactive Flour',
      'unit': 'G',
      'referenceUnitCost': 1,
      'reorderThresholdGrams': 500,
      'snapshotQuantityGrams': 100,
      'isActive': false,
    },
  ];
  Completer<void>? pendingSave;
  int saveCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> ingredients() async =>
      items.map((item) => Map<String, dynamic>.of(item)).toList();

  @override
  Future<void> saveIngredient(Map<String, dynamic> data, {String? id}) async {
    saveCalls++;
    await pendingSave?.future;
    if (id == null) {
      items.add({'id': 'new', 'snapshotQuantityGrams': 0, ...data});
    } else {
      final index = items.indexWhere((item) => item['id'] == id);
      items[index] = {...items[index], ...data};
    }
  }
}

class PagedBatchGateway extends FakeInventoryAdminGateway
    implements InventoryBatchLookup, StockExpiryGateway {
  final pagesRead = <int>[];
  final lookups = <(String?, String?, int)>[];

  @override
  Future<Map<String, dynamic>> stockExpiry({
    String? ingredientId,
    int page = 1,
  }) async => {'today': await _bakeryToday(), 'items': []};

  @override
  Future<List<Map<String, dynamic>>> ingredientHistory(
    String ingredientId,
    int page,
  ) => lookupBatches(ingredientId: ingredientId, page: page);

  @override
  Future<List<String>> recipesUsingIngredient(String ingredientId) async => [];

  @override
  Future<List<Map<String, dynamic>>> lookupBatches({
    String? ingredientId,
    String? batchReference,
    required int page,
  }) async {
    lookups.add((ingredientId, batchReference, page));
    if (batchReference != null) return batches(2);
    return batches(page);
  }

  @override
  Future<List<Map<String, dynamic>>> batches(int page) async {
    pagesRead.add(page);
    if (page == 1) {
      return List.generate(
        50,
        (index) => {
          'id': 'normal-$index',
          'ingredientId': 'ingredient',
          'receivedDate': '2026-11-01',
          'expiryDate': '2026-12-30',
          'remainingQuantityGrams': 1000,
          'unitCostSnapshot': 4.5,
          'status': 'ACTIVE',
          'source': 'receipt-$index',
        },
      );
    }
    if (page == 2) {
      return [
        {
          'id': 'late-expired',
          'ingredientId': 'ingredient',
          'receivedDate': '2026-11-01',
          'expiryDate': '2026-11-10',
          'remainingQuantityGrams': 1250.5,
          'unitCostSnapshot': 28,
          'status': 'ACTIVE',
          'source': 'special-ref',
        },
        {
          'id': 'late-depleted',
          'ingredientId': 'ingredient',
          'receivedDate': '2026-11-01',
          'expiryDate': '2026-11-10',
          'remainingQuantityGrams': 0,
          'unitCostSnapshot': 4.5,
          'status': 'ACTIVE',
          'source': 'depleted-ref',
        },
      ];
    }
    return [];
  }
}

class _TimedAdminInventory extends PagedBatchGateway {
  @override
  Future<List<Map<String, dynamic>>> categories() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return super.categories();
  }

  @override
  Future<List<Map<String, dynamic>>> ingredients() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return super.ingredients();
  }
}

class RemovalBatchGateway extends FakeInventoryAdminGateway {
  int removalCalls = 0;
  @override
  Future<void> removeBatchStock(
    String batchId,
    Map<String, dynamic> data,
  ) async {
    removalCalls++;
  }
}

class SavingCategoryGateway extends FakeInventoryAdminGateway {
  final savedCategories = <Map<String, dynamic>>[
    {
      'id': 'category',
      'name': 'Wholemeal Bread',
      'displayOrder': 1,
      'isActive': true,
      'sellingPrice': 5.5,
      'description': null,
      'shelfLifeHours': 24,
    },
  ];
  Completer<void>? pendingSave;
  int saveCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> categories() async => savedCategories
      .map((category) => Map<String, dynamic>.of(category))
      .toList();

  @override
  Future<void> saveCategory(Map<String, dynamic> data, {String? id}) async {
    saveCalls++;
    await pendingSave?.future;
    if (id == null) {
      savedCategories.add({'id': 'new-category', ...data});
    } else {
      final index = savedCategories.indexWhere(
        (category) => category['id'] == id,
      );
      savedCategories[index] = {...savedCategories[index], ...data};
    }
  }
}

class FakeRestockGateway implements RestockGateway {
  @override
  Future<RestockPreview> preview(String date) async => const RestockPreview(
    targetDate: '2026-11-13',
    desiredQuantities: [],
    shortages: [],
  );
  @override
  Future<Map<String, dynamic>> submit(RestockPreview preview) async => {};
  @override
  Future<List<Map<String, dynamic>>> list({
    required bool administrator,
  }) async => [
    {
      'id': 'request',
      'productionDate': '2026-11-13',
      'requesterUserId': 'manager',
      'status': 'PENDING',
      'cancellationReason': null,
      'items': [
        {
          'id': 'item',
          'ingredientId': 'ingredient',
          'ingredientName': 'Flour',
          'requestedGrams': 500,
          'receivedGrams': 0,
          'cancelledGrams': 0,
          'outstandingGrams': 500,
        },
      ],
    },
  ];
  @override
  Future<void> cancel(String requestId, String reason) async {}
}

Future<String> _bakeryToday() async => '2026-11-17';

class _BulkReceiptGateway extends FakeInventoryAdminGateway {
  final attempts = <List<Map<String, dynamic>>>[];

  @override
  Future<List<Map<String, dynamic>>> ingredients() async => [
    {
      'id': 'butter',
      'name': 'Unsalted Butter',
      'unit': 'KG',
      'referenceUnitCost': 25,
      'isActive': true,
    },
    {
      'id': 'flour',
      'name': 'Bread Flour',
      'unit': 'G',
      'referenceUnitCost': 0.03,
      'isActive': true,
    },
  ];

  @override
  Future<void> receiveBatches(List<Map<String, dynamic>> rows) async {
    attempts.add(rows);
  }
}

void main() {
  testWidgets('eligible category needs explicit named deletion confirmation', (
    tester,
  ) async {
    final gateway = DeletableCategoryGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: InventoryAdminScreen(bakeryToday: _bakeryToday, gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Category actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage category'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Wholemeal Bread?'), findsOneWidget);
    expect(gateway.deleted, isEmpty);
    await tester.tap(find.text('Delete category'));
    await tester.pumpAndSettle();
    expect(gateway.deleted, ['category']);
  });
  testWidgets('admin Inventory request timing with 2478 batch records', (
    tester,
  ) async {
    const delay = Duration(milliseconds: 20);
    final clock = tester.binding.clock;
    final before = clock.now();
    final oldLoad = () async {
      // The previous path awaited categories, ingredients, and bakery date.
      for (var i = 0; i < 3; i++) {
        await Future<void>.delayed(delay);
      }
      var downloaded = 0;
      for (var page = 1; ; page++) {
        await Future<void>.delayed(delay);
        final count = page < 50 ? 50 : 28;
        downloaded += count;
        if (count < 50) break;
      }
      return (downloaded, clock.now().difference(before));
    }();
    await tester.pump(const Duration(milliseconds: 1060));
    expect(await oldLoad, (2478, const Duration(milliseconds: 1060)));

    final gateway = _TimedAdminInventory();
    var dateReads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: InventoryAdminScreen(
          gateway: gateway,
          bakeryToday: () async {
            dateReads++;
            await Future<void>.delayed(delay);
            return _bakeryToday();
          },
        ),
      ),
    );
    final after = clock.now();
    await tester.pump(delay);
    expect(find.text('Wholemeal Bread'), findsNothing);
    await tester.pump(delay);
    expect(clock.now().difference(after), const Duration(milliseconds: 40));
    expect(find.text('Wholemeal Bread'), findsOneWidget);
    expect(dateReads, 0);
    expect(gateway.pagesRead, isEmpty);
    expect(gateway.lookups, isEmpty);
  });

  testWidgets(
    'manager Inventory skips batches and receives stock for the selected ingredient',
    (tester) async {
      final gateway = ManagerInventoryGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdminScreen(
            role: UserRole.bakeryManager,
            gateway: gateway,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Inventory'), findsOneWidget);
      expect(find.byType(Tab), findsNWidgets(2));
      expect(find.text('Batches'), findsNothing);
      await tester.tap(find.text('Ingredients'));
      await tester.pumpAndSettle();
      final restock = find.descendant(
        of: find
            .ancestor(
              of: find.text('Cheese Topping'),
              matching: find.byType(Card),
            )
            .first,
        matching: find.byTooltip('Restock ingredient'),
      );
      await tester.ensureVisible(restock);
      await tester.tap(restock);
      await tester.pumpAndSettle();
      expect(gateway.receipts, isEmpty);
      expect(
        tester
            .widget<ManagerRestockScreen>(find.byType(ManagerRestockScreen))
            .ingredientId,
        'cheese',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Received quantity (g)'),
        '500',
      );
      await tester.ensureVisible(find.text('Record batch'));
      await tester.tap(find.text('Record batch'));
      await tester.pumpAndSettle();
      expect(gateway.receipts.single['ingredientId'], 'cheese');
      expect(gateway.receipts.single['quantityGrams'], 500);
      expect(gateway.batchReads, 0);
    },
  );
  testWidgets('individual shortage receipt uses matching editable defaults', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ManagerRestockScreen(
          today: '2026-01-31',
          ingredientId: 'flour',
          suggestedGrams: 425,
          gateway: _BulkReceiptGateway(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bread Flour'), findsOneWidget);
    expect(find.text('425'), findsOneWidget);
    expect(find.text('30.00'), findsOneWidget);
    expect(find.text('2026-01-31'), findsOneWidget);
    expect(find.text('2026-02-28'), findsOneWidget);
    expect(find.text('NSK'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Received quantity (g)'),
      '500',
    );
    expect(find.text('500'), findsOneWidget);
  });
  testWidgets(
    'bulk receipt keeps shortage separate and prefills editable values',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(380, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final gateway = _BulkReceiptGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: BulkRestockScreen(
            today: '2026-01-31',
            neededGrams: const {'flour': 425, 'butter': 120},
            gateway: gateway,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final selectors = tester.widgetList<DropdownButtonFormField<String>>(
        find.byType(DropdownButtonFormField<String>),
      );
      expect(selectors.map((field) => field.initialValue), ['flour', 'butter']);
      expect(find.text('425 g needed'), findsOneWidget);
      expect(find.text('120 g needed'), findsOneWidget);
      final remove = find.byTooltip('Remove batch 2');
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.text('120 g needed'), findsNothing);
      final fields = find.byType(TextFormField);
      expect(
        tester.widget<TextFormField>(fields.at(0)).controller!.text,
        '425',
      );
      expect(find.text('30.00'), findsOneWidget);
      expect(find.text('2026-02-28'), findsOneWidget);
      expect(find.text('NSK'), findsOneWidget);
      await tester.enterText(fields.at(2), '2026-01-27');
      expect(find.text('2026-02-27'), findsOneWidget);
      await tester.enterText(fields.at(3), '2026-03-03');
      await tester.enterText(fields.at(2), '2026-01-28');
      expect(find.text('2026-03-03'), findsOneWidget);
      await tester.enterText(fields.at(0), '500');
      await tester.enterText(fields.at(4), '');
      await tester.ensureVisible(find.text('Save batches'));
      await tester.tap(find.text('Save batches'));
      await tester.pumpAndSettle();
      expect(
        gateway.attempts.single.single,
        containsPair('quantityGrams', 500.0),
      );
      expect(gateway.attempts.single.single, containsPair('source', null));
    },
  );
  test('received-date range includes both boundaries and one-day ranges', () {
    final range = DateTimeRange(
      start: DateTime(2026, 11, 1),
      end: DateTime(2026, 11, 10),
    );
    expect(receivedDateWithinRange('2026-11-01', range), isTrue);
    expect(receivedDateWithinRange('2026-11-10', range), isTrue);
    expect(receivedDateWithinRange('2026-10-31', range), isFalse);
    expect(receivedDateWithinRange('2026-11-11', range), isFalse);
    final oneDay = DateTimeRange(
      start: DateTime(2026, 11, 1),
      end: DateTime(2026, 11, 1),
    );
    expect(receivedDateWithinRange('2026-11-01', oneDay), isTrue);
    expect(receivedDateWithinRange('2026-11-02', oneDay), isFalse);
    expect(receivedDateWithinRange('2026-11-02', null), isTrue);
  });

  testWidgets(
    'manager batch removal requires explicit confirmation on narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = RemovalBatchGateway();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.2)),
            child: child!,
          ),
          home: InventoryAdminScreen(
            bakeryToday: _bakeryToday,
            gateway: gateway,
            role: UserRole.bakeryManager,
            batchManagement: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Remove stock'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(ListView).last, const Offset(0, -150));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove stock'));
      await tester.pumpAndSettle();
      expect(find.text('Remove batch stock'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.widgetWithText(TextField, 'Remove (g)'),
        '10',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Reason / note'),
        'Damaged',
      );
      await tester.tap(find.text('Review removal'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm stock removal?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(gateway.removalCalls, 0);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(gateway.removalCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('batch search and filters include later loaded pages', (
    tester,
  ) async {
    final gateway = PagedBatchGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: InventoryAdminScreen(
          bakeryToday: _bakeryToday,
          gateway: gateway,
          role: UserRole.bakeryManager,
          batchManagement: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(gateway.pagesRead, [1, 2]);
    expect(find.text('52 of 52 batches'), findsOneWidget);
    await tester.tap(find.text('Expired').first);
    await tester.pumpAndSettle();
    expect(find.text('1 of 52 batches'), findsOneWidget);
    expect(find.text('1,250.5 g remaining'), findsOneWidget);
    expect(find.text('RM28.00/kg'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search batches'),
      'SPECIAL-REF',
    );
    await tester.pumpAndSettle();
    expect(find.text('1 of 52 batches'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search batches'),
      'OTHER',
    );
    await tester.pumpAndSettle();
    expect(find.text('No matching batches.'), findsOneWidget);
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usable').first);
    await tester.pumpAndSettle();
    expect(find.text('50 of 52 batches'), findsOneWidget);
    await tester.tap(find.text('Depleted').first);
    await tester.pumpAndSettle();
    expect(find.text('1 of 52 batches'), findsOneWidget);
    expect(find.text('10 Nov 2026'), findsOneWidget);
  });

  testWidgets(
    'ingredient search, activity and low-stock filters use recorded stock',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdminScreen(
            bakeryToday: _bakeryToday,
            gateway: IngredientListGateway(),
            initialTab: 1,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 of 3 ingredients'), findsOneWidget);
      expect(find.text('Recorded stock: 1,250.5 g'), findsOneWidget);
      await tester.tap(find.text('Low stock').first);
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 ingredients'), findsOneWidget);
      expect(find.text('Cheese Topping'), findsOneWidget);
      await tester.tap(find.text('Inactive').first);
      await tester.pumpAndSettle();
      expect(find.text('No matching ingredients.'), findsOneWidget);
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Search ingredients'),
        'FLOUR',
      );
      await tester.pumpAndSettle();
      expect(find.text('2 of 3 ingredients'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear ingredient search'));
      await tester.pumpAndSettle();
      expect(find.text('3 of 3 ingredients'), findsOneWidget);
    },
  );

  testWidgets(
    'ingredient form cancels, reopens and saves once with keyboard inset',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = IngredientListGateway();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.2)),
            child: child!,
          ),
          home: InventoryAdminScreen(
            bakeryToday: _bakeryToday,
            gateway: gateway,
            initialTab: 1,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add ingredient'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Ingredient name'),
        'Unsaved Salt',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = FakeViewPadding.zero;
      gateway.pendingSave = Completer<void>();
      await tester.tap(find.text('Add ingredient'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved Salt'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextField, 'Ingredient name'),
        'New Salt',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pump();
      expect(gateway.saveCalls, 1);
      expect(find.text('Saving...'), findsOneWidget);
      gateway.pendingSave!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(gateway.saveCalls, 1);
      expect(gateway.items.last['name'], 'New Salt');
      expect(find.text('4 of 4 ingredients'), findsOneWidget);
      await tester.tap(find.text('Edit').first);
      await tester.pumpAndSettle();
      expect(find.text('Reference cost (RM/kg)'), findsOneWidget);
      expect(find.text('Low-stock level'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'category cancel and reopen with keyboard open keeps controllers valid',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = SavingCategoryGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdminScreen(
            bakeryToday: _bakeryToday,
            gateway: gateway,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add category'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Bread name'),
        'Unsaved Bun',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final moreSettings = find.text('More settings');
      await tester.scrollUntilVisible(
        moreSettings,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(moreSettings);
      await tester.pumpAndSettle();
      final position = find.widgetWithText(TextField, 'Position in the list');
      await tester.scrollUntilVisible(
        position,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(position, '7');
      expect(find.text('Save changes').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Add category'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved Bun'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(gateway.saveCalls, 0);
    },
  );

  testWidgets('category save runs once, refreshes, then edit can reopen', (
    tester,
  ) async {
    final gateway = SavingCategoryGateway()..pendingSave = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: InventoryAdminScreen(bakeryToday: _bakeryToday, gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add category'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Bread name'),
      'New Bun',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pump();
    expect(find.text('Saving...'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Save changes'), findsNothing);
    expect(gateway.saveCalls, 1);
    gateway.pendingSave!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(gateway.saveCalls, 1);
    expect(find.text('New Bun'), findsOneWidget);
    gateway.pendingSave = null;
    await tester.tap(find.byTooltip('Category actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit category'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Bread name'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Bread name'),
      'Renamed Bun',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(gateway.saveCalls, 2);
    expect(find.text('Renamed Bun'), findsOneWidget);
  });

  testWidgets('category search and status filter keep order and counts', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: InventoryAdminScreen(
          bakeryToday: _bakeryToday,
          gateway: FilterInventoryGateway(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 of 2 categories'), findsOneWidget);
    expect(find.text('RM 3.00'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search bread category'),
      'BUN',
    );
    await tester.pumpAndSettle();
    expect(find.text('2 of 2 categories'), findsOneWidget);
    await tester.tap(find.text('Inactive').first);
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 categories'), findsOneWidget);
    expect(find.text('Long Inactive Bun'), findsOneWidget);
    expect(find.text('Butter Sugar Bun'), findsNothing);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 categories'), findsOneWidget);
  });
  testWidgets('recipe editor fits long names with keyboard visible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    const ingredientId = 'ingredient-1';
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: const RecipeEditorScreen(
          categoryName: 'Butter Sugar Bun',
          ingredients: [
            {
              'id': ingredientId,
              'name': 'Very Long Imported Whole Grain Flour Ingredient Name',
              'isActive': true,
            },
          ],
          current: [
            {'ingredientId': ingredientId, 'gramsPerUnit': 50},
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.text('Very Long Imported Whole Grain Flour Ingredient Name'),
      findsOneWidget,
    );
    expect(find.text('Save recipe'), findsOneWidget);
    await tester.tap(
      find.text('Very Long Imported Whole Grain Flour Ingredient Name'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Search ingredient'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'category dependencies block deletion and pending plans block deactivation',
    (tester) async {
      final gateway = PagedBatchGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdminScreen(
            bakeryToday: _bakeryToday,
            gateway: gateway,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Category actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage category'));
      await tester.pumpAndSettle();
      expect(
        find.text('Wholemeal Bread needs to stay active for now'),
        findsOneWidget,
      );
      await tester.tap(find.text('View related activity'));
      await tester.pumpAndSettle();
      expect(find.text('Recipes: 1'), findsOneWidget);
      expect(find.text('Predictions: 1'), findsOneWidget);
      expect(find.text('Delete permanently'), findsNothing);
      expect(find.text('Deactivate'), findsNothing);
      expect(
        find.text('A saved prediction is still waiting for sales processing.'),
        findsOneWidget,
      );
      expect(
        find.text('A confirmed production plan is still pending.'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'T-INV-UI-01 [FR-INV-01, FR-INV-02]: admin catalogue and stock panels render',
    (tester) async {
      final gateway = PagedBatchGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdminScreen(
            bakeryToday: _bakeryToday,
            gateway: gateway,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wholemeal Bread'), findsOneWidget);
      await tester.tap(find.text('Ingredients'));
      await tester.pumpAndSettle();
      expect(find.text('Flour'), findsOneWidget);
      expect(find.text('Add ingredient'), findsOneWidget);
      expect(find.text('Batches'), findsNothing);
      expect(gateway.pagesRead, isEmpty);
      expect(gateway.lookups, isEmpty);
      await tester.tap(find.text('View batch history'));
      await tester.pumpAndSettle();
      expect(gateway.lookups, [('ingredient', null, 1)]);
      await tester.scrollUntilVisible(find.text('Load more batches'), 600);
      await tester.tap(find.text('Load more batches'));
      await tester.pumpAndSettle();
      expect(gateway.lookups.last, ('ingredient', null, 2));
      expect(find.byTooltip('Receive batch'), findsNothing);
      expect(find.byTooltip('Remove batch stock'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Find batch'), findsNothing);
      await tester.tap(find.byTooltip('Inventory shortcuts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stock & Expiry'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Stock & Expiry options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find batch'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'aabbccdd');
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(gateway.lookups.last, (null, 'aabbccdd', 1));
      expect(find.text('Expired'), findsOneWidget);
      expect(find.text('Depleted'), findsOneWidget);
    },
  );

  testWidgets('T-INV-UI-02 [FR-INV-02]: batch receipt cost remains editable', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: InventoryAdminScreen(
          bakeryToday: _bakeryToday,
          gateway: FakeInventoryAdminGateway(),
          role: UserRole.bakeryManager,
          batchManagement: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Remove stock'), findsOneWidget);
    await tester.tap(find.text('Restock'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Batch cost (MYR/kg)'),
      '4.50',
    );
    await tester.pumpAndSettle();
    expect(find.text('4.50'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('T-RST-UI-01 [EXT-RST-04]: linked batch cost remains editable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        home: RestockAdminScreen(
          role: UserRole.bakeryManager,
          restockGateway: FakeRestockGateway(),
          inventoryGateway: FakeInventoryAdminGateway(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Receive Batch'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextField, 'Batch cost (MYR/kg)'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Batch cost (MYR/kg)'),
      '4.50',
    );
    await tester.pumpAndSettle();
    expect(find.text('4.50'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
