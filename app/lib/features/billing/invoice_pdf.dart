import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/models.dart';

/// A4 bill with clinic header, doctor, line items, totals and the template's GSTIN / footer.
Future<Uint8List> buildInvoicePdf({
  required Invoice invoice,
  required String clinicName,
  Branch? branch,
  BillTemplate? template,
}) async {
  // Noto Sans covers ₹ and Indian-language names. If it can't be fetched (offline), fall back to
  // the built-in Latin font and print "Rs." instead of ₹.
  pw.Font? regular, bold;
  try {
    regular = await PdfGoogleFonts.notoSansRegular().timeout(const Duration(seconds: 6));
    bold = await PdfGoogleFonts.notoSansBold().timeout(const Duration(seconds: 6));
  } catch (_) {}
  final unicode = regular != null && bold != null;
  final sep = unicode ? ' · ' : ' | ';
  final doc = pw.Document(
    title: invoice.invoiceNo,
    author: clinicName,
    theme: unicode ? pw.ThemeData.withFont(base: regular, bold: bold) : null,
  );
  final money = NumberFormat('#,##0.00');
  const teal = PdfColor.fromInt(0xFF01696F);
  final paid = invoice.status == 'PAID';
  final cancelled = invoice.status == 'CANCELLED';

  pw.Widget row(String l, String r, {bool bold = false}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          l,
          style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : null),
        ),
        pw.Text(
          r,
          style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : null),
        ),
      ],
    ),
  );

  String rs(double v) => '${unicode ? '₹' : 'Rs. '}${money.format(v)}';

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      clinicName,
                      style: pw.TextStyle(
                        fontSize: 20,
                        fontWeight: pw.FontWeight.bold,
                        color: teal,
                      ),
                    ),
                    if (branch != null)
                      pw.Text(
                        '${branch.address}$sep${branch.phone}',
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    if (template?.headerText?.isNotEmpty ?? false)
                      pw.Text(
                        template!.headerText!,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    if (template?.gstin?.isNotEmpty ?? false)
                      pw.Text(
                        'GSTIN: ${template!.gstin}',
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                  ],
                ),
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'INVOICE',
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(invoice.invoiceNo),
                  pw.Text(
                    DateFormat('d MMM y, h:mm a')
                        .format(invoice.createdAt ?? DateTime.now()),
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                ],
              ),
            ],
          ),
          pw.Divider(color: teal, thickness: 1.5, height: 24),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Billed to',
                    style: const pw.TextStyle(
                      fontSize: 9,
                      color: PdfColors.grey700,
                    ),
                  ),
                  pw.Text(
                    invoice.patientName,
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                  pw.Text(invoice.patientPhone),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'Consulting doctor',
                    style: const pw.TextStyle(
                      fontSize: 9,
                      color: PdfColors.grey700,
                    ),
                  ),
                  pw.Text(
                    'Dr. ${invoice.doctorName}',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 18),
          pw.TableHelper.fromTextArray(
            headers: const ['#', 'Description', 'Qty', 'Rate', 'Amount'],
            data: [
              for (var i = 0; i < invoice.items.length; i++)
                [
                  '${i + 1}',
                  invoice.items[i].description,
                  '${invoice.items[i].qty}',
                  money.format(invoice.items[i].unitPrice),
                  money.format(invoice.items[i].total),
                ],
            ],
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: teal),
            cellAlignments: {
              0: pw.Alignment.center,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.center,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
            },
            columnWidths: {
              0: const pw.FixedColumnWidth(28),
              1: const pw.FlexColumnWidth(5),
              2: const pw.FixedColumnWidth(40),
              3: const pw.FixedColumnWidth(70),
              4: const pw.FixedColumnWidth(80),
            },
            oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
          ),
          pw.SizedBox(height: 10),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.SizedBox(
              width: 220,
              child: pw.Column(
                children: [
                  row('Subtotal', rs(invoice.subtotal)),
                  if (invoice.discount > 0)
                    row('Discount', '- ${rs(invoice.discount)}'),
                  if (invoice.tax > 0)
                    row(
                      'Tax${(template?.taxPercent ?? 0) > 0 ? ' (${template!.taxPercent}%)' : ''}',
                      rs(invoice.tax),
                    ),
                  pw.Divider(),
                  row('Total', rs(invoice.total), bold: true),
                ],
              ),
            ),
          ),
          pw.SizedBox(height: 16),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(
                color: cancelled
                    ? PdfColors.red
                    : (paid ? PdfColors.green800 : PdfColors.orange800),
                width: 1.5,
              ),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text(
              cancelled
                  ? 'CANCELLED'
                  : (paid
                        ? 'PAID${invoice.paymentMethod != null ? '$sep${invoice.paymentMethod}' : ''}'
                        : 'PAYMENT PENDING'),
              style: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: cancelled
                    ? PdfColors.red
                    : (paid ? PdfColors.green800 : PdfColors.orange800),
              ),
            ),
          ),
          pw.Spacer(),
          if (template?.footerText?.isNotEmpty ?? false)
            pw.Center(
              child: pw.Text(
                template!.footerText!,
                style: const pw.TextStyle(fontSize: 10),
              ),
            ),
          pw.SizedBox(height: 6),
          pw.Center(
            child: pw.Text(
              'Computer-generated bill. Powered by CureQ.',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
            ),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}
