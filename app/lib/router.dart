import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/providers.dart';
import 'features/appointments/appointments_page.dart';
import 'features/auth/login_page.dart';
import 'features/billing/billing_page.dart';
import 'features/clinic/clinic_page.dart';
import 'features/dashboard/dashboard_page.dart';
import 'features/orders/orders_page.dart';
import 'features/patients/patients_page.dart';
import 'features/queue/queue_page.dart';
import 'features/reminders/reminders_page.dart';
import 'features/settings/settings_page.dart';
import 'features/shell/shell.dart';

class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref ref) {
    ref.listen(
      sessionProvider.select((s) => s.status),
      (_, _) => notifyListeners(),
    );
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);

  String home() =>
      ref.read(sessionProvider).user?.isAdmin == true ? '/dashboard' : '/queue';

  return GoRouter(
    initialLocation: '/queue',
    refreshListenable: refresh,
    redirect: (context, state) {
      final status = ref.read(sessionProvider).status;
      final loc = state.matchedLocation;
      if (status == AuthStatus.booting) {
        return loc == '/splash' ? null : '/splash';
      }
      if (status == AuthStatus.signedOut) {
        return loc == '/login' ? null : '/login';
      }
      if (loc == '/login' || loc == '/splash' || loc == '/') return home();
      // Admin-only areas.
      final admin = ref.read(sessionProvider).user?.isAdmin == true;
      if (!admin &&
          const [
            '/dashboard',
            '/billing',
            '/orders',
            '/clinic',
            '/reminders',
          ].contains(loc)) {
        return home();
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (_, _) =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
      GoRoute(path: '/login', builder: (_, _) => const LoginPage()),
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/dashboard', builder: (_, _) => const DashboardPage()),
          GoRoute(path: '/queue', builder: (_, _) => const QueuePage()),
          GoRoute(
            path: '/appointments',
            builder: (_, _) => const AppointmentsPage(),
          ),
          GoRoute(path: '/patients', builder: (_, _) => const PatientsPage()),
          GoRoute(path: '/billing', builder: (_, _) => const BillingPage()),
          GoRoute(path: '/orders', builder: (_, _) => const OrdersPage()),
          GoRoute(path: '/clinic', builder: (_, _) => const ClinicPage()),
          GoRoute(path: '/reminders', builder: (_, _) => const RemindersPage()),
          GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
        ],
      ),
    ],
  );
});
