import 'package:cureq_app/core/api.dart';
import 'package:cureq_app/core/providers.dart';
import 'package:cureq_app/main.dart';
import 'package:flutter/widgets.dart' show EditableText, Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Serves canned responses so the whole signed-in flow runs without a backend.
class FakeApi extends ApiClient {
  FakeApi() : super(baseUrl: 'http://test');
  final calls = <String>[];

  @override
  Future<dynamic> post(String path, {Object? body}) async {
    calls.add('POST $path');
    if (path == '/auth/login') {
      if ((body as Map)['password'] != 'secret') {
        throw ApiException('Invalid credentials.', status: 400);
      }
      return {
        'token': 't',
        'user': {'id': 'u1', 'role': 'CLINIC_ADMIN', 'name': 'Dr Admin'},
      };
    }
    throw ApiException('unexpected $path');
  }

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    calls.add('GET $path');
    switch (path) {
      case '/auth/me':
        return {
          'user': {
            'id': 'u1',
            'name': 'Dr Admin',
            'role': 'CLINIC_ADMIN',
            'email': 'a@b.c',
            'clinicAdmin': {'id': 'c1'},
          },
        };
      case '/clinics/c1':
        return {
          'clinic': {
            'id': 'c1',
            'name': 'Sunrise Clinic',
            'speciality': 'GP',
            'plan': 'PRO',
            'branches': [],
          },
        };
      case '/analytics/c1':
        return {
          'stats': {'registered': 12, 'inQueue': 3, 'served': 8, 'noshow': 1},
          'volumeData': [],
          'waitTimeData': [],
          'doctorPerformance': [],
        };
      case '/features/clinics/c1/revenue':
        return {
          'todayRevenue': 1500,
          'weekRevenue': 9000,
          'monthRevenue': 40000,
          'dailyRevenue': [],
        };
      case '/analytics/c1/today-appointments':
        return {
          'total': 0,
          'checkedIn': 0,
          'pending': 0,
          'cancelled': 0,
          'upcoming': [],
        };
    }
    throw ApiException('unexpected $path');
  }
}

void main() {
  testWidgets('sign in shows errors, then lands on the dashboard', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = FakeApi();
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          apiProvider.overrideWithValue(api),
        ],
        child: const CureqApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Clinic staff console'), findsOneWidget);

    // Validation
    await tester.tap(find.text('Sign in'));
    await tester.pump();
    expect(find.text('Enter a valid email'), findsOneWidget);

    // Wrong password -> server message is shown
    await tester.enterText(find.byType(EditableText).at(0), 'a@b.c');
    await tester.enterText(find.byType(EditableText).at(1), 'nope');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Invalid credentials.'), findsOneWidget);

    // Correct password -> admin lands on dashboard with real numbers
    await tester.enterText(find.byType(EditableText).at(1), 'secret');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Sunrise Clinic'), findsWidgets);
    expect(find.text('12'), findsOneWidget); // registered today
    expect(find.text('Dashboard'), findsWidgets); // nav rail
    expect(api.token, 't');
  });
}
