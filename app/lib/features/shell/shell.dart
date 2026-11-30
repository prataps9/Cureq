import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';

class _Dest {
  const _Dest(
    this.path,
    this.label,
    this.icon,
    this.selectedIcon, {
    this.adminOnly = false,
    this.short,
  });
  final String path;
  final String label;
  final String? short; // label for the cramped phone bottom bar
  final IconData icon;
  final IconData selectedIcon;
  final bool adminOnly;
}

const _all = [
  _Dest(
    '/dashboard',
    'Dashboard',
    Icons.dashboard_outlined,
    Icons.dashboard,
    adminOnly: true,
  ),
  _Dest(
    '/queue',
    'Queue',
    Icons.format_list_numbered,
    Icons.format_list_numbered,
  ),
  _Dest(
    '/appointments',
    'Appointments',
    Icons.event_outlined,
    Icons.event,
    short: 'Bookings',
  ),
  _Dest('/patients', 'Patients', Icons.people_outline, Icons.people),
  _Dest(
    '/billing',
    'Billing',
    Icons.receipt_long_outlined,
    Icons.receipt_long,
    adminOnly: true,
  ),
  _Dest(
    '/orders',
    'Pharmacy & Lab',
    Icons.medication_outlined,
    Icons.medication,
    adminOnly: true,
  ),
  _Dest(
    '/reminders',
    'Reminders',
    Icons.notifications_outlined,
    Icons.notifications,
    adminOnly: true,
  ),
  _Dest(
    '/clinic',
    'Clinic',
    Icons.local_hospital_outlined,
    Icons.local_hospital,
    adminOnly: true,
  ),
  _Dest('/settings', 'Settings', Icons.settings_outlined, Icons.settings),
];

/// Adaptive scaffold: bottom bar on phones, rail on tablets, extended rail on desktop.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final admin = session.user?.isAdmin ?? false;
    final dests = _all.where((d) => admin || !d.adminOnly).toList();
    var index = dests.indexWhere((d) => location.startsWith(d.path));
    if (index < 0) index = 0;
    final width = MediaQuery.sizeOf(context).width;

    void go(int i) => context.go(dests[i].path);

    if (width >= 700) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              NavigationRail(
                extended: width >= 1100,
                selectedIndex: index,
                onDestinationSelected: go,
                labelType: width >= 1100
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: _Brand(compact: width < 1100),
                ),
                trailing: Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: const _UserTile(),
                    ),
                  ),
                ),
                destinations: [
                  for (final d in dests)
                    NavigationRailDestination(
                      icon: Icon(d.icon),
                      selectedIcon: Icon(d.selectedIcon),
                      label: Text(d.label),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: child),
            ],
          ),
        ),
      );
    }

    // Phones: first 4 destinations + "More".
    final primary = dests.length > 5 ? dests.take(4).toList() : dests;
    final hasMore = dests.length > 5;
    final onMore = hasMore && index >= 4;
    return Scaffold(
      body: SafeArea(bottom: false, child: child),
      bottomNavigationBar: NavigationBar(
        selectedIndex: onMore
            ? primary.length
            : index.clamp(0, primary.length - 1),
        onDestinationSelected: (i) {
          if (hasMore && i == primary.length) {
            _showMore(context, dests.skip(4).toList());
          } else {
            go(i);
          }
        },
        destinations: [
          for (final d in primary)
            NavigationDestination(
              icon: Icon(d.icon),
              selectedIcon: Icon(d.selectedIcon),
              label: d.short ?? d.label,
            ),
          if (hasMore)
            const NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
        ],
      ),
    );
  }

  void _showMore(BuildContext context, List<_Dest> rest) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (c) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final d in rest)
            ListTile(
              leading: Icon(d.icon),
              title: Text(d.label),
              onTap: () {
                Navigator.pop(c);
                context.go(d.path);
              },
            ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.compact});
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.monitor_heart, color: c, size: 28),
        if (!compact) ...[
          const SizedBox(width: 8),
          Text(
            'CureQ',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: c,
            ),
          ),
        ],
      ],
    );
  }
}

class _UserTile extends ConsumerWidget {
  const _UserTile();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user;
    if (user == null) return const SizedBox.shrink();
    return Tooltip(
      message: '${user.name} · ${titleCase(user.role)}',
      child: CircleAvatar(radius: 16, child: Text(initials(user.name))),
    );
  }
}

/// Standard page frame: title row + scrolling body, used by every feature page.
class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.title,
    required this.child,
    this.actions,
    this.maxWidth = 1100,
  });
  final String title;
  final Widget child;
  final List<Widget>? actions;
  final double maxWidth;
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              ...?actions,
            ],
          ),
        ),
        Expanded(
          child: Constrained(maxWidth: maxWidth, child: child),
        ),
      ],
    );
  }
}
