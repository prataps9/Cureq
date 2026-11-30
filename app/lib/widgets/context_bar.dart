import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/providers.dart';

/// Branch (and optionally doctor) pickers shared by queue / billing / orders.
class ContextBar extends ConsumerWidget {
  const ContextBar({super.key, this.showDoctor = true, this.trailing});
  final bool showDoctor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final clinic = session.clinic;
    final ctx = ref.watch(workContextProvider);
    final branch = ref.watch(currentBranchProvider);
    if (clinic == null) return const SizedBox.shrink();

    final branches = session.doctorProfileId == null
        ? clinic.branches
        : clinic.branches
              .where(
                (b) => b.doctors.any((d) => d.id == session.doctorProfileId),
              )
              .toList();
    final doctors = branch?.doctors ?? const [];
    final canPickDoctor = showDoctor && session.doctorProfileId == null;

    Widget dropdown<T>(
      String label,
      T? value,
      List<DropdownMenuItem<T>> items,
      ValueChanged<T?> onChanged,
    ) => SizedBox(
      width: 230,
      child: DropdownButtonFormField<T>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: items,
        onChanged: onChanged,
      ),
    );

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (branches.length > 1 || !showDoctor)
          dropdown<String>(
            'Branch',
            ctx.branchId,
            [
              for (final b in branches)
                DropdownMenuItem(
                  value: b.id,
                  child: Text(b.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            (v) => v == null
                ? null
                : ref.read(workContextProvider.notifier).selectBranch(v),
          ),
        if (canPickDoctor && doctors.isNotEmpty)
          dropdown<String>(
            'Doctor',
            doctors.any((d) => d.id == ctx.doctorId) ? ctx.doctorId : null,
            [
              for (final d in doctors)
                DropdownMenuItem(
                  value: d.id,
                  child: Text('Dr. ${d.name}', overflow: TextOverflow.ellipsis),
                ),
            ],
            (v) => v == null
                ? null
                : ref.read(workContextProvider.notifier).selectDoctor(v),
          ),
        ?trailing,
      ],
    );
  }
}
