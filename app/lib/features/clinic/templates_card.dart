import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../billing/billing_providers.dart';

/// Clinic → Bill templates: price lists, consultation fee, GST, header/footer per doctor or clinic-wide.
class TemplatesCard extends ConsumerWidget {
  const TemplatesCard(this.clinic, {super.key});
  final Clinic clinic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final templates = ref.watch(templatesProvider);
    final doctors = {for (final d in clinic.allDoctors) d.id: d.name};

    return SectionCard(
      title: 'Bill templates',
      trailing: FilledButton.tonalIcon(
        onPressed: () => showAdaptiveForm<void>(
          context,
          (_) => _TemplateForm(clinic: clinic),
        ),
        icon: const Icon(Icons.add),
        label: const Text('New'),
      ),
      child: AsyncView<List<BillTemplate>>(
        value: templates,
        onRetry: () => ref.invalidate(templatesProvider),
        builder: (list) => list.isEmpty
            ? const Text(
                'No templates yet. A template stores a doctor\'s consultation fee and price list so '
                'bills take one tap, and gives the AI drafter real prices to work with.',
              )
            : Column(
                children: [
                  for (final t in list)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.description_outlined),
                      title: Text(t.name),
                      subtitle: Text(
                        [
                          t.doctorId != null
                              ? 'Dr. ${doctors[t.doctorId] ?? '—'}'
                              : 'Whole clinic',
                          '${t.items.length} items',
                          if (t.presets.isNotEmpty)
                            'Auto: ${t.presets.map((p) => '${p.description} ${money(p.unitPrice)}').join(', ')}',
                          if (t.taxPercent > 0) 'GST ${t.taxPercent}%',
                        ].join(' · '),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (t.isDefault)
                            const StatusChip(
                              'DEFAULT',
                              color: Color(0xFF2E7D32),
                            ),
                          IconButton(
                            tooltip: 'Delete',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              if (!await confirm(
                                context,
                                'Delete template?',
                                t.name,
                                action: 'Delete',
                                destructive: true,
                              )) {
                                return;
                              }
                              if (!context.mounted) return;
                              await runAction(context, () async {
                                await ref
                                    .read(apiProvider)
                                    .delete(
                                      '/billing/templates/${clinic.id}/${t.id}',
                                    );
                                ref.invalidate(templatesProvider);
                              }, success: 'Template deleted');
                            },
                          ),
                        ],
                      ),
                      onTap: () => showAdaptiveForm<void>(
                        context,
                        (_) => _TemplateForm(clinic: clinic, existing: t),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _ItemCtrl {
  _ItemCtrl({String desc = '', String price = '', this.preset = false})
    : desc = TextEditingController(text: desc),
      price = TextEditingController(text: price);
  final TextEditingController desc, price;
  bool preset;
  void dispose() {
    desc.dispose();
    price.dispose();
  }
}

class _TemplateForm extends ConsumerStatefulWidget {
  const _TemplateForm({required this.clinic, this.existing});
  final Clinic clinic;
  final BillTemplate? existing;
  @override
  ConsumerState<_TemplateForm> createState() => _TemplateFormState();
}

class _TemplateFormState extends ConsumerState<_TemplateForm> {
  final _form = GlobalKey<FormState>();
  late final BillTemplate? t = widget.existing;
  late final _name = TextEditingController(text: t?.name ?? '');
  late final _tax = TextEditingController(
    text: (t?.taxPercent ?? 0) > 0 ? '${t!.taxPercent}' : '',
  );
  late final _disc = TextEditingController(
    text: (t?.discountPercent ?? 0) > 0 ? '${t!.discountPercent}' : '',
  );
  late final _gstin = TextEditingController(text: t?.gstin ?? '');
  late final _header = TextEditingController(text: t?.headerText ?? '');
  late final _footer = TextEditingController(text: t?.footerText ?? '');
  late String? _doctorId = t?.doctorId;
  late bool _default = t?.isDefault ?? false;
  late final List<_ItemCtrl> _items = t == null
      ? [_ItemCtrl(desc: 'Consultation', preset: true)]
      : [
          for (final i in t!.items)
            _ItemCtrl(
              desc: i.description,
              price: i.unitPrice == i.unitPrice.roundToDouble()
                  ? '${i.unitPrice.toInt()}'
                  : '${i.unitPrice}',
              preset: i.preset,
            ),
        ];
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _tax, _disc, _gstin, _header, _footer]) {
      c.dispose();
    }
    for (final i in _items) {
      i.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final body = {
      'name': _name.text.trim(),
      'doctorId': _doctorId,
      'isDefault': _default,
      'taxPercent': double.tryParse(_tax.text) ?? 0,
      'discountPercent': double.tryParse(_disc.text) ?? 0,
      'gstin': _gstin.text.trim(),
      'headerText': _header.text.trim(),
      'footerText': _footer.text.trim(),
      'items': [
        for (final i in _items)
          {
            'description': i.desc.text.trim(),
            'qty': 1,
            'unitPrice': double.tryParse(i.price.text) ?? 0,
            'preset': i.preset,
          },
      ],
    };
    final api = ref.read(apiProvider);
    final ok = await runAction(context, () async {
      if (t == null) {
        await api.post('/billing/templates/${widget.clinic.id}', body: body);
      } else {
        await api.put(
          '/billing/templates/${widget.clinic.id}/${t!.id}',
          body: body,
        );
      }
      ref.invalidate(templatesProvider);
    }, success: 'Template saved');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    String? req(String? v) =>
        (v == null || v.trim().isEmpty) ? 'Required' : null;
    final doctors = widget.clinic.allDoctors;
    return Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t == null ? 'New bill template' : 'Edit template',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Template name',
              hintText: 'Dr. Rao — OPD',
            ),
            validator: req,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: _doctorId,
            decoration: const InputDecoration(labelText: 'For'),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('Whole clinic'),
              ),
              for (final d in doctors)
                DropdownMenuItem<String?>(
                  value: d.id,
                  child: Text('Dr. ${d.name}'),
                ),
            ],
            onChanged: (v) => setState(() => _doctorId = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Use as default'),
            subtitle: const Text('Picked automatically when billing'),
            value: _default,
            onChanged: (v) => setState(() => _default = v),
          ),
          const SizedBox(height: 4),
          Text('Items & prices', style: Theme.of(context).textTheme.titleSmall),
          const Text(
            'Tick "Every bill" for fixed charges such as the consultation fee. The rest become the price list.',
            style: TextStyle(fontSize: 12),
          ),
          for (var i = 0; i < _items.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 4,
                    child: TextFormField(
                      controller: _items[i].desc,
                      decoration: const InputDecoration(
                        labelText: 'Item',
                        isDense: true,
                      ),
                      validator: req,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _items[i].price,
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
                  Tooltip(
                    message: 'Added to every bill',
                    child: Checkbox(
                      value: _items[i].preset,
                      onChanged: (v) =>
                          setState(() => _items[i].preset = v ?? false),
                    ),
                  ),
                  IconButton(
                    onPressed: _items.length > 1
                        ? () => setState(() => _items.removeAt(i).dispose())
                        : null,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _items.add(_ItemCtrl())),
              icon: const Icon(Icons.add),
              label: const Text('Add item'),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _disc,
                  decoration: const InputDecoration(
                    labelText: 'Default discount %',
                    isDense: true,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _tax,
                  decoration: const InputDecoration(
                    labelText: 'GST / tax %',
                    isDense: true,
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _gstin,
            decoration: const InputDecoration(labelText: 'GSTIN (optional)'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _header,
            minLines: 2,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Bill header',
              hintText: 'Address · Reg. no · Timings',
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _footer,
            minLines: 2,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Bill footer',
              hintText: 'Get well soon! Bank / UPI details',
            ),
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
                : const Text('Save template'),
          ),
        ],
      ),
    );
  }
}
