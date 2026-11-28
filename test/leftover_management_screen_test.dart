import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/leftovers/data/leftover_service.dart';
import 'package:fyp/features/leftovers/domain/leftover_models.dart';
import 'package:fyp/features/leftovers/presentation/leftover_management_screen.dart';
import 'package:fyp/features/profile/domain/user_profile.dart';

class _Gateway implements LeftoverGateway {
  int donationCalls = 0;
  int wasteCalls = 0;
  int handoverCalls = 0;
  String? handoverStatus;
  int remaining = 12;

  @override
  Future<LeftoverDay> list({String? date}) async => LeftoverDay(
    date: date ?? '2026-11-17',
    bakeryToday: '2026-11-17',
    items: [
      LeftoverRow(
        dailyResultId: 'result-1',
        breadCategoryName: 'Mexican Coffee Bun',
        leftover: 13,
        donated: 12 - remaining,
        wasted: 1,
        remainingUnallocated: remaining,
      ),
      const LeftoverRow(
        dailyResultId: 'result-2',
        breadCategoryName: 'Red Bean Bun',
        leftover: 0,
        donated: 0,
        wasted: 0,
        remainingUnallocated: 0,
      ),
    ],
  );

  @override
  Future<List<CharityPartner>> activeCharities() async => [
    const CharityPartner(
      id: 'charity-1',
      name: 'Community Kitchen',
      contactInfo: null,
      isActive: true,
    ),
  ];

  @override
  Future<List<DonationRow>> donations(String date, {int page = 1}) async => [
    const DonationRow(
      id: 'legacy',
      charityPartnerName: 'Community Kitchen',
      quantity: 2,
      status: 'PENDING',
    ),
  ];

  @override
  Future<List<WasteRow>> waste(String date, {int page = 1}) async => [
    const WasteRow(
      dailyResultId: 'result-1',
      quantity: 1,
      reason: 'Expired',
      notes: 'Package note',
    ),
  ];

  @override
  Future<void> donate(
    String resultId,
    int quantity,
    String charityId,
    String? notes,
  ) async {
    donationCalls++;
    remaining -= quantity;
  }

  @override
  Future<void> recordWaste(
    String resultId,
    int quantity,
    String reason,
    String? notes,
  ) async {
    wasteCalls++;
    remaining -= quantity;
  }

  @override
  Future<void> advanceDonation(String donationId, String status) async {
    handoverCalls++;
    handoverStatus = status;
  }
}

void main() {
  testWidgets('past-day bread is history, never offered for allocation', (
    tester,
  ) async {
    final gateway = _Gateway();
    await tester.pumpWidget(
      MaterialApp(
        home: LeftoverManagementScreen(
          role: UserRole.bakeryManager,
          gateway: gateway,
          initialDate: '2026-11-16',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unallocated (historical)'), findsOneWidget);
    expect(find.textContaining('Bread is no longer available'), findsOneWidget);
    expect(find.text('Donate'), findsNothing);
    expect(find.text('Dispose'), findsNothing);
  });

  testWidgets('disposal form fits a narrow phone with enlarged text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final gateway = _Gateway();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 640),
            textScaler: TextScaler.linear(1.3),
          ),
          child: LeftoverManagementScreen(
            role: UserRole.bakeryManager,
            gateway: gateway,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Dispose'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Dispose'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dispose'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Confirm disposal'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('new donation submits once and refreshes the available balance', (
    tester,
  ) async {
    final gateway = _Gateway();
    await tester.pumpWidget(
      MaterialApp(
        home: LeftoverManagementScreen(
          role: UserRole.bakeryManager,
          gateway: gateway,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Donate'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Donate'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '4');
    await tester.tap(find.text('Active charity'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Community Kitchen').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text(
        'Confirm that these bread units have been handed over to the selected charity.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Confirm Donation'));
    await tester.pumpAndSettle();
    expect(gateway.donationCalls, 1);
    expect(gateway.remaining, 8);
    expect(gateway.handoverCalls, 0);
  });

  testWidgets(
    'leftover filters leave totals unchanged and legacy handover completes',
    (tester) async {
      final gateway = _Gateway();
      await tester.pumpWidget(
        MaterialApp(
          home: LeftoverManagementScreen(
            role: UserRole.bakeryManager,
            gateway: gateway,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 of 2 categories'), findsOneWidget);
      expect(find.text('12'), findsWidgets);
      await tester.tap(find.text('All').first);
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 categories'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Search bread category'),
        'RED BEAN',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 of 2 categories'), findsOneWidget);
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('History'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('Donations \u00b7 0 units'), findsOneWidget);
      expect(find.text('Disposals \u00b7 1 unit'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Pending'), findsOneWidget);
      expect(find.text('To allocate'), findsNothing);
      expect(find.text('Package note'), findsNothing);
      await tester.ensureVisible(find.text('View note'));
      await tester.tap(find.text('View note'));
      await tester.pumpAndSettle();
      expect(find.text('Package note'), findsOneWidget);
      await tester.ensureVisible(find.text('Confirm handover').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm handover').first);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'Confirm that these bread units have been handed over',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Confirm handover').last);
      await tester.pumpAndSettle();
      expect(gateway.handoverCalls, 1);
      expect(gateway.handoverStatus, 'COMPLETED');
    },
  );
}
