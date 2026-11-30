import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../../widgets/context_bar.dart';
import '../shell/shell.dart';

class _ApptKey {
  const _ApptKey(this.branchId, this.doctorId, this.date);
  final String branchId;
  final String? doctorId;
  final String date;
  @override
  bool operator ==(Object o) =>
      o is _ApptKey &&
      o.branchId == branchId &&
      o.doctorId == doctorId &&
      o.date == date;
  @override
  int get hashCode => Object.hash(branchId, doctorId, date);
}

final _appointmentsProvider = FutureProvider.autoDispose
    .family<List<Appointment>, _ApptKey>((ref, k) async {
      final clinicId = ref.read(sessionProvider).clinic!.id;
      final data = await ref
          .read(apiProvider)
          .get(
            '/appointments/$clinicId',
            query: {
              'branchId': k.branchId,
              'date': k.date,
              if (k.doctorId != null) 'doctorId': k.doctorId,
            },
          );
      return asMapList(data['appointments']).map(Appointment.fromJson).toList();
    });

final _waitlistProvider = FutureProvider.autoDispose
    .family<List<WaitlistEntry>, String>((ref, date) async {
      final clinicId = ref.read(sessionProvider).clinic!.id;
      final data = await ref
          .read(apiProvider)
          .get('/features/clinics/$clinicId/waitlist', query: {'date': date});
      return asMapList(data['entries']).map(WaitlistEntry.fromJson).toList();
    });

class AppointmentsPage extends ConsumerStatefulWidget {
  const AppointmentsPage({super.key});
  @override
  ConsumerState<AppointmentsPage> createState() => _AppointmentsPageState();
}

class _AppointmentsPageState extends ConsumerState<AppointmentsPage> {
  DateTime _date = DateTime.now();

  Future<void> _pick() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d != null) setState(() => _date = d);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final ctx = ref.watch(workContextProvider);
    final date = ymd(_date);
    final isDoctor = session.doctorProfileId != null;

    if (session.clinic == null || ctx.branchId == null) {
      return const PageFrame(
        title: 'Appointments',
        child: EmptyState(icon: Icons.event_busy, title: 'No branch available'),
      );
    }
    // Doctors only see their own appointments; admins see the selected doctor's.
    final key = _ApptKey(
      ctx.branchId!,
      isDoctor ? session.doctorProfileId : null,
      date,
    );
    final appts = ref.watch(_appointmentsProvider(key));
    final waitlist = ref.watch(_waitlistProvider(date));

    Future<void> refresh() async {
      ref.invalidate(_appointmentsProvider(key));
      ref.invalidate(_waitlistProvider(date));
    }

    return PageFrame(
      title: 'Appointments',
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
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: () => setState(
                    () => _date = _date.subtract(const Duration(days: 1)),
                  ),
                  icon: const Icon(Icons.chevron_left),
                ),
                OutlinedButton.icon(
                  onPressed: _pick,
                  icon: const Icon(Icons.calendar_today, size: 18),
                  label: Text(niceDate(_date)),
                ),
                IconButton(
                  onPressed: () => setState(
                    () => _date = _date.add(const Duration(days: 1)),
                  ),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: AsyncView<List<Appointment>>(
              value: appts,
              onRetry: refresh,
              builder: (list) => RefreshIndicator(
                onRefresh: () async {
                  await refresh();
                },
                child: ListView(
                  children: [
                    if (list.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: EmptyState(
                          icon: Icons.event_available,
                          title: 'No appointments on this day',
                        ),
                      ),
                    for (final a in list)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _ApptTile(a, onChanged: refresh),
                      ),
                    if (waitlist.hasValue &&
                        waitlist.requireValue.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      SectionCard(
                        title: 'Pre-registered (waitlist)',
                        child: Column(
                          children: [
                            for (final w in waitlist.requireValue)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.how_to_reg_outlined),
                                title: Text(w.patientName),
                                subtitle: Text(
                                  'Dr. ${w.doctorName} · ${w.patientPhone}'
                                  '${w.chiefComplaint == null ? '' : ' · ${w.chiefComplaint}'}',
                                ),
                                trailing: TextButton(
                                  onPressed: () => runAction(context, () async {
                                    await ref
                                        .read(apiProvider)
                                        .post(
                                          '/features/waitlist/${w.id}/convert',
                                        );
                                    await refresh();
                                  }, success: 'Added to live queue'),
                                  child: const Text('Check in'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ApptTile extends ConsumerWidget {
  const _ApptTile(this.a, {required this.onChanged});
  final Appointment a;
  final Future<void> Function() onChanged;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.read(apiProvider);
    return Card(
      child: ListTile(
        leading: Container(
          width: 62,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            a.timeSlot,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        title: Text(a.patientName),
        subtitle: Text('Dr. ${a.doctorName} · ${a.patientPhone}'),
        trailing: Wrap(
          spacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusChip(a.status),
            if (a.status == 'BOOKED')
              PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'checkin') {
                    await runAction(context, () async {
                      await api.post('/appointments/${a.id}/checkin');
                      await onChanged();
                    }, success: '${a.patientName} checked in');
                  } else if (await confirm(
                        context,
                        'Cancel appointment?',
                        '${a.patientName} at ${a.timeSlot}.',
                        action: 'Cancel appointment',
                        destructive: true,
                      ) &&
                      context.mounted) {
                    await runAction(context, () async {
                      await api.patch('/appointments/${a.id}/cancel');
                      await onChanged();
                    }, success: 'Appointment cancelled');
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'checkin',
                    child: ListTile(
                      leading: Icon(Icons.login),
                      title: Text('Check in'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'cancel',
                    child: ListTile(
                      leading: Icon(Icons.cancel_outlined),
                      title: Text('Cancel'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
