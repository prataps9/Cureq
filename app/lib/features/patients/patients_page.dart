import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../shell/shell.dart';

final _patientsProvider = FutureProvider.autoDispose<List<Patient>>((
  ref,
) async {
  final data = await ref.read(apiProvider).get('/patients');
  return asMapList(data['patients']).map(Patient.fromJson).toList();
});

final _historyProvider = FutureProvider.autoDispose
    .family<List<VisitLog>, String>((ref, id) async {
      final data = await ref.read(apiProvider).get('/patients/id/$id/history');
      return asMapList(data['history']).map(VisitLog.fromJson).toList();
    });

class PatientsPage extends ConsumerStatefulWidget {
  const PatientsPage({super.key});
  @override
  ConsumerState<PatientsPage> createState() => _PatientsPageState();
}

class _PatientsPageState extends ConsumerState<PatientsPage> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final patients = ref.watch(_patientsProvider);
    return PageFrame(
      title: 'Patients',
      actions: [
        IconButton(
          onPressed: () => ref.invalidate(_patientsProvider),
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
        ),
      ],
      child: Column(
        children: [
          TextField(
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search by name or phone',
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: AsyncView<List<Patient>>(
              value: patients,
              onRetry: () => ref.invalidate(_patientsProvider),
              builder: (all) {
                final list = all
                    .where(
                      (p) =>
                          _q.isEmpty ||
                          p.name.toLowerCase().contains(_q) ||
                          (p.phone ?? '').contains(_q),
                    )
                    .toList();
                if (list.isEmpty) {
                  return const EmptyState(
                    icon: Icons.person_search,
                    title: 'No patients found',
                  );
                }
                return ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final p = list[i];
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(child: Text(initials(p.name))),
                        title: Text(p.name),
                        subtitle: Text(
                          [
                            if (p.phone != null) p.phone!,
                            if (p.age != null) '${p.age} yrs',
                            if (p.gender != null) p.gender!,
                            if (p.bloodGroup != null) p.bloodGroup!,
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => showAdaptiveForm<void>(
                          context,
                          (_) => _HistorySheet(p),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HistorySheet extends ConsumerWidget {
  const _HistorySheet(this.patient);
  final Patient patient;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(_historyProvider(patient.id));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(patient.name, style: Theme.of(context).textTheme.titleLarge),
        Text(
          'Visit history',
          style: TextStyle(color: Theme.of(context).colorScheme.outline),
        ),
        const SizedBox(height: 12),
        history.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Text(errorText(e)),
          data: (logs) => logs.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No visits recorded.'),
                )
              : Column(
                  children: [
                    for (final v in logs)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.medical_services_outlined),
                        title: Text(
                          '${niceDate(v.date)} · Dr. ${v.doctorName}',
                        ),
                        subtitle: Text(
                          [
                            if (v.chiefComplaint?.isNotEmpty == true)
                              v.chiefComplaint!,
                            if (v.notes?.isNotEmpty == true) v.notes!,
                            if (v.followUpDate?.isNotEmpty == true)
                              'Follow-up: ${v.followUpDate}',
                          ].join('\n'),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
