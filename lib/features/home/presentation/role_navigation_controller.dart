import 'package:flutter/material.dart';

class RoleNavigationState {
  const RoleNavigationState({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
  });
  final int selectedIndex;
  final List<NavigationDestination> destinations;
  final ValueChanged<int> onSelected;
}

class RoleNavigationController {
  RoleNavigationController._();
  static final instance = RoleNavigationController._();
  final state = ValueNotifier<RoleNavigationState?>(null);

  void configure({
    required List<NavigationDestination> destinations,
    required ValueChanged<int> onSelected,
  }) {
    state.value = RoleNavigationState(
      selectedIndex: 0,
      destinations: destinations,
      onSelected: onSelected,
    );
  }

  void select(int index) {
    final current = state.value;
    if (current == null || current.selectedIndex == index) return;
    state.value = RoleNavigationState(
      selectedIndex: index,
      destinations: current.destinations,
      onSelected: current.onSelected,
    );
  }

  void clear() => state.value = null;
}

class PersistentRoleNavigation extends StatefulWidget {
  const PersistentRoleNavigation({required this.child, super.key});
  final Widget child;

  @override
  State<PersistentRoleNavigation> createState() => _PersistentRoleNavigationState();
}

class _PersistentRoleNavigationState extends State<PersistentRoleNavigation> {
  late final OverlayEntry _entry = OverlayEntry(builder: _buildShell);

  @override
  void didUpdateWidget(covariant PersistentRoleNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);

  Widget _buildShell(BuildContext context) =>
      ValueListenableBuilder<RoleNavigationState?>(
        valueListenable: RoleNavigationController.instance.state,
        builder: (context, navigation, _) {
          return Column(
            children: [
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: navigation != null,
                  child: widget.child,
                ),
              ),
              if (navigation != null)
                MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: NavigationBar(
                    height: 64,
                    selectedIndex: navigation.selectedIndex,
                    onDestinationSelected: navigation.onSelected,
                    labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                    destinations: navigation.destinations,
                  ),
                ),
            ],
          );
        },
      );
}
