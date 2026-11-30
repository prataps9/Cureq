import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../billing/billing_providers.dart';
import '../shell/shell.dart';

final reminderSettingsProvider = FutureProvider.autoDispose<ReminderSettings?>((
  ref,
) async {
  final clinic = ref.watch(sessionProvider.select((s) => s.clinic));
  if (clinic == null) return null;
  final data = await ref
      .read(apiProvider)
      .get('/reminders/${clinic.id}/settings');
  return ReminderSettings.fromJson((data as Map).cast<String, dynamic>());
});

final dueRemindersProvider = FutureProvider.autoDispose<List<DueReminder>>((
  ref,
) async {
  final clinic = ref.watch(sessionProvider.select((s) => s.clinic));
  if (clinic == null) return [];
  final data = await ref.read(apiProvider).get('/reminders/${clinic.id}/due');
  return asMapList(data['due']).map(DueReminder.fromJson).toList();
});

class RemindersPage extends ConsumerWidget {
  const RemindersPage({super.key});

  static IconData iconFor(String kind) => switch (kind) {
    'APPT_REMINDER' => Icons.event_available_outlined,
    'FOLLOWUP_REMINDER' => Icons.replay_circle_filled_outlined,
    _ => Icons.payments_outlined,
  };

  static String titleFor(String kind) => switch (kind) {
    'APPT_REMINDER' => 'Appointment',
    'FOLLOWUP_REMINDER' => 'Follow-up',
    _ => 'Payment due',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clinic = ref.watch(sessionProvider.select((s) => s.clinic));
    if (clinic == null) {
      return const PageFrame(
        title: 'WhatsApp reminders',
        child: EmptyState(
          icon: Icons.notifications_off_outlined,
          title: 'No clinic yet',
        ),
      );
    }
    final settings = ref.watch(reminderSettingsProvider);
    final due = ref.watch(dueRemindersProvider);

    void refresh() {
      ref.invalidate(reminderSettingsProvider);
      ref.invalidate(dueRemindersProvider);
    }

    Future<void> setFlag(String key, bool v) => runAction(context, () async {
      await ref
          .read(apiProvider)
          .put('/reminders/${clinic.id}/settings', body: {key: v});
      refresh();
    });

    return PageFrame(
      title: 'WhatsApp reminders',
      maxWidth: 800,
      actions: [
        IconButton(
          onPressed: refresh,
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
        ),
      ],
      child: ListView(
        children: [
          AsyncView<ReminderSettings?>(
            value: settings,
            onRetry: refresh,
            builder: (s) => s == null
                ? const SizedBox.shrink()
                : SectionCard(
                    title: 'What to remind patients about',
                    child: Column(
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Appointment reminders'),
                          subtitle: const Text(
                            'Today and tomorrow\'s booked appointments',
                          ),
                          value: s.appointments,
                          onChanged: (v) => setFlag('appointmentReminders', v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Follow-up reminders'),
                          subtitle: const Text(
                            'When the doctor set a follow-up date',
                          ),
                          value: s.followUps,
                          onChanged: (v) => setFlag('followUpReminders', v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Unpaid bill reminders'),
                          subtitle: const Text(
                            'Bills pending for more than a day',
                          ),
                          value: s.payments,
                          onChanged: (v) => setFlag('paymentReminders', v),
                        ),
                        const Divider(),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Send automatically'),
                          subtitle: Text(
                            s.cloudConfigured
                                ? 'The server sends due reminders every hour.'
                                : 'Needs the WhatsApp Cloud API on the server. Until then, tap Send on each reminder below.',
                          ),
                          value: s.autoSend,
                          onChanged: s.cloudConfigured || s.autoSend
                              ? (v) => setFlag('autoSend', v)
                              : null,
                        ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Ready to send',
            trailing:
                (settings.value?.cloudConfigured ?? false) &&
                    (due.value?.isNotEmpty ?? false)
                ? FilledButton.tonalIcon(
                    onPressed: () => runAction(context, () async {
                      final r = await ref
                          .read(apiProvider)
                          .post('/reminders/${clinic.id}/run');
                      refresh();
                      if (context.mounted) {
                        toast(
                          context,
                          'Sent ${r['sent']} · failed ${r['failed']}',
                        );
                      }
                    }),
                    icon: const Icon(Icons.send),
                    label: const Text('Send all'),
                  )
                : null,
            child: AsyncView<List<DueReminder>>(
              value: due,
              onRetry: refresh,
              builder: (list) => list.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('All caught up — nothing to send right now.'),
                    )
                  : Column(
                      children: [
                        for (final r in list)
                          _ReminderTile(
                            r,
                            clinicId: clinic.id,
                            onDone: refresh,
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReminderTile extends ConsumerWidget {
  const _ReminderTile(this.r, {required this.clinicId, required this.onDone});
  final DueReminder r;
  final String clinicId;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(child: Icon(RemindersPage.iconFor(r.kind))),
      title: Text(r.patientName),
      subtitle: Text(
        '${RemindersPage.titleFor(r.kind)} · ${r.dueLabel}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => showAdaptiveForm<void>(
        context,
        (_) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(r.patientName, style: Theme.of(context).textTheme.titleLarge),
            Text('+${r.phone}'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(r.message),
            ),
          ],
        ),
      ),
      trailing: FilledButton.icon(
        onPressed: () async {
          final link = r.waLink;
          if (link == null) return;
          final opened = await openWhatsApp(link);
          if (!context.mounted) return;
          if (!opened) {
            toast(
              context,
              'Could not open WhatsApp on this device.',
              error: true,
            );
            return;
          }
          // Staff now sends from WhatsApp; ask once so the reminder is not repeated.
          if (await confirm(
                context,
                'Did you send it?',
                'Mark the reminder for ${r.patientName} as sent so it is not shown again.',
                action: 'Yes, sent',
              ) &&
              context.mounted) {
            await runAction(context, () async {
              await ref
                  .read(apiProvider)
                  .post(
                    '/reminders/$clinicId/mark-sent',
                    body: {
                      'kind': r.kind,
                      'refId': r.refId,
                      'branchId': r.branchId,
                      'phone': r.phone,
                      'message': r.message,
                    },
                  );
              onDone();
            }, success: 'Marked as sent');
          }
        },
        icon: const Icon(Icons.chat, size: 18),
        label: const Text('Send'),
      ),
    );
  }
}
