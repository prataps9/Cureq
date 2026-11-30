import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models.dart';
import '../../core/providers.dart';

/// Bill templates (price lists) of the signed-in user's clinic.
final templatesProvider = FutureProvider.autoDispose<List<BillTemplate>>((
  ref,
) async {
  final clinic = ref.watch(sessionProvider.select((s) => s.clinic));
  if (clinic == null) return [];
  final data = await ref
      .read(apiProvider)
      .get('/billing/templates/${clinic.id}');
  return asMapList(data['templates']).map(BillTemplate.fromJson).toList();
});

/// Templates that apply to [doctorId]: that doctor's own first, then clinic-wide ones.
List<BillTemplate> templatesFor(List<BillTemplate> all, String? doctorId) {
  final mine = all
      .where((t) => doctorId != null && t.doctorId == doctorId)
      .toList();
  final shared = all.where((t) => t.doctorId == null).toList();
  return [...mine, ...shared];
}

/// Same maths as the server (discount first, then tax on the discounted amount).
({double subtotal, double discount, double tax, double total}) computeTotals(
  Iterable<({int qty, double price})> lines, {
  double discountPercent = 0,
  double discountAmount = 0,
  double taxPercent = 0,
}) {
  double r(double n) => (n * 100).round() / 100;
  final subtotal = r(lines.fold<double>(0, (s, l) => s + l.qty * l.price));
  final discount = (r(discountAmount + subtotal * discountPercent / 100))
      .clamp(0, subtotal)
      .toDouble();
  final tax = r((subtotal - discount) * taxPercent / 100);
  return (
    subtotal: subtotal,
    discount: discount,
    tax: tax,
    total: (r(subtotal - discount + tax)).clamp(0, double.infinity).toDouble(),
  );
}

/// Opens a wa.me link in WhatsApp (app on phones, WhatsApp Web / desktop app elsewhere).
Future<bool> openWhatsApp(String link) =>
    launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
