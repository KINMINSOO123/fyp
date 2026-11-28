import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/core/network/api_exception.dart';
import 'package:fyp/features/inventory/presentation/category_form_screen.dart';
import 'package:fyp/features/inventory/presentation/ingredient_form_screen.dart';
import 'package:image/image.dart' as image;

void main() {
  testWidgets(
    'occupied bread position shows inline and keeps the edited name',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CategoryFormScreen(
            initialOrder: 2,
            existing: const {'id': 'bun', 'name': 'Original bun'},
            save: (_, _) async => throw const ApiException(
              statusCode: 409,
              code: 'CATEGORY_POSITION_CONFLICT',
              message: 'Position conflict',
            ),
            errorMessage: (_) => 'Position conflict',
          ),
        ),
      );
      final name = find.widgetWithText(TextField, 'Bread name');
      await tester.enterText(name, 'Edited bun');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This position is already in use. Choose a different position.',
        ),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(name).controller!.text, 'Edited bun');
      await tester.enterText(
        find.widgetWithText(TextField, 'Position in the list'),
        '8',
      );
      await tester.pump();
      expect(find.text('Position in the list'), findsOneWidget);
    },
  );

  testWidgets(
    'ingredient deletion confirms the name and shows backend blockers',
    (tester) async {
      final deleted = <String>[];
      final saved = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: IngredientFormScreen(
            existing: const {'id': 'flour', 'name': 'Bread Flour'},
            deleteUnused: (id) async {
              deleted.add(id);
              return {
                'deleted': false,
                'recipeCount': 2,
                'batchHistory': true,
                'canDeactivate': true,
              };
            },
            save: (data, _) async => saved.add(data),
            errorMessage: (_) => 'Unable to save.',
          ),
        ),
      );
      final delete = find.text('Delete ingredient');
      await tester.scrollUntilVisible(
        delete,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(find.text('Delete Bread Flour?'), findsOneWidget);
      expect(deleted, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete ingredient'));
      await tester.pumpAndSettle();
      expect(deleted, ['flour']);
      expect(find.textContaining('Used in 2 bread recipes'), findsOneWidget);
      expect(
        find.textContaining('This ingredient has stock batch history'),
        findsOneWidget,
      );
      await tester.tap(find.text('Deactivate ingredient'));
      await tester.pumpAndSettle();
      expect(saved.single['isActive'], false);
    },
  );

  testWidgets(
    'photo upload retry keeps the category edits and resized preview',
    (tester) async {
      final submissions = <Map<String, dynamic>>[];
      final selected = image.encodePng(image.Image(width: 800, height: 600));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => CategoryFormScreen(
                        initialOrder: 1,
                        existing: const {
                          'id': 'category',
                          'name': 'Original bun',
                          'hasPhoto': true,
                        },
                        pickPhoto: () async => selected,
                        save: (data, id) async {
                          expect(id, 'category');
                          submissions.add(data);
                          if (submissions.length == 1) {
                            throw StateError('Could not upload the photo.');
                          }
                        },
                        errorMessage: (_) => 'Could not upload the photo.',
                      ),
                    ),
                  ),
                  child: const Text('Open category'),
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('Open category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change photo'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Bread name'),
        'Edited bun',
      );
      tester.testTextInput.hide();
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Could not upload the photo.'), findsOneWidget);
      expect(find.text('Edited bun'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(submissions, hasLength(2));
      expect(submissions.last, submissions.first);
      final jpeg = base64Decode(submissions.last['photoJpeg'] as String);
      final thumbnail = image.decodeJpg(jpeg)!;
      expect(thumbnail.width, thumbnail.height);
      expect(thumbnail.width, lessThanOrEqualTo(512));
      expect(jpeg.length, lessThanOrEqualTo(61440));
      expect(find.text('Edit bread'), findsNothing);
    },
  );
}
