import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../shell/shell.dart';
import 'templates_card.dart';

class ClinicPage extends ConsumerWidget {
  const ClinicPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clinic = ref.watch(sessionProvider.select((s) => s.clinic));
    if (clinic == null) {
      return const PageFrame(
        title: 'Clinic',
        child: EmptyState(
          icon: Icons.local_hospital_outlined,
          title: 'No clinic yet',
        ),
      );
    }
    return PageFrame(
      title: 'Clinic',
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: () => runAction(
            context,
            () => ref.read(sessionProvider.notifier).refreshClinic(),
          ),
          icon: const Icon(Icons.refresh),
        ),
      ],
      child: ListView(
        children: [
          _ProfileCard(clinic),
          const SizedBox(height: 12),
          _DoctorsCard(clinic),
          const SizedBox(height: 12),
          TemplatesCard(clinic),
          const SizedBox(height: 12),
          for (final b in clinic.branches) ...[
            _BranchCard(clinic: clinic, branch: b),
            const SizedBox(height: 12),
          ],
          OutlinedButton.icon(
            onPressed: () =>
                showAdaptiveForm<void>(context, (_) => _AddBranchForm(clinic)),
            icon: const Icon(Icons.add_business_outlined),
            label: const Text('Add branch'),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _ProfileCard extends ConsumerWidget {
  const _ProfileCard(this.clinic);
  final Clinic clinic;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SectionCard(
      title: clinic.name,
      trailing: StatusChip(
        clinic.plan,
        color: Theme.of(context).colorScheme.primary,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(clinic.speciality),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Subscription plan:'),
              for (final p in const ['FREE', 'STARTER', 'PRO', 'CHAIN'])
                ChoiceChip(
                  label: Text(titleCase(p)),
                  selected: clinic.plan == p,
                  onSelected: clinic.plan == p
                      ? null
                      : (_) async {
                          if (!await confirm(
                            context,
                            'Change plan?',
                            'Switch ${clinic.name} to the ${titleCase(p)} plan.',
                            action: 'Change plan',
                          )) {
                            return;
                          }
                          if (!context.mounted) return;
                          await runAction(context, () async {
                            await ref
                                .read(apiProvider)
                                .put(
                                  '/clinics/${clinic.id}/plan',
                                  body: {'plan': p},
                                );
                            await ref
                                .read(sessionProvider.notifier)
                                .refreshClinic();
                          }, success: 'Plan updated');
                        },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DoctorsCard extends ConsumerWidget {
  const _DoctorsCard(this.clinic);
  final Clinic clinic;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final doctors = clinic.allDoctors;
    return SectionCard(
      title: 'Doctors (${doctors.length})',
      trailing: FilledButton.tonalIcon(
        onPressed: () =>
            showAdaptiveForm<void>(context, (_) => _AddDoctorForm(clinic)),
        icon: const Icon(Icons.person_add_alt),
        label: const Text('Add'),
      ),
      child: doctors.isEmpty
          ? const Text('No doctors yet. Add one to start issuing tokens.')
          : Column(
              children: [
                for (final d in doctors)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(child: Text(initials(d.name))),
                    title: Text('Dr. ${d.name}'),
                    subtitle: Text(
                      [d.speciality, if (d.email != null) d.email!].join(' · '),
                    ),
                    trailing: IconButton(
                      tooltip: 'Remove from clinic',
                      icon: const Icon(Icons.person_remove_outlined),
                      onPressed: () async {
                        if (!await confirm(
                          context,
                          'Remove doctor?',
                          'Dr. ${d.name} will be removed from all branches of this clinic.',
                          action: 'Remove',
                          destructive: true,
                        )) {
                          return;
                        }
                        if (!context.mounted) return;
                        await runAction(context, () async {
                          await ref
                              .read(apiProvider)
                              .delete('/clinics/${clinic.id}/doctors/${d.id}');
                          await ref
                              .read(sessionProvider.notifier)
                              .refreshClinic();
                        }, success: 'Doctor removed');
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}

class _BranchCard extends ConsumerWidget {
  const _BranchCard({required this.clinic, required this.branch});
  final Clinic clinic;
  final Branch branch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SectionCard(
      title: branch.name,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${branch.address} · ${branch.phone}'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.event_seat_outlined),
                label: Text('Waiting seats: ${branch.waitingSeats}'),
                onPressed: () => showAdaptiveForm<void>(
                  context,
                  (_) => _SeatsForm(clinic.id, branch),
                ),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.tv_outlined),
                label: const Text('TV announcements'),
                onPressed: () => showAdaptiveForm<void>(
                  context,
                  (_) => _AnnouncementsForm(branch),
                ),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.campaign_outlined),
                label: const Text('Broadcast'),
                onPressed: () => showAdaptiveForm<void>(
                  context,
                  (_) => _BroadcastForm(branch),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Small helper so each form handles busy state + errors the same way.
mixin _Submitting<T extends StatefulWidget> on State<T> {
  bool busy = false;
  Future<void> submit(Future<void> Function() action, String success) async {
    setState(() => busy = true);
    final ok = await runAction(context, action, success: success);
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.pop(context);
  }
}

Widget _submitButton(bool busy, VoidCallback onPressed, String label) =>
    FilledButton(
      onPressed: busy ? null : onPressed,
      child: busy
          ? const SizedBox(
              height: 20,
              width: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    );

class _SeatsForm extends ConsumerStatefulWidget {
  const _SeatsForm(this.clinicId, this.branch);
  final String clinicId;
  final Branch branch;
  @override
  ConsumerState<_SeatsForm> createState() => _SeatsFormState();
}

class _SeatsFormState extends ConsumerState<_SeatsForm> with _Submitting {
  late int seats = widget.branch.waitingSeats;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Waiting room seats', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 4),
      const Text(
        'When all seats are taken, new patients are asked to wait outside and are called in as seats free up.',
      ),
      const SizedBox(height: 16),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton.filledTonal(
            onPressed: seats > 1 ? () => setState(() => seats--) : null,
            icon: const Icon(Icons.remove),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              '$seats',
              style: Theme.of(context).textTheme.displaySmall,
            ),
          ),
          IconButton.filledTonal(
            onPressed: seats < 200 ? () => setState(() => seats++) : null,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      const SizedBox(height: 20),
      _submitButton(
        busy,
        () => submit(() async {
          await ref
              .read(apiProvider)
              .put(
                '/clinics/${widget.clinicId}/branches/${widget.branch.id}/seats',
                body: {'waitingSeats': seats},
              );
          await ref.read(sessionProvider.notifier).refreshClinic();
        }, 'Seats updated'),
        'Save',
      ),
    ],
  );
}

class _AnnouncementsForm extends ConsumerStatefulWidget {
  const _AnnouncementsForm(this.branch);
  final Branch branch;
  @override
  ConsumerState<_AnnouncementsForm> createState() => _AnnouncementsFormState();
}

class _AnnouncementsFormState extends ConsumerState<_AnnouncementsForm>
    with _Submitting {
  final _ctrl = TextEditingController();
  bool loaded = false;
  String? loadError;

  @override
  void initState() {
    super.initState();
    ref
        .read(apiProvider)
        .get('/notifications/${widget.branch.id}/announcements')
        .then((d) {
          if (!mounted) return;
          setState(() {
            _ctrl.text = ((d['announcements'] as List?) ?? []).join('\n');
            loaded = true;
          });
        })
        .catchError((Object e) {
          if (mounted) setState(() => loadError = errorText(e));
        });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Waiting-room TV ticker',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 4),
      const Text(
        'One message per line (max 10). Shown on the clinic display screen.',
      ),
      const SizedBox(height: 12),
      if (loadError != null)
        Text(
          loadError!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        )
      else if (!loaded)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        )
      else
        TextField(
          controller: _ctrl,
          minLines: 4,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: 'Free health checkup camp this Sunday',
          ),
        ),
      const SizedBox(height: 16),
      _submitButton(
        busy || !loaded,
        () => submit(() async {
          final messages = _ctrl.text
              .split('\n')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
          await ref
              .read(apiProvider)
              .post(
                '/notifications/${widget.branch.id}/announcements',
                body: {'messages': messages},
              );
        }, 'Announcements saved'),
        'Save',
      ),
    ],
  );
}

class _BroadcastForm extends ConsumerStatefulWidget {
  const _BroadcastForm(this.branch);
  final Branch branch;
  @override
  ConsumerState<_BroadcastForm> createState() => _BroadcastFormState();
}

class _BroadcastFormState extends ConsumerState<_BroadcastForm>
    with _Submitting {
  final _msg = TextEditingController();
  String? doctorId;

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final doctors = widget.branch.doctors;
    doctorId ??= doctors.isEmpty ? null : doctors.first.id;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Broadcast to waiting patients',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        const Text(
          'Sends a message to everyone currently waiting for the selected doctor.',
        ),
        const SizedBox(height: 12),
        if (doctors.isEmpty)
          const Text('No doctors in this branch.')
        else ...[
          DropdownButtonFormField<String>(
            initialValue: doctorId,
            decoration: const InputDecoration(labelText: 'Doctor'),
            items: [
              for (final d in doctors)
                DropdownMenuItem(value: d.id, child: Text('Dr. ${d.name}')),
            ],
            onChanged: (v) => setState(() => doctorId = v),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _msg,
            minLines: 3,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: 'Message',
              hintText: 'Doctor is running 15 minutes late.',
            ),
          ),
          const SizedBox(height: 16),
          _submitButton(busy, () {
            if (_msg.text.trim().isEmpty) return;
            submit(() async {
              await ref
                  .read(apiProvider)
                  .post(
                    '/notifications/broadcast',
                    body: {
                      'branchId': widget.branch.id,
                      'doctorId': doctorId,
                      'message': _msg.text.trim(),
                    },
                  );
            }, 'Broadcast sent');
          }, 'Send'),
        ],
      ],
    );
  }
}

class _AddBranchForm extends ConsumerStatefulWidget {
  const _AddBranchForm(this.clinic);
  final Clinic clinic;
  @override
  ConsumerState<_AddBranchForm> createState() => _AddBranchFormState();
}

class _AddBranchFormState extends ConsumerState<_AddBranchForm>
    with _Submitting {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String? req(String? v) =>
        (v == null || v.trim().isEmpty) ? 'Required' : null;
    return Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Add branch', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Branch name'),
            validator: req,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _address,
            decoration: const InputDecoration(labelText: 'Address'),
            validator: req,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone'),
            validator: req,
          ),
          const SizedBox(height: 20),
          _submitButton(busy, () {
            if (!_form.currentState!.validate()) return;
            submit(() async {
              await ref
                  .read(apiProvider)
                  .post(
                    '/clinics/${widget.clinic.id}/branches',
                    body: {
                      'name': _name.text.trim(),
                      'address': _address.text.trim(),
                      'phone': _phone.text.trim(),
                    },
                  );
              await ref.read(sessionProvider.notifier).refreshClinic();
            }, 'Branch added');
          }, 'Add branch'),
        ],
      ),
    );
  }
}

