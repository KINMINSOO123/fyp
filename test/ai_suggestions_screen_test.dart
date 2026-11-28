import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/core/theme/bakery_theme.dart';
import 'package:fyp/features/administration/data/ai_suggestions_service.dart';
import 'package:fyp/features/administration/presentation/ai_suggestions_screen.dart';
import 'package:image/image.dart' as image;

class _Gateway implements AiSuggestionsGateway {
  final pending = Completer<List<AiBreadSuggestion>>();
  int calls = 0;
  @override
  Future<List<AiBreadSuggestion>> generate(
    String description, {
    String? photoJpeg,
  }) {
    calls++;
    return pending.future;
  }
}

class _PhotoGateway implements AiSuggestionsGateway {
  final attempts = <(String, String?)>[];
  @override
  Future<List<AiBreadSuggestion>> generate(
    String description, {
    String? photoJpeg,
  }) async {
    attempts.add((description, photoJpeg));
    if (attempts.length == 1) throw StateError('Temporary failure');
    return const [];
  }
}

void main() {
  testWidgets(
    'photo generation retry keeps the selected image and optional notes',
    (tester) async {
      final gateway = _PhotoGateway();
      await tester.pumpWidget(
        MaterialApp(
          home: AiSuggestionsScreen(
            gateway: gateway,
            pickPhoto: () async =>
                image.encodePng(image.Image(width: 640, height: 480)),
          ),
        ),
      );
      await tester.tap(find.text('Add photo'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Less sweet');
      await tester.tap(find.text('Generate suggestions'));
      await tester.pumpAndSettle();
      expect(find.text('Less sweet'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(gateway.attempts, hasLength(2));
      expect(gateway.attempts.last, gateway.attempts.first);
      expect(gateway.attempts.first.$2, isNotEmpty);
    },
  );

  testWidgets(
    'administrator reviews draft recipes without duplicate requests',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = _Gateway();
      await tester.pumpWidget(
        MaterialApp(
          theme: BakeryTheme.light,
          home: AiSuggestionsScreen(gateway: gateway),
        ),
      );
      expect(find.textContaining('trial baking'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'Suggest a bun similar to Coconut Bun',
      );
      await tester.tap(find.text('Generate suggestions'));
      await tester.pump();
      expect(gateway.calls, 1);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final generateButton = find.byWidgetPredicate(
        (widget) => widget is FilledButton,
      );
      expect(tester.widget<FilledButton>(generateButton).onPressed, isNull);
      gateway.pending.complete(const [
        AiBreadSuggestion(
          name: 'Pandan Bun',
          description: 'Soft fragrant bun',
          reason: 'Fits the bakery catalogue',
          recipe: [
            AiRecipeIngredient(
              name: 'Pandan paste',
              gramsPerBread: 5,
              availability: 'NOT_IN_INVENTORY',
              availableGrams: 0,
            ),
          ],
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Pandan Bun'), findsOneWidget);
      expect(find.text('Draft suggestions (1)'), findsOneWidget);
      expect(find.text('1 new'), findsOneWidget);
      expect(find.text('Pandan paste'), findsNothing);
      await tester.ensureVisible(find.text('Recipe - 1 ingredient'));
      await tester.tap(find.text('Recipe - 1 ingredient'));
      await tester.pumpAndSettle();
      expect(find.text('Pandan paste'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
      expect(gateway.calls, 1);
    },
  );
}
