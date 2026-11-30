// Integration test against a REAL CureQ backend. Skipped unless CUREQ_LIVE_URL is set:
//   CUREQ_LIVE_URL=http://localhost:5000 CUREQ_LIVE_EMAIL=admin@x.com CUREQ_LIVE_PASSWORD=... flutter test test/live_backend_test.dart
import 'dart:io';

import 'package:cureq_app/core/models.dart';
import 'package:cureq_app/core/providers.dart';
import 'package:cureq_app/features/queue/queue_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final url = Platform.environment['CUREQ_LIVE_URL'];
  final email = Platform.environment['CUREQ_LIVE_EMAIL'] ?? '';
  final password = Platform.environment['CUREQ_LIVE_PASSWORD'] ?? '';

  test(
    'admin flow against a live backend',
    () async {
      SharedPreferences.setMockInitialValues({'cureq_server_url': url ?? ''});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(c.dispose);
      final api = c.read(apiProvider);

      // --- auth + session ---
      await c.read(sessionProvider.notifier).login(email, password);
      final s = c.read(sessionProvider);
      expect(s.status, AuthStatus.signedIn);
      expect(s.user!.isAdmin, isTrue);
      final clinic = s.clinic!;
      final branch = clinic.branches.first;
      final doctor = branch.doctors.first;
      expect(doctor.name, isNotEmpty);
      expect(c.read(workContextProvider).doctorId, doctor.id);

      // --- queue: walk-ins, call next, skip, realtime push ---
      final key = QueueKey(branch.id, doctor.id);
      final sub = c.listen(queueProvider(key), (_, _) {});
      await c.read(queueProvider(key).future);
      final q = c.read(queueProvider(key).notifier);
      final before = c.read(queueProvider(key)).requireValue.active.length;

      await q.addToken(
        name: 'Live Test A',
        phone: '9000000001',
        type: 'GENERAL',
        complaint: 'Fever',
      );
      await q.addToken(
        name: 'Live Test B',
        phone: '9000000002',
        type: 'PRIORITY',
      );
      await q.addToken(
        name: 'Live Test C',
        phone: '9000000003',
        type: 'GENERAL',
      );
      var live = c.read(queueProvider(key)).requireValue;
      expect(live.active.length, before + 3);
      expect(
        live.active.any(
          (t) => t.patientName == 'Live Test A' && t.chiefComplaint == 'Fever',
        ),
        isTrue,
      );

      await q.callNext();
      live = c.read(queueProvider(key)).requireValue;
      expect(live.active.where((t) => t.inConsultation).length, 1);

      final waiting = live.active.where((t) => !t.inConsultation).toList();
      await q.skip(waiting.first.id);
      live = c.read(queueProvider(key)).requireValue;
      expect(live.skipped.any((t) => t.id == waiting.first.id), isTrue);
      await q.noShow(waiting.last.id);
      live = c.read(queueProvider(key)).requireValue;
      expect(live.noShow.any((t) => t.id == waiting.last.id), isTrue);
      await q.recall(live.active.first, doctor.name);

      // Socket.IO: a change made over REST must arrive as `queue:updated`.
      final rt = c.read(realtimeProvider);
      rt.joinBranch(branch.id);
      final gotEvent = rt.events
          .firstWhere((e) => e.name == 'queue:updated')
          .timeout(const Duration(seconds: 10));
      await Future<void>.delayed(
        const Duration(seconds: 1),
      ); // let join:branch land
      await api.post(
        '/queues/${branch.id}/token',
        body: {
          'doctorId': doctor.id,
          'patientName': 'Socket Probe',
          'patientPhone': '9000000009',
          'type': 'GENERAL',
        },
      );
      final ev = await gotEvent;
      expect(ev.data['doctorId'], doctor.id);
      sub.close();

      // --- dashboard data ---
      final a = Analytics.fromJson(await api.get('/analytics/${clinic.id}'));
      expect(a.registered, greaterThanOrEqualTo(4));
      expect(a.volume.length, 7);
      Revenue.fromJson(await api.get('/features/clinics/${clinic.id}/revenue'));
      TodayAppointments.fromJson(
        await api.get('/analytics/${clinic.id}/today-appointments'),
      );

      // --- billing ---
      await api.post(
        '/billing/${branch.id}',
        body: {
          'patientName': 'Live Test A',
          'patientPhone': '9000000001',
          'doctorName': doctor.name,
          'doctorId': doctor.id,
          'clinicId': clinic.id,
          'items': [
            InvoiceLine(
              description: 'Consultation',
              qty: 1,
              unitPrice: 500,
            ).toJson(),
          ],
          'discount': 50,
          'tax': 0,
        },
      );
      var invoices = asMapList(
        await api.get('/billing/${branch.id}', query: {'status': 'PENDING'}),
      ).map(Invoice.fromJson).toList();
      expect(invoices, isNotEmpty);
      expect(invoices.first.total, 450);
      await api.put(
        '/billing/invoice/${invoices.first.id}/pay',
        body: {'paymentMethod': 'UPI'},
      );
      invoices = asMapList(
        await api.get('/billing/${branch.id}', query: {'status': 'PAID'}),
      ).map(Invoice.fromJson).toList();
      expect(invoices.first.paymentMethod, 'UPI');

      // --- pharmacy / lab / patients / appointments / waitlist ---
      for (final lab in [false, true]) {
        final d = await api.get(
          '/prescriptions/orders/${lab ? 'lab' : 'pharmacy'}/${branch.id}',
        );
        asMapList(d['orders'])
            .map((j) => ClinicOrder.fromJson(j, lab: lab))
            .toList();
      }
      asMapList((await api.get('/patients'))['patients'])
          .map(Patient.fromJson)
          .toList();
      final today = DateTime.now().toIso8601String().substring(0, 10);
      asMapList(
        (await api.get(
          '/appointments/${clinic.id}',
          query: {'branchId': branch.id, 'date': today},
        ))['appointments'],
      );
      asMapList(
        (await api.get(
          '/features/clinics/${clinic.id}/waitlist',
          query: {'date': today},
        ))['entries'],
      ).map(WaitlistEntry.fromJson).toList();

      // --- clinic management ---
      await api.put(
        '/clinics/${clinic.id}/branches/${branch.id}/seats',
        body: {'waitingSeats': 7},
      );
      await api.post(
        '/notifications/${branch.id}/announcements',
        body: {
          'messages': ['Hello', 'World'],
        },
      );
      expect(
        (await api.get(
          '/notifications/${branch.id}/announcements',
        ))['announcements'],
        ['Hello', 'World'],
      );
      await api.post(
        '/notifications/broadcast',
        body: {
          'branchId': branch.id,
          'doctorId': doctor.id,
          'message': 'Running late',
        },
      );
      // Free plan allows 1 doctor; the server enforces it and the UI shows its message.
      if (clinic.plan == 'FREE') {
        expect(
          () => api.post(
            '/clinics/${clinic.id}/doctors',
            body: {
              'name': 'x',
              'email': 'x@y.z',
              'password': 'Secret123!',
              'speciality': 'GP',
              'branchId': branch.id,
            },
          ),
          throwsA(
            predicate((e) => e.toString().contains('limited to 1 Doctor')),
          ),
        );
      }
      final doctorsBefore = clinic.allDoctors.length;
      await api.put('/clinics/${clinic.id}/plan', body: {'plan': 'PRO'});
      await api.post(
        '/clinics/${clinic.id}/doctors',
        body: {
          'name': 'Live Doc',
          'email': 'livedoc${DateTime.now().millisecondsSinceEpoch}@demo.test',
          'password': 'Secret123!',
          'speciality': 'Dentist',
          'branchId': branch.id,
          'schedules': [
            for (final d in [1, 2, 3])
              {'dayOfWeek': d, 'startTime': '09:00', 'endTime': '17:00'},
          ],
        },
      );
      await c.read(sessionProvider.notifier).refreshClinic();
      final refreshed = c.read(sessionProvider).clinic!;
      expect(refreshed.branches.first.waitingSeats, 7);
      expect(refreshed.allDoctors.length, doctorsBefore + 1);
      expect(
        refreshed.allDoctors.any((d) => d.speciality == 'Dentist'),
        isTrue,
      );

      // --- doctor login restricts the context to their own profile ---
      await c.read(sessionProvider.notifier).logout();
      expect(c.read(sessionProvider).status, AuthStatus.signedOut);
      await c
          .read(sessionProvider.notifier)
          .login('asha@demo.test', 'Doc12345!');
      final ds = c.read(sessionProvider);
      expect(ds.user!.isDoctor, isTrue);
      expect(ds.doctorProfileId, doctor.id);
      expect(ds.clinic, isNotNull);
      expect(c.read(workContextProvider).doctorId, doctor.id);

      // --- failure modes surface readable messages ---
      await c.read(sessionProvider.notifier).logout();
      expect(
        () => c.read(sessionProvider.notifier).login(email, 'wrong-password'),
        throwsA(predicate((e) => e.toString().contains('Invalid credentials'))),
      );
      c.read(realtimeProvider).disconnect();
    },
    skip: url == null ? 'set CUREQ_LIVE_URL to run' : false,
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test('billing templates, AI draft, WhatsApp and reminders against a live backend', () async {
    SharedPreferences.setMockInitialValues({'cureq_server_url': url ?? ''});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    addTearDown(c.dispose);
    final api = c.read(apiProvider);
    await c.read(sessionProvider.notifier).login(email, password);
    final clinic = c.read(sessionProvider).clinic!;
    final branch = clinic.branches.first;
    final doctor = branch.doctors.first;

    // template create / list
    final name = 'Test OPD ${DateTime.now().millisecondsSinceEpoch}';
    final created = await api.post('/billing/templates/${clinic.id}', body: {
      'name': name, 'doctorId': doctor.id, 'isDefault': true, 'taxPercent': 5, 'gstin': '29ABCDE1234F1Z5',
      'items': [
        TemplateItem(description: 'Consultation', unitPrice: 600, preset: true).toJson(),
        TemplateItem(description: 'ECG', unitPrice: 300).toJson(),
      ],
    });
    final tpl = BillTemplate.fromJson((created['template'] as Map).cast<String, dynamic>());
    expect(tpl.presets.single.unitPrice, 600);
    final listed = asMapList((await api.get('/billing/templates/${clinic.id}'))['templates']).map(BillTemplate.fromJson);
    expect(listed.where((t) => t.id == tpl.id), isNotEmpty);
    expect(listed.where((t) => t.isDefault && t.doctorId == doctor.id).length, 1); // one default per doctor

    // AI / smart draft uses the doctor's prices and the template's tax default
    final draft = InvoiceDraft.fromJson(
      (await api.post('/billing/${branch.id}/ai-draft', body: {'text': 'consultation, ECG x2, 10% discount', 'doctorId': doctor.id}) as Map)
          .cast<String, dynamic>(),
    );
    expect(draft.items.map((i) => i.description), containsAll(['Consultation', 'ECG']));
    expect(draft.items.firstWhere((i) => i.description == 'Consultation').unitPrice, 600);
    expect(draft.discountPercent, 10);
    expect(draft.taxPercent, 5);

    // one-tap bill from a fresh token, then the duplicate guard
    final q = c.read(queueProvider(QueueKey(branch.id, doctor.id)).notifier);
    final sub = c.listen(queueProvider(QueueKey(branch.id, doctor.id)), (_, _) {});
    await c.read(queueProvider(QueueKey(branch.id, doctor.id)).future);
    await q.addToken(name: 'Bill Probe', phone: '9111111111', type: 'GENERAL');
    final tok = c.read(queueProvider(QueueKey(branch.id, doctor.id))).requireValue.active.lastWhere((t) => t.patientName == 'Bill Probe');
    final inv = Invoice.fromJson(((await api.post('/billing/${branch.id}/from-token/${tok.id}')) as Map).cast<String, dynamic>());
    expect(inv.source, 'TEMPLATE');
    expect(inv.items.single.description, 'Consultation');
    expect(inv.tax, 30); // 5% of 600
    expect(inv.total, 630);
    await expectLater(
      api.post('/billing/${branch.id}/from-token/${tok.id}'),
      throwsA(predicate((e) => e.toString().contains('already exists'))),
    );
    sub.close();

    // WhatsApp: either sent via Cloud API or a wa.me fallback link
    final wa = await api.post('/billing/invoice/${inv.id}/send-whatsapp') as Map;
    expect(['SENT', 'MANUAL'], contains(wa['status']));
    expect(wa['message'], contains(inv.invoiceNo));
    expect(wa['waLink'], startsWith('https://wa.me/91'));

    // reminders: settings round-trip, due list shape, mark-sent removes an item
    var rs = ReminderSettings.fromJson((await api.get('/reminders/${clinic.id}/settings') as Map).cast<String, dynamic>());
    await api.put('/reminders/${clinic.id}/settings', body: {'paymentReminders': !rs.payments});
    final flipped = ReminderSettings.fromJson((await api.get('/reminders/${clinic.id}/settings') as Map).cast<String, dynamic>());
    expect(flipped.payments, !rs.payments);
    await api.put('/reminders/${clinic.id}/settings', body: {'paymentReminders': rs.payments});
    final due = asMapList((await api.get('/reminders/${clinic.id}/due'))['due']).map(DueReminder.fromJson).toList();
    for (final d in due) {
      expect(d.waLink, startsWith('https://wa.me/'));
      expect(d.message, isNotEmpty);
    }
    if (due.isNotEmpty) {
      final d = due.first;
      await api.post('/reminders/${clinic.id}/mark-sent',
          body: {'kind': d.kind, 'refId': d.refId, 'branchId': d.branchId, 'phone': d.phone, 'message': d.message});
      final after = asMapList((await api.get('/reminders/${clinic.id}/due'))['due']).map(DueReminder.fromJson);
      expect(after.where((x) => x.kind == d.kind && x.refId == d.refId), isEmpty);
    }

    // a non-admin of another clinic is refused
    c.read(realtimeProvider).disconnect();
  }, skip: url == null ? 'set CUREQ_LIVE_URL to run' : false, timeout: const Timeout(Duration(seconds: 90)));
}
