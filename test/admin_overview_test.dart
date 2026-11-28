import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/core/network/api_client.dart';
import 'package:fyp/core/theme/bakery_theme.dart';
import 'package:fyp/features/home/presentation/admin_overview.dart';

class _OverviewApi implements ApiClient {
  _OverviewApi(this.covered);
  final int covered;

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Duration timeout = const Duration(seconds: 15),
  }) async => switch (path) {
    '/api/inventory/categories' => {
      'data': List.generate(10, (i) => {'id': 'category-$i', 'isActive': true}),
    },
    '/api/inventory/ingredients' => {
      'data': List.generate(16, (_) => {'isActive': true}),
    },
    '/api/admin/users?page=1&pageSize=50' => {
      'data': List.generate(
        3,
        (i) => {
          'userId': 'user-$i',
          'createdAt': '2026-11-26',
          'profileStatus': 'COMPLETE',
          'accountStatus': 'ACTIVE',
        },
      ),
      'pagination': {'page': 1, 'pageSize': 50, 'total': 3},
    },
    '/api/admin/models/active-summary' => {
      'data': {
        'activeModelCount': covered,
        'usableCategoryIds': List.generate(covered, (i) => 'category-$i'),
      },
    },
    '/api/admin/models/categories' => {
      'data': List.generate(
        10,
        (i) => {
          'id': 'category-$i',
          'name': 'Bread $i',
          'displayOrder': i,
          'eligibleHistoryDays': i < covered ? 30 : 18,
        },
      ),
    },
    _ when path.endsWith('/recipe') => {
      'data': [
        {'gramsPerUnit': 10},
      ],
    },
    _ => throw StateError('Unexpected request $path'),
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final covered in [8, 10]) {
    testWidgets(
      'model coverage and active overview at 320 px ($covered covered)',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        Set<String>? reviewed;
        await tester.pumpWidget(
          MaterialApp(
            theme: BakeryTheme.light,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: AdminOverview(
                  apiClient: _OverviewApi(covered),
                  open: (_) {},
                  refreshToken: 0,
                  reviewModels: (ids) => reviewed = ids,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (covered == 8) {
          expect(
            find.text('2 categories are still collecting sales history.'),
            findsOneWidget,
          );
        }
        final headline = find.text(
          covered == 8
              ? '8 of 10 bread categories have an active model'
              : 'All bread categories have an active model',
        );
        expect(headline, findsOneWidget);
        expect(
          tester.getTopLeft(headline).dy,
          lessThan(tester.getTopLeft(find.text('Overview')).dy),
        );
        expect(find.text('16'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        if (covered == 8) {
          await tester.tap(find.text('View model status'));
          expect(reviewed, {'category-8', 'category-9'});
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
