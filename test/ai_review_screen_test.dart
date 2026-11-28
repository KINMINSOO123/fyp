import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/administration/data/ai_suggestions_service.dart';
import 'package:fyp/features/administration/presentation/ai_review_screen.dart';
import 'package:image/image.dart' as image;

class _ReviewGateway implements AiReviewGateway {
  Map<String, dynamic>? saved;
  @override
  Future<Map<String, dynamic>> catalogue() async => {
    'categories': [
      {'id': 'bread-1', 'name': 'Coconut Bun', 'displayOrder': 1},
    ],
    'ingredients': [
      {'id': 'flour-1', 'name': 'Flour', 'isActive': true, 'unit': 'KG'},
    ],
  };
  @override
  Future<void> create(Map<String, dynamic> payload) async {
    saved = payload;
  }
}

class _LongNameGateway extends _ReviewGateway {
  @override
  Future<Map<String, dynamic>> catalogue() async => {
    'categories': <Map<String, dynamic>>[],
    'ingredients': [
      {
        'id': 'flour-1',
        'name': 'Premium Extra Fine Whole Grain Bakery Flour',
        'isActive': true,
        'unit': 'KG',
      },
    ],
  };
}

class _RetryPhotoGateway extends _ReviewGateway {
  final attempts = <Map<String, dynamic>>[];

  @override
  Future<void> create(Map<String, dynamic> payload) async {
    attempts.add(payload);
    if (attempts.length == 1) throw StateError('Connection dropped');
    await super.create(payload);
  }
}

void main() {
  testWidgets('photo and edits survive an unsuccessful save and reuse its ID', (
    tester,
  ) async {
    final gateway = _RetryPhotoGateway();
    final photo = image.encodeJpg(image.Image(width: 8, height: 8));
    const draft = AiBreadSuggestion(
      name: 'Pandan Bun',
      description: 'Soft bun',
      reason: 'Fits the bakery',
      recipe: [
        AiRecipeIngredient(
          name: 'Flour',
          gramsPerBread: 65,
          availability: 'AVAILABLE',
          availableGrams: 500,
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => AiReviewScreen(
                  draft: draft,
                  photo: photo,
                  reviewService: gateway,
                ),
              ),
            ),
            child: const Text('Open review'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Edited Bun',
    );
    await tester.tap(find.text('Save bread'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm and add'));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Edited Bun'), findsOneWidget);
    await tester.tap(find.text('Try saving again'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm and add'));
    await tester.pumpAndSettle();
    expect(gateway.attempts, hasLength(2));
    expect(gateway.attempts.last, gateway.attempts.first);
    expect(base64Decode(gateway.saved!['photoJpeg'] as String), photo);
  });

  testWidgets(
    'compact ingredient keeps edits after undo on a narrow keyboard layout',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final gateway = _LongNameGateway();
      const draft = AiBreadSuggestion(
        name: 'Pandan Bun',
        description: 'Soft bun',
        reason: 'Fits the bakery',
        recipe: [
          AiRecipeIngredient(
            name: 'Premium Extra Fine Whole Grain Bakery Flour',
            gramsPerBread: 0.6,
            availability: 'AVAILABLE',
            availableGrams: 500,
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: AiReviewScreen(draft: draft, reviewService: gateway),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Edit'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, -220));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.widgetWithText(TextField, 'Grams per bread'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, -180));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Grams per bread'),
        '0.75',
      );
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.textContaining('0.75 g per bread'), findsOneWidget);
      await tester.tap(
        find.byTooltip('Remove Premium Extra Fine Whole Grain Bakery Flour'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.textContaining('0.75 g per bread'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'review reuses existing ingredient and requires new confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _ReviewGateway();
      const draft = AiBreadSuggestion(
        name: 'Pandan Bun',
        description: 'Soft bun',
        reason: 'Fits the bakery',
        recipe: [
          AiRecipeIngredient(
            name: 'Flour',
            gramsPerBread: 65,
            availability: 'AVAILABLE',
            availableGrams: 500,
          ),
          AiRecipeIngredient(
            name: 'Pandan paste',
            gramsPerBread: 5,
            availability: 'NOT_IN_INVENTORY',
            availableGrams: 0,
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AiReviewScreen(draft: draft, reviewService: gateway),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 registered, 1 new ingredients'), findsOneWidget);
      expect(find.textContaining('grams per one bread'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('I confirm this new ingredient'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Create new'), findsWidgets);
      expect(find.text('I confirm this new ingredient'), findsOneWidget);
      await tester.tap(find.text('Save bread'));
      await tester.pumpAndSettle();
      expect(
        find.text('Check ingredient selection, grams and confirmations.'),
        findsWidgets,
      );
      expect(find.text('I confirm this new ingredient'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(gateway.saved, isNull);
    },
  );
}
