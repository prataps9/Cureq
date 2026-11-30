import 'dart:convert';

import 'package:cureq_app/core/models.dart';
import 'package:cureq_app/features/billing/billing_providers.dart';
import 'package:cureq_app/features/billing/invoice_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('computeTotals matches the server: discount first, then tax', () {
    final t = computeTotals(
      [(qty: 1, price: 500.0), (qty: 2, price: 300.0)],
      discountPercent: 10,
      taxPercent: 5,
    );
    expect(t.subtotal, 1100);
    expect(t.discount, 110);
    expect(t.tax, 49.5);
    expect(t.total, 1039.5);
    // A flat discount can never push the bill below zero.
    expect(computeTotals([(qty: 1, price: 100.0)], discountAmount: 500).total, 0);
  });

  test('templatesFor lists the doctor\'s templates before clinic-wide ones', () {
    BillTemplate t(String id, String? doc) => BillTemplate(id: id, name: id, doctorId: doc, items: []);
    final out = templatesFor([t('clinic', null), t('asha', 'd1'), t('ravi', 'd2')], 'd1');
    expect(out.map((e) => e.id), ['asha', 'clinic']);
    expect(templatesFor([t('clinic', null)], null).map((e) => e.id), ['clinic']);
  });

  test('InvoiceDraft prefers percentages from the note, else template defaults', () {
    final d = InvoiceDraft.fromJson({
      'draft': {
        'items': [
          {'description': 'ECG', 'qty': 2, 'unitPrice': 300},
        ],
        'discountPercent': 0,
        'discountAmount': 0,
        'taxPercent': 0,
        'warnings': ['No price found for "X"'],
        'usedAI': false,
      },
      'defaults': {'templateId': 't1', 'taxPercent': 5, 'discountPercent': 0},
    });
    expect(d.items.single.qty, 2);
    expect(d.taxPercent, 5);
    expect(d.templateId, 't1');
    expect(d.warnings, hasLength(1));
  });

  test('buildInvoicePdf produces a valid PDF', () async {
    final inv = Invoice.fromJson({
      'id': 'i1', 'invoiceNo': 'INV-1', 'patientName': 'Meera Iyer', 'patientPhone': '9845011223',
      'doctorName': 'Asha Rao', 'status': 'PAID', 'paymentMethod': 'UPI',
      'items': [
        {'description': 'Consultation', 'qty': 1, 'unitPrice': 500},
        {'description': 'ECG', 'qty': 2, 'unitPrice': 300},
      ],
      'subtotal': 1100, 'discount': 110, 'tax': 49.5, 'total': 1039.5,
      'createdAt': '2026-11-30T10:00:00.000Z',
    });
    final bytes = await buildInvoicePdf(
      invoice: inv,
      clinicName: 'Sunrise Clinic',
      template: BillTemplate(
        id: 't', name: 'OPD', items: [], gstin: '29ABCDE1234F1Z5', footerText: 'Get well soon', taxPercent: 5,
      ),
    );
    expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(1500));
  });
}
