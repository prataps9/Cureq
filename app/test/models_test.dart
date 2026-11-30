import 'package:cureq_app/core/api.dart';
import 'package:cureq_app/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ApiClient.normalizeBaseUrl', () {
    test('strips trailing slash and /api', () {
      expect(ApiClient.normalizeBaseUrl('https://x.com/api/'), 'https://x.com');
      expect(ApiClient.normalizeBaseUrl('https://x.com///'), 'https://x.com');
    });
    test('adds http scheme when missing', () {
      expect(
        ApiClient.normalizeBaseUrl('192.168.1.5:5000'),
        'http://192.168.1.5:5000',
      );
    });
  });

  group('models', () {
    test('Clinic dedupes doctors that appear in several schedule rows', () {
      final clinic = Clinic.fromJson({
        'id': 'c1',
        'name': 'Demo',
        'speciality': 'GP',
        'plan': 'PRO',
        'branches': [
          {
            'id': 'b1',
            'name': 'Main',
            'address': 'x',
            'phone': '1',
            'waitingSeats': 8,
            'schedules': [
              {
                'doctor': {
                  'id': 'd1',
                  'speciality': 'GP',
                  'user': {'name': 'Asha'},
                },
              },
              {
                'doctor': {
                  'id': 'd1',
                  'speciality': 'GP',
                  'user': {'name': 'Asha'},
                },
              },
              {
                'doctor': {
                  'id': 'd2',
                  'speciality': 'Dentist',
                  'user': {'name': 'Ravi'},
                },
              },
            ],
          },
        ],
      });
      expect(clinic.branches.single.doctors.map((d) => d.id), ['d1', 'd2']);
      expect(clinic.allDoctors.length, 2);
      expect(clinic.branches.single.waitingSeats, 8);
    });

    test('LiveQueue parses the /queues/:id/live payload', () {
      final q = LiveQueue.fromJson({
        'active': [
          {
            'id': 't1',
            'tokenNo': 'GP-001',
            'patientName': 'A',
            'patientPhone': '1',
            'status': 'IN_CONSULTATION',
            'estimatedWait': 0,
          },
          {
            'id': 't2',
            'tokenNo': 'GP-002',
            'patientName': 'B',
            'patientPhone': '2',
            'status': 'WAITING',
            'estimatedWait': 12,
            'checkInTime': '2026-01-01T10:00:00.000Z',
          },
        ],
        'served': [],
        'skipped': [],
        'noshow': [
          {
            'id': 't3',
            'tokenNo': 'GP-003',
            'patientName': 'C',
            'patientPhone': '3',
            'status': 'NO_SHOW',
            'estimatedWait': 0,
          },
        ],
      });
      expect(q.active.first.inConsultation, isTrue);
      expect(q.active.last.estimatedWait, 12);
      expect(q.noShow.single.tokenNo, 'GP-003');
    });

    test('Invoice parses numeric strings and line totals', () {
      final inv = Invoice.fromJson({
        'id': 'i',
        'invoiceNo': 'INV-1',
        'patientName': 'P',
        'patientPhone': '1',
        'doctorName': 'D',
        'items': [
          {'description': 'Fee', 'qty': 2, 'unitPrice': 150},
        ],
        'subtotal': 300,
        'discount': 0,
        'tax': 0,
        'total': 300,
        'status': 'PENDING',
      });
      expect(inv.items.single.total, 300);
      expect(inv.status, 'PENDING');
    });

    test('Pharmacy and lab orders flatten their JSON lines', () {
      final p = ClinicOrder.fromJson({
        'id': 'o',
        'patientName': 'P',
        'patientPhone': '1',
        'status': 'PENDING',
        'items': [
          {
            'name': 'Paracetamol',
            'dosage': '500mg',
            'frequency': 'TDS',
            'duration': '3d',
          },
        ],
      }, lab: false);
      expect(p.lines.single, 'Paracetamol — 500mg · TDS · 3d');
      final l = ClinicOrder.fromJson({
        'id': 'o',
        'patientName': 'P',
        'patientPhone': '1',
        'status': 'PENDING',
        'priority': 'URGENT',
        'tests': [
          {'testName': 'CBC', 'instructions': 'Fasting'},
        ],
      }, lab: true);
      expect(l.lines.single, 'CBC — Fasting');
      expect(l.urgent, isTrue);
    });

    test('Analytics maps backend keys', () {
      final a = Analytics.fromJson({
        'stats': {'registered': 5, 'inQueue': 2, 'served': 2, 'noshow': 1},
        'volumeData': [
          {'day': 'Mon', 'count': 4},
        ],
        'waitTimeData': [
          {'day': 'Mon', 'waitMinutes': 15},
        ],
        'doctorPerformance': [
          {
            'name': 'A',
            'speciality': 'GP',
            'servedCount': 3,
            'noShowRate': 10,
            'avgConsultationTime': 12,
          },
        ],
      });
      expect(a.registered, 5);
      expect(a.volume.single.value, 4);
      expect(a.waitTrend.single.value, 15);
      expect(a.doctors.single.avgMinutes, 12);
    });
  });
}