class _AddDoctorForm extends ConsumerStatefulWidget {
  const _AddDoctorForm(this.clinic);
  final Clinic clinic;
  @override
  ConsumerState<_AddDoctorForm> createState() => _AddDoctorFormState();
}

class _AddDoctorFormState extends ConsumerState<_AddDoctorForm>
    with _Submitting {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _phone = TextEditingController();
  final _speciality = TextEditingController(text: 'General Physician');
  final _days = <int>{1, 2, 3, 4, 5, 6};
  late String _branchId = widget.clinic.branches.first.id;

  @override
  void dispose() {
    for (final c in [_name, _email, _password, _phone, _speciality]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String? req(String? v) =>
        (v == null || v.trim().isEmpty) ? 'Required' : null;
    const dayNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    return Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Add doctor', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Full name'),
            validator: req,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _speciality,
            decoration: const InputDecoration(labelText: 'Speciality'),
            validator: req,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Login email'),
            validator: (v) =>
                (v == null || !v.contains('@')) ? 'Enter a valid email' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _password,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Temporary password'),
            validator: (v) =>
                (v == null || v.length < 6) ? 'At least 6 characters' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone (optional)'),
          ),
          const SizedBox(height: 12),
          if (widget.clinic.branches.length > 1)
            DropdownButtonFormField<String>(
              initialValue: _branchId,
              decoration: const InputDecoration(labelText: 'Branch'),
              items: [
                for (final b in widget.clinic.branches)
                  DropdownMenuItem(value: b.id, child: Text(b.name)),
              ],
              onChanged: (v) => setState(() => _branchId = v!),
            ),
          const SizedBox(height: 12),
          const Text('Works on (09:00 – 17:00)'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              for (var d = 0; d < 7; d++)
                FilterChip(
                  label: Text(dayNames[d]),
                  selected: _days.contains(d),
                  onSelected: (on) =>
                      setState(() => on ? _days.add(d) : _days.remove(d)),
                ),
            ],
          ),
          const SizedBox(height: 20),
          _submitButton(busy, () {
            if (!_form.currentState!.validate()) return;
            if (_days.isEmpty) {
              toast(context, 'Pick at least one working day.', error: true);
              return;
            }
            submit(() async {
              await ref
                  .read(apiProvider)
                  .post(
                    '/clinics/${widget.clinic.id}/doctors',
                    body: {
                      'name': _name.text.trim(),
                      'email': _email.text.trim(),
                      'password': _password.text,
                      'phone': _phone.text.trim(),
                      'speciality': _speciality.text.trim(),
                      'branchId': _branchId,
                      // A doctor only appears in a branch through a schedule row.
                      'schedules': [
                        for (final d in _days)
                          {
                            'dayOfWeek': d,
                            'startTime': '09:00',
                            'endTime': '17:00',
                          },
                      ],
                    },
                  );
              await ref.read(sessionProvider.notifier).refreshClinic();
            }, 'Doctor added');
          }, 'Add doctor'),
        ],
      ),
    );
  }
}
