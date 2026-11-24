import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/inventory/data/inventory_admin_service.dart';
import 'package:fyp/features/inventory/data/restock_service.dart';
import 'package:fyp/features/inventory/presentation/inventory_admin_screen.dart';
import 'package:fyp/features/inventory/presentation/recipe_editor_screen.dart';
import 'package:fyp/features/inventory/presentation/restock_admin_screen.dart';
import 'package:fyp/features/profile/domain/user_profile.dart';

class FakeInventoryAdminGateway implements InventoryAdminGateway {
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

class PagedBatchGateway extends FakeInventoryAdminGateway {
  final pagesRead = <int>[];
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

void main() {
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
            initialTab: 2,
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
          initialTab: 2,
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
        find.widgetWithText(TextField, 'Name'),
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
        find.widgetWithText(TextField, 'Name'),
        'New Salt',
      );
      await tester.tap(find.text('Save'));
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
      expect(find.text('Reorder threshold (g)'), findsOneWidget);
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
        find.widgetWithText(TextField, 'Name'),
        'Unsaved Bun',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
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
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'New Bun');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Saving...'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Save'), findsNothing);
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
    expect(find.widgetWithText(TextField, 'Name'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Renamed Bun',
    );
    await tester.tap(find.text('Save'));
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
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdminScreen(
            bakeryToday: _bakeryToday,
            gateway: FakeInventoryAdminGateway(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Category actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage category'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Used categories cannot be permanently deleted'),
        findsOneWidget,
      );
      await tester.tap(find.text('View linked records'));
      await tester.pumpAndSettle();
      expect(find.text('Recipes: 1'), findsOneWidget);
      expect(find.text('Predictions: 1'), findsOneWidget);
      expect(find.text('Delete permanently'), findsNothing);
      final deactivate = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Deactivate'),
      );
      expect(deactivate.onPressed, isNull);
      expect(
        find.textContaining('unprocessed confirmed decision'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'T-INV-UI-01 [FR-INV-01, FR-INV-02]: admin catalogue and stock panels render',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdminScreen(
            bakeryToday: _bakeryToday,
            gateway: FakeInventoryAdminGateway(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wholemeal Bread'), findsOneWidget);
      await tester.tap(find.text('Ingredients'));
      await tester.pumpAndSettle();
      expect(find.text('Flour'), findsOneWidget);
      expect(find.text('Add ingredient'), findsOneWidget);
      await tester.tap(find.text('Batches'));
      await tester.pumpAndSettle();
      expect(find.text('10 Nov 2026'), findsOneWidget);
      expect(find.byTooltip('Receive batch'), findsNothing);
      expect(find.byTooltip('Remove batch stock'), findsNothing);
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
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batches'));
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
