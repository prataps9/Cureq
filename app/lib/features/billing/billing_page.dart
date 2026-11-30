import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../../widgets/context_bar.dart';
import '../shell/shell.dart';
import 'billing_providers.dart';
import 'invoice_pdf.dart';
import 'new_invoice_form.dart';

class _InvKey {
  const _InvKey(this.branchId, this.status);
  final String branchId;
  final String status;
  @override
  bool operator ==(Object o) =>
      o is _InvKey && o.branchId == branchId && o.status == status;
  @override
  int get hashCode => Object.hash(branchId, status);
}

final _invoicesProvider = FutureProvider.autoDispose
    .family<List<Invoice>, _InvKey>((ref, k) async {
      final data = await ref
          .read(apiProvider)
          .get('/billing/${k.branchId}', query: {'status': k.status});
      return asMapList(data).map(Invoice.fromJson).toList();
    });

class BillingPage extends ConsumerStatefulWidget {
  const BillingPage({super.key});
  @override
  ConsumerState<BillingPage> createState() => _BillingPageState();
}

class _BillingPageState extends ConsumerState<BillingPage> {
  String _status = 'ALL';

  @override
  Widget build(BuildContext context) {
    final ctx = ref.watch(workContextProvider);
    if (ctx.branchId == null) {
      return const PageFrame(
        title: 'Billing',
        child: EmptyState(
          icon: Icons.receipt_long,
          title: 'No branch available',
        ),
      );
    }
    final key = _InvKey(ctx.branchId!, _status);
    final invoices = ref.watch(_invoicesProvider(key));
    void refresh() => ref.invalidate(_invoicesProvider(key));

    return Stack(
      children: [
        PageFrame(
          title: "Today's billing",
          actions: [
            IconButton(
              onPressed: refresh,
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ContextBar(
                showDoctor: false,
                trailing: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'ALL', label: Text('All')),
                    ButtonSegment(value: 'PENDING', label: Text('Pending')),
                    ButtonSegment(value: 'PAID', label: Text('Paid')),
                  ],
                  selected: {_status},
                  onSelectionChanged: (s) => setState(() => _status = s.first),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: AsyncView<List<Invoice>>(
                  value: invoices,
                  onRetry: refresh,
                  builder: (list) {
                    final paid = list
                        .where((i) => i.status == 'PAID')
                        .fold<double>(0, (s, i) => s + i.total);
                    final pending = list
                        .where((i) => i.status == 'PENDING')
                        .fold<double>(0, (s, i) => s + i.total);
                    return Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: StatCard(
                                label: 'Collected',
                                value: money(paid),
                                icon: Icons.check_circle_outline,
                                color: const Color(0xFF2E7D32),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: StatCard(
                                label: 'Pending',
                                value: money(pending),
                                icon: Icons.schedule,
                                color: const Color(0xFFEF6C00),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: list.isEmpty
                              ? const EmptyState(
                                  icon: Icons.receipt_long_outlined,
                                  title: 'No invoices',
                                  message: 'Tap New invoice to bill a patient.',
                                )
                              : ListView.separated(
                                  padding: const EdgeInsets.only(bottom: 90),
                                  itemCount: list.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (_, i) =>
                                      _InvoiceTile(list[i], onChanged: refresh),
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        Positioned(
          right: 20,
          bottom: 20,
          child: FloatingActionButton.extended(
            onPressed: () => showAdaptiveForm<void>(
              context,
              (_) => NewInvoiceForm(onCreated: refresh),
            ),
            icon: const Icon(Icons.add),
            label: const Text('New invoice'),
          ),
        ),
      ],
    );
  }
}

class _InvoiceTile extends ConsumerWidget {
  const _InvoiceTile(this.inv, {required this.onChanged});
  final Invoice inv;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.read(apiProvider);
    return Card(
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        title: Row(
          children: [
            Expanded(
              child: Text(
                inv.patientName,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              money(inv.total, decimals: true),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        subtitle: Row(
          children: [
            Text('${inv.invoiceNo} · ${niceTime(inv.createdAt)}'),
            const SizedBox(width: 8),
            StatusChip(inv.status),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          for (final l in inv.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(child: Text('${l.description} × ${l.qty}')),
                  Text(money(l.total, decimals: true)),
                ],
              ),
            ),
          if (inv.discount > 0)
            _row('Discount', '- ${money(inv.discount, decimals: true)}'),
          if (inv.tax > 0) _row('Tax', money(inv.tax, decimals: true)),
          if (inv.paymentMethod != null) _row('Paid via', inv.paymentMethod!),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _printPdf(context, ref),
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: const Text('PDF / Print'),
              ),
              OutlinedButton.icon(
                onPressed: () => _sendWhatsApp(context, ref),
                icon: const Icon(Icons.chat_outlined, size: 18),
                label: const Text('WhatsApp'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (inv.status == 'PENDING')
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () async {
                    if (await confirm(
                          context,
                          'Cancel invoice?',
                          inv.invoiceNo,
                          action: 'Cancel invoice',
                          destructive: true,
                        ) &&
                        context.mounted) {
                      await runAction(context, () async {
                        await api.put('/billing/invoice/${inv.id}/cancel');
                        onChanged();
                      }, success: 'Invoice cancelled');
                    }
                  },
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () async {
                    final method = await _pickMethod(context);
                    if (method == null || !context.mounted) return;
                    await runAction(context, () async {
                      await api.put(
                        '/billing/invoice/${inv.id}/pay',
                        body: {'paymentMethod': method},
                      );
                      onChanged();
                    }, success: 'Marked paid ($method)');
                  },
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Mark paid'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _printPdf(BuildContext context, WidgetRef ref) async {
    await runAction(context, () async {
      final clinic = ref.read(sessionProvider).clinic;
      final templates = await ref.read(templatesProvider.future);
      final bytes = await buildInvoicePdf(
        invoice: inv,
        clinicName: clinic?.name ?? 'Clinic',
        branch: ref.read(currentBranchProvider),
        template: templates.where((t) => t.id == inv.templateId).firstOrNull,
      );
      await Printing.layoutPdf(
        onLayout: (_) async => bytes,
        name: inv.invoiceNo,
      );
    });
  }

  /// Server sends via the WhatsApp Cloud API when configured; otherwise we open a wa.me chat.
  Future<void> _sendWhatsApp(BuildContext context, WidgetRef ref) async {
    await runAction(context, () async {
      final r = await ref
          .read(apiProvider)
          .post('/billing/invoice/${inv.id}/send-whatsapp');
      if (r['status'] == 'SENT') {
        if (context.mounted) {
          toast(context, 'Bill sent on WhatsApp to ${inv.patientName}');
        }
      } else if (r['waLink'] != null) {
        if (!await openWhatsApp(r['waLink'] as String) && context.mounted) {
          toast(
            context,
            'Could not open WhatsApp on this device.',
            error: true,
          );
        }
      } else {
        throw ApiException(
          (r['error'] ?? 'Could not send the bill.').toString(),
        );
      }
    });
  }

  Widget _row(String l, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(l)),
        Text(v),
      ],
    ),
  );

  Future<String?> _pickMethod(BuildContext context) =>
      showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Payment method',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              for (final m in const ['CASH', 'CARD', 'UPI', 'INSURANCE'])
                ListTile(
                  title: Text(titleCase(m)),
                  onTap: () => Navigator.pop(c, m),
                ),
            ],
          ),
        ),
      );
}
