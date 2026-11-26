import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fyp/features/home/presentation/role_navigation_controller.dart';

void main() {
  tearDown(RoleNavigationController.instance.clear);

  testWidgets(
    'persistent role navigation remains visible and highlights selection',
    (tester) async {
      var selected = -1;
      RoleNavigationController.instance.configure(
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(
            icon: Icon(Icons.auto_graph),
            label: 'Prediction',
          ),
        ],
        onSelected: (index) {
          selected = index;
          RoleNavigationController.instance.select(index);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => PersistentRoleNavigation(child: child!),
          home: const Scaffold(body: Text('Role page')),
        ),
      );
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Prediction'), findsOneWidget);
      await tester.tap(find.text('Prediction'));
      await tester.pump();
      expect(selected, 1);
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.selectedIndex, 1);
      expect(tester.takeException(), isNull);
      await tester.longPress(find.byIcon(Icons.auto_graph));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      RoleNavigationController.instance.clear();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Role page'), findsOneWidget);
    },
  );

  testWidgets(
    'navigation safe area does not cover page content on a small screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      RoleNavigationController.instance.configure(
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
        ],
        onSelected: (_) {},
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: PersistentRoleNavigation(
            child: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Text('Bottom content'),
              ),
            ),
          ),
        ),
      );
      final content = tester.getBottomRight(find.text('Bottom content'));
      final navigation = tester.getTopLeft(find.byType(NavigationBar));
      expect(content.dy, lessThanOrEqualTo(navigation.dy));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Android bottom inset is reserved once', (tester) async {
    RoleNavigationController.instance.configure(
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
      ],
      onSelected: (_) {},
    );
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 24, bottom: 24)),
        child: PersistentRoleNavigation(child: child!),
      ),
      home: const Scaffold(body: Align(
        alignment: Alignment.bottomCenter, child: Text('Last item'),
      )),
    ));
    await tester.pump();
    final bar = tester.getRect(find.byType(NavigationBar));
    expect(bar.height, 88); // The status-bar inset must not enlarge the bottom bar.
    expect(tester.getBottomRight(find.text('Last item')).dy,
        lessThanOrEqualTo(bar.top));
  });

  testWidgets('page scroll area meets navigation bar without beige inset', (tester) async {
    RoleNavigationController.instance.configure(
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
      ],
      onSelected: (_) {},
    );
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 24, bottom: 32)),
        child: PersistentRoleNavigation(child: child!),
      ),
      home: Scaffold(body: SafeArea(child: ListView(
        key: const Key('home-list'),
        padding: const EdgeInsets.only(bottom: 24),
        children: const [SizedBox(height: 1500, child: Align(
          alignment: Alignment.bottomCenter, child: Text('Last card'),
        ))],
      ))),
    ));
    await tester.pump();
    final viewport = tester.getRect(find.byKey(const Key('home-list')));
    final bar = tester.getRect(find.byType(NavigationBar));
    expect(viewport.bottom, bar.top);
    await tester.drag(find.byKey(const Key('home-list')), const Offset(0, -1400));
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(find.text('Last card')).dy, lessThan(bar.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('role bar follows login, subpage, back and logout', (tester) async {
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => PersistentRoleNavigation(child: child!),
      home: const Scaffold(body: Text('Sign In')),
    ));
    expect(find.byType(NavigationBar), findsNothing);

    RoleNavigationController.instance.configure(
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.model_training), label: 'Models'),
      ],
      onSelected: (_) {},
    );
    await tester.pump();
    expect(find.byType(NavigationBar), findsOneWidget);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.push(MaterialPageRoute<void>(builder: (_) =>
        const Scaffold(body: Text('Model Management'))));
    RoleNavigationController.instance.select(1);
    await tester.pumpAndSettle();
    expect(find.text('Model Management'), findsOneWidget);
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 1);
    navigator.pop();
    RoleNavigationController.instance.select(0);
    await tester.pumpAndSettle();
    RoleNavigationController.instance.clear();
    await tester.pumpAndSettle();
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
