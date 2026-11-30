import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../../widgets/context_bar.dart';
import '../shell/shell.dart';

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
              (_) => _NewInvoiceForm(onCreated: refresh),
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

class _NewInvoiceForm extends ConsumerStatefulWidget {
  const _NewInvoiceForm({required this.onCreated});
  final VoidCallback onCreated;
  @override
  ConsumerState<_NewInvoiceForm> createState() => _NewInvoiceFormState();
}

class _LineCtrl {
  final desc = TextEditingController();
  final qty = TextEditingController(text: '1');
  final price = TextEditingController();
  void dispose() {
    desc.dispose();
    qty.dispose();
    price.dispose();
  }
}

class _NewInvoiceFormState extends ConsumerState<_NewInvoiceForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _discount = TextEditingController();
  final _tax = TextEditingController();
  final _lines = [_LineCtrl()..desc.text = 'Consultation fee'];
  String? _doctorId;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _discount, _tax]) {
      c.dispose();
    }
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final session = ref.read(sessionProvider);
    final branch = ref.read(currentBranchProvider)!;
    final doctor = branch.doctors.firstWhere((d) => d.id == _doctorId);
    setState(() => _busy = true);
    final items = [
      for (final l in _lines)
        InvoiceLine(
          description: l.desc.text.trim(),
          qty: int.tryParse(l.qty.text) ?? 1,
          unitPrice: double.tryParse(l.price.text) ?? 0,
        ).toJson(),
    ];
    final ok = await runAction(context, () async {
      await ref
          .read(apiProvider)
          .post(
            '/billing/${branch.id}',
            body: {
              'patientName': _name.text.trim(),
              'patientPhone': _phone.text.trim(),
              'doctorName': doctor.name,
              'doctorId': doctor.id,
              'clinicId': session.clinic!.id,
              'items': items,
              'discount': double.tryParse(_discount.text) ?? 0,
              'tax': double.tryParse(_tax.text) ?? 0,
            },
          );
    }, success: 'Invoice created');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      widget.onCreated();
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(currentBranchProvider);
    final doctors = branch?.doctors ?? const <Doctor>[];
    _doctorId ??=
        ref.read(workContextProvider).doctorId ??
        (doctors.isEmpty ? null : doctors.first.id);
    String? req(String? v) =>
        (v == null || v.trim().isEmpty) ? 'Required' : null;

    return Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New invoice', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Patient name'),
            validator: req,
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _phone,
            decoration: const InputDecoration(labelText: 'Phone'),
            validator: req,
            keyboardType: TextInputType.phone,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _doctorId,
            decoration: const InputDecoration(labelText: 'Doctor'),
            items: [
              for (final d in doctors)
                DropdownMenuItem(value: d.id, child: Text('Dr. ${d.name}')),
            ],
            onChanged: (v) => setState(() => _doctorId = v),
            validator: (v) => v == null ? 'Select a doctor' : null,
          ),
          const SizedBox(height: 16),
          Text('Line items', style: Theme.of(context).textTheme.titleSmall),
          for (var i = 0; i < _lines.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 4,
                    child: TextFormField(
                      controller: _lines[i].desc,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                        isDense: true,
                      ),
                      validator: req,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 56,
                    child: TextFormField(
                      controller: _lines[i].qty,
                      decoration: const InputDecoration(
                        labelText: 'Qty',
                        isDense: true,
                      ),
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _lines[i].price,
                      decoration: const InputDecoration(
                        labelText: 'Price',
                        isDense: true,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (v) => (double.tryParse(v ?? '') ?? -1) < 0
                          ? 'Invalid'
                          : null,
                    ),
                  ),
                  if (_lines.length > 1)
                    IconButton(
                      onPressed: () =>
                          setState(() => _lines.removeAt(i).dispose()),
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _lines.add(_LineCtrl())),
              icon: const Icon(Icons.add),
              label: const Text('Add item'),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _discount,
                  decoration: const InputDecoration(
                    labelText: 'Discount',
                    isDense: true,
                  ),
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _tax,
                  decoration: const InputDecoration(
                    labelText: 'Tax',
                    isDense: true,
                  ),
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: _busy
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Create invoice'),
          ),
        ],
      ),
    );
  }
}
