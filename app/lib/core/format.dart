import 'package:intl/intl.dart';

final _money = NumberFormat.currency(symbol: '₹', decimalDigits: 0);
final _money2 = NumberFormat.currency(symbol: '₹', decimalDigits: 2);
String money(num v, {bool decimals = false}) =>
    (decimals ? _money2 : _money).format(v);

String ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String niceDate(DateTime? d) =>
    d == null ? '—' : DateFormat('d MMM y').format(d);
String niceDateTime(DateTime? d) =>
    d == null ? '—' : DateFormat('d MMM, h:mm a').format(d);
String niceTime(DateTime? d) =>
    d == null ? '—' : DateFormat('h:mm a').format(d);

String titleCase(String s) => s
    .toLowerCase()
    .split('_')
    .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');

String initials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first[0].toUpperCase();
  return (parts.first[0] + parts.last[0]).toUpperCase();
}
