import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import 'billing_providers.dart';

/// Pre-filled values when billing straight from a queue token.
class InvoicePrefill {
  const InvoicePrefill({this.name, this.phone, this.doctorId, this.tokenId});
  final String? name, phone, doctorId, tokenId;
}

class _Line {
  _Line({String desc = '', int qty = 1, double? price})
    : desc = TextEditingController(text: desc),
      qty = TextEditingController(text: '$qty'),
      price = TextEditingController(text: price == null ? '' : _trim(price));
  final TextEditingController desc, qty, price;
  void dispose() {
    desc.dispose();
    qty.dispose();
    price.dispose();
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  int get q => (int.tryParse(qty.text) ?? 1).clamp(1, 500);
  double get p => double.tryParse(price.text) ?? 0;
}

class NewInvoiceForm extends ConsumerStatefulWidget {
  const NewInvoiceForm({
    super.key,
    required this.onCreated,
    this.prefill = const InvoicePrefill(),
  });
  final VoidCallback onCreated;
  final InvoicePrefill prefill;
  @override
  ConsumerState<NewInvoiceForm> createState() => _NewInvoiceFormState();
}

class _NewInvoiceFormState extends ConsumerState<NewInvoiceForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.prefill.name);
  late final _phone = TextEditingController(text: widget.prefill.phone);
  final _note = TextEditingController();
  final _discPct = TextEditingController();
  final _taxPct = TextEditingController();
  final _lines = <_Line>[];
  String? _doctorId;
  String? _templateId;
  bool _busy = false, _drafting = false, _usedAi = false, _init = false;
  List<String> _warnings = [];

  @override
  void dispose() {
    for (final c in [_name, _phone, _note, _discPct, _taxPct]) {
      c.dispose();
    }
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  BillTemplate? _template(List<BillTemplate> all) =>
      all.where((t) => t.id == _templateId).firstOrNull;

  /// Load a template's always-included items + default percentages.
  void _applyTemplate(BillTemplate? t) {
    for (final l in _lines) {
      l.dispose();
    }
    _lines.clear();
    _warnings = [];
    _usedAi = false;
    if (t != null) {
      for (final i in t.presets) {
        _lines.add(_Line(desc: i.description, qty: i.qty, price: i.unitPrice));
      }
      _discPct.text = t.discountPercent > 0 ? '${t.discountPercent}' : '';
      _taxPct.text = t.taxPercent > 0 ? '${t.taxPercent}' : '';
    }
    if (_lines.isEmpty) _lines.add(_Line());
  }

  void _pickDefaultTemplate(List<BillTemplate> all) {
    final applicable = templatesFor(all, _doctorId);
    final t =
        applicable.where((x) => x.isDefault).firstOrNull ??
        applicable.firstOrNull;
    _templateId = t?.id;
    _applyTemplate(t);
  }

  Future<void> _draft() async {
    final text = _note.text.trim();
    if (text.isEmpty) {
      toast(
        context,
        'Type what to bill, e.g. "consultation, ECG x2, 10% discount".',
        error: true,
      );
      return;
    }
    final branch = ref.read(currentBranchProvider)!;
    setState(() => _drafting = true);
    try {
      final data = await ref
          .read(apiProvider)
          .post(
            '/billing/${branch.id}/ai-draft',
            body: {'text': text, 'doctorId': _doctorId},
          );
      final draft = InvoiceDraft.fromJson(
        (data as Map).cast<String, dynamic>(),
      );
      setState(() {
        for (final l in _lines) {
          l.dispose();
        }
        _lines
          ..clear()
          ..addAll([
            for (final i in draft.items)
              _Line(desc: i.description, qty: i.qty, price: i.unitPrice),
          ]);
        if (_lines.isEmpty) _lines.add(_Line());
        _discPct.text = draft.discountPercent > 0
            ? '${draft.discountPercent}'
            : '';
        _taxPct.text = draft.taxPercent > 0 ? '${draft.taxPercent}' : '';
        _warnings = draft.warnings;
        _usedAi = true;
        _templateId ??= draft.templateId;
      });
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _drafting = false);
    }
  }

  ({double subtotal, double discount, double tax, double total}) get _totals =>
      computeTotals(
        _lines.map((l) => (qty: l.q, price: l.p)),
        discountPercent: double.tryParse(_discPct.text) ?? 0,
        taxPercent: double.tryParse(_taxPct.text) ?? 0,
      );

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final session = ref.read(sessionProvider);
    final branch = ref.read(currentBranchProvider)!;
    final doctor = branch.doctors.firstWhere((d) => d.id == _doctorId);
    final t = _totals;
    setState(() => _busy = true);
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
              'items': [
                for (final l in _lines)
                  InvoiceLine(
                    description: l.desc.text.trim(),
                    qty: l.q,
                    unitPrice: l.p,
                  ).toJson(),
              ],
              'discount': t.discount,
              'tax': t.tax,
              'tokenId': widget.prefill.tokenId,
              'templateId': _templateId,
              'source': _usedAi
                  ? 'AI'
                  : (_templateId != null ? 'TEMPLATE' : 'MANUAL'),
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
    final templates = ref.watch(templatesProvider);
    final all = templates.value ?? const <BillTemplate>[];
    final theme = Theme.of(context);

    if (!_init && templates.hasValue) {
      _init = true;
      _doctorId =
          widget.prefill.doctorId ??
          ref.read(workContextProvider).doctorId ??
          doctors.firstOrNull?.id;
      _pickDefaultTemplate(all);
    }
    String? req(String? v) =>
        (v == null || v.trim().isEmpty) ? 'Required' : null;
    final applicable = templatesFor(all, _doctorId);
    final current = _template(all);
    final totals = _totals;

    if (!_init) {
      return const Padding(
        padding: EdgeInsets.all(40),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New invoice', style: theme.textTheme.titleLarge),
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
            decoration: const InputDecoration(
              labelText: 'Phone (for WhatsApp)',
            ),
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
            onChanged: (v) => setState(() {
              _doctorId = v;
              _pickDefaultTemplate(all);
            }),
            validator: (v) => v == null ? 'Select a doctor' : null,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            key: ValueKey('tpl-$_doctorId-${applicable.length}'),
            initialValue: applicable.any((t) => t.id == _templateId)
                ? _templateId
                : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Bill template',
              helperText: all.isEmpty
                  ? 'No templates yet — create one under Clinic → Bill templates.'
                  : null,
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('None (manual)'),
              ),
              for (final t in applicable)
                DropdownMenuItem<String?>(
                  value: t.id,
                  child: Text(
                    '${t.name}${t.doctorId != null ? '' : ' · clinic'}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => setState(() {
              _templateId = v;
              _applyTemplate(_template(all));
            }),
          ),
          const SizedBox(height: 16),
          // ---------- AI draft ----------
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer.withValues(alpha: .45),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_awesome,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Text('Draft with AI', style: theme.textTheme.titleSmall),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _note,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText:
                        'consultation, ECG x2, dressing, 10% discount, GST 5%',
                    isDense: true,
                    filled: true,
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    onPressed: _drafting ? null : _draft,
                    icon: _drafting
                        ? const SizedBox(
                            height: 16,
                            width: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.bolt),
                    label: const Text('Create lines'),
                  ),
                ),
                if (_usedAi)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'Draft ready — please review the lines and prices below.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                for (final w in _warnings)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.warning_amber,
                          size: 16,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            w,
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('Line items', style: theme.textTheme.titleSmall),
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
                      onChanged: (_) => setState(() {}),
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
                      onChanged: (_) => setState(() {}),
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
                      onChanged: (_) => setState(() {}),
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
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _lines.add(_Line())),
                icon: const Icon(Icons.add),
                label: const Text('Add item'),
              ),
              // One-tap price-list items from the selected template.
              for (final i
                  in (current?.items ?? const <TemplateItem>[])
                      .where((i) => !i.preset)
                      .take(8))
                ActionChip(
                  label: Text('${i.description} · ${money(i.unitPrice)}'),
                  onPressed: () => setState(
                    () => _lines.add(
                      _Line(desc: i.description, price: i.unitPrice),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _discPct,
                  decoration: const InputDecoration(
                    labelText: 'Discount %',
                    isDense: true,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _taxPct,
                  decoration: const InputDecoration(
                    labelText: 'GST / tax %',
                    isDense: true,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                _sum('Subtotal', money(totals.subtotal, decimals: true)),
                if (totals.discount > 0)
                  _sum(
                    'Discount',
                    '- ${money(totals.discount, decimals: true)}',
                  ),
                if (totals.tax > 0)
                  _sum('Tax', money(totals.tax, decimals: true)),
                const Divider(height: 16),
                _sum('Total', money(totals.total, decimals: true), bold: true),
              ],
            ),
          ),
          const SizedBox(height: 16),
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

  Widget _sum(String l, String v, {bool bold = false}) {
    final s = TextStyle(
      fontWeight: bold ? FontWeight.w800 : null,
      fontSize: bold ? 16 : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(l, style: s)),
          Text(v, style: s),
        ],
      ),
    );
  }
}
