import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/leftovers/data/leftover_service.dart';
import 'package:fyp/features/leftovers/domain/leftover_models.dart';
import 'package:fyp/features/leftovers/presentation/charity_partners_screen.dart';

class _Partners implements CharityAdminGateway {
  final rows = <CharityPartner>[
    const CharityPartner(
      id: 'a',
      name: 'A closed charity',
      contactInfo: null,
      isActive: false,
    ),
    const CharityPartner(
      id: 'z',
      name: 'Zebra Charity',
      contactInfo: null,
      isActive: true,
    ),
    const CharityPartner(
      id: 'b',
      name: 'Birch Charity',
      contactInfo: 'Contact: Sam',
      isActive: true,
    ),
  ];
  int saves = 0;

  @override
  Future<List<CharityPartner>> list() async => rows;

  @override
  Future<void> save({
    String? id,
    required String name,
    required String? contactInfo,
    required bool isActive,
  }) async {
    saves++;
    rows.removeWhere((row) => row.id == id);
    rows.add(
      CharityPartner(
        id: id ?? 'new',
        name: name,
        contactInfo: contactInfo,
        isActive: isActive,
      ),
    );
  }
}

void main() {
  testWidgets('sorts partners and saves edits with the keyboard open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final gateway = _Partners();
    await tester.pumpWidget(
      MaterialApp(home: CharityPartnersScreen(gateway: gateway)),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Birch Charity')).dy,
      lessThan(tester.getTopLeft(find.text('Zebra Charity')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Zebra Charity')).dy,
      lessThan(tester.getTopLeft(find.text('A closed charity')).dy),
    );
    await tester.tap(find.text('Birch Charity'));
    await tester.pumpAndSettle();
    expect(find.text('Edit charity partner'), findsOneWidget);
    expect(find.text('13/120'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Partner name'),
      'Birch Community',
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('Save changes')).dy, lessThan(340));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Save changes'));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(gateway.saves, 1);
    expect(find.text('Birch Community'), findsOneWidget);
    expect(find.text('Partner updated'), findsOneWidget);
  });

  testWidgets('empty list offers add and validates the partner name', (
    tester,
  ) async {
    final gateway = _Partners()..rows.clear();
    await tester.pumpWidget(
      MaterialApp(home: CharityPartnersScreen(gateway: gateway)),
    );
    await tester.pumpAndSettle();
    expect(find.text('No charity partners yet'), findsOneWidget);
    await tester.tap(find.text('Add partner'));
    await tester.pumpAndSettle();
    expect(find.text('Add charity partner'), findsOneWidget);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a partner name.'), findsOneWidget);
    expect(gateway.saves, 0);
  });
}
