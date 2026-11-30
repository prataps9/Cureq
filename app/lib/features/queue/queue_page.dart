import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/realtime.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../../widgets/context_bar.dart';
import '../billing/new_invoice_form.dart';
import '../shell/shell.dart';

class QueueKey {
  const QueueKey(this.branchId, this.doctorId);
  final String branchId;
  final String doctorId;
  @override
  bool operator ==(Object other) =>
      other is QueueKey &&
      other.branchId == branchId &&
      other.doctorId == doctorId;
  @override
  int get hashCode => Object.hash(branchId, doctorId);
}

/// Live queue for one doctor: initial REST fetch + Socket.IO `queue:updated`.
class QueueNotifier extends AsyncNotifier<LiveQueue> {
  QueueNotifier(this.key);
  final QueueKey key;
  StreamSubscription<RealtimeEvent>? _sub;
  StreamSubscription<bool>? _conn;

  @override
  Future<LiveQueue> build() async {
    final rt = ref.read(realtimeProvider);
    rt.joinBranch(key.branchId);
    _sub = rt.events.listen((e) {
      if (e.name == 'queue:updated' &&
          e.data is Map &&
          e.data['doctorId'] == key.doctorId) {
        final list = (e.data['queue'] as List? ?? [])
            .whereType<Map>()
            .map((m) => QueueToken.fromJson(m.cast<String, dynamic>()))
            .toList();
        final current = state.value;
        if (current != null) state = AsyncData(current.copyWith(active: list));
        // Served/skipped lists only come from REST; refresh them quietly.
        _quietRefresh();
      }
    });
    // After a reconnect we may have missed events.
    _conn = rt.connection.listen((up) {
      if (up) _quietRefresh();
    });
    ref.onDispose(() {
      _sub?.cancel();
      _conn?.cancel();
    });
    return _fetch();
  }

  Future<LiveQueue> _fetch() async {
    final data = await ref
        .read(apiProvider)
        .get('/queues/${key.branchId}/live', query: {'doctorId': key.doctorId});
    return LiveQueue.fromJson((data as Map).cast<String, dynamic>());
  }

  Timer? _debounce;
  void _quietRefresh() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        state = AsyncData(await _fetch());
      } catch (_) {
        /* keep stale data */
      }
    });
  }

  Future<void> refresh() async {
    state = AsyncData(await _fetch());
  }

  String get _b => '/queues/${key.branchId}';
  ApiClient get _api => ref.read(apiProvider);

  Future<void> callNext({String? notes}) async {
    await _api.post(
      '$_b/next',
      body: {'doctorId': key.doctorId, 'notes': ?notes},
    );
    await refresh();
  }

  Future<void> skip(String tokenId) async {
    await _api.post(
      '$_b/skip',
      body: {'tokenId': tokenId, 'doctorId': key.doctorId},
    );
    await refresh();
  }

  Future<void> noShow(String tokenId) async {
    await _api.post(
      '$_b/noshow',
      body: {'tokenId': tokenId, 'doctorId': key.doctorId},
    );
    await refresh();
  }

  Future<void> recall(QueueToken t, String doctorName) => _api.post(
    '$_b/recall',
    body: {'tokenNo': t.tokenNo, 'doctorName': doctorName},
  );

  Future<void> nudge(String tokenId) => _api.post('$_b/nudge/$tokenId');

  Future<void> reorder(List<String> ids) async {
    await _api.post(
      '$_b/reorder',
      body: {'doctorId': key.doctorId, 'tokenIds': ids},
    );
    await refresh();
  }

  Future<void> addToken({
    required String name,
    required String phone,
    required String type,
    String? complaint,
  }) async {
    await _api.post(
      '$_b/token',
      body: {
        'doctorId': key.doctorId,
        'patientName': name,
        'patientPhone': phone,
        'type': type,
        'visitType': type == 'EMERGENCY' ? 'EMERGENCY' : 'NEW',
        if (complaint?.isNotEmpty ?? false) 'chiefComplaint': ?complaint,
      },
    );
    await refresh();
  }
}

final queueProvider = AsyncNotifierProvider.autoDispose
    .family<QueueNotifier, LiveQueue, QueueKey>(QueueNotifier.new);

class QueuePage extends ConsumerStatefulWidget {
  const QueuePage({super.key});
  @override
  ConsumerState<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends ConsumerState<QueuePage> {
  StreamSubscription<RealtimeEvent>? _alerts;
  bool _live = false;
  StreamSubscription<bool>? _connSub;

  @override
  void initState() {
    super.initState();
    final rt = ref.read(realtimeProvider);
    _live = rt.isConnected;
    _connSub = rt.connection.listen(
      (v) => mounted ? setState(() => _live = v) : null,
    );
  }

  @override
  void dispose() {
    _alerts?.cancel();
    _connSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctx = ref.watch(workContextProvider);
    final branch = ref.watch(currentBranchProvider);
    final session = ref.watch(sessionProvider);

    final ready = ctx.branchId != null && ctx.doctorId != null;
    final key = ready ? QueueKey(ctx.branchId!, ctx.doctorId!) : null;
    final doctor = branch?.doctors
        .where((d) => d.id == ctx.doctorId)
        .firstOrNull;

    return PageFrame(
      title: 'Live queue',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Tooltip(
            message: _live ? 'Live updates connected' : 'Reconnecting…',
            child: Icon(
              Icons.circle,
              size: 12,
              color: _live ? Colors.green : Colors.orange,
            ),
          ),
        ),
        if (key != null)
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => ref.read(queueProvider(key).notifier).refresh(),
            icon: const Icon(Icons.refresh),
          ),
      ],
      child: session.clinic == null || key == null
          ? const EmptyState(
              icon: Icons.groups_outlined,
              title: 'No doctor available',
              message: 'Add a doctor with a schedule in a branch to start managing a queue.',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ContextBar(),
                const SizedBox(height: 12),
                Expanded(
                  child: _QueueBody(queueKey: key, doctor: doctor),
                ),
              ],
            ),
    );
  }
}

class _QueueBody extends ConsumerWidget {
  const _QueueBody({required this.queueKey, required this.doctor});
  final QueueKey queueKey;
  final Doctor? doctor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(queueProvider(queueKey));
    final notifier = ref.read(queueProvider(queueKey).notifier);

    return AsyncView<LiveQueue>(
      value: q,
      onRetry: () => ref.invalidate(queueProvider(queueKey)),
      builder: (live) {
        final current = live.active.where((t) => t.inConsultation).firstOrNull;
        final waiting = live.active.where((t) => !t.inConsultation).toList();
        return DefaultTabController(
          length: 4,
          child: Column(
            children: [
              _NowServing(
                current: current,
                waitingCount: waiting.length,
                onNext: () => runAction(
                  context,
                  () => notifier.callNext(),
                  success: waiting.isEmpty
                      ? 'Consultation completed'
                      : 'Next patient called',
                ),
                onRecall: current == null
                    ? null
                    : () => runAction(
                        context,
                        () => notifier.recall(current, doctor?.name ?? ''),
                        success: 'Recall announced on the display',
                      ),
              ),
              const SizedBox(height: 8),
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  Tab(text: 'Waiting (${waiting.length})'),
                  Tab(text: 'Served (${live.served.length})'),
                  Tab(text: 'Skipped (${live.skipped.length})'),
                  Tab(text: 'No-show (${live.noShow.length})'),
                ],
              ),
              Expanded(
                child: Stack(
                  children: [
                    TabBarView(
                      children: [
                        _WaitingList(
                          tokens: waiting,
                          notifier: notifier,
                          doctor: doctor,
                          all: live.active,
                        ),
                        _SimpleList(
                          live.served,
                          empty: 'No patients served yet today.',
                          menuFor: (t) => _BillMenu(
                            token: t,
                            branchId: queueKey.branchId,
                            doctorId: queueKey.doctorId,
                          ),
                        ),
                        _SimpleList(live.skipped, empty: 'Nobody skipped.'),
                        _SimpleList(live.noShow, empty: 'No no-shows today.'),
                      ],
                    ),
                    Positioned(
                      right: 4,
                      bottom: 8,
                      child: FloatingActionButton.extended(
                        heroTag: 'add-token',
                        onPressed: () => _addWalkIn(context, notifier),
                        icon: const Icon(Icons.person_add_alt_1),
                        label: const Text('Walk-in'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _addWalkIn(BuildContext context, QueueNotifier notifier) async {
    await showAdaptiveForm<void>(
      context,
      (c) => _WalkInForm(notifier: notifier),
    );
  }
}

class _NowServing extends StatelessWidget {
  const _NowServing({
    required this.current,
    required this.waitingCount,
    required this.onNext,
    this.onRecall,
  });
  final QueueToken? current;
  final int waitingCount;
  final VoidCallback onNext;
  final VoidCallback? onRecall;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: Card(
        color: t.colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 16,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'NOW SERVING',
                    style: t.textTheme.labelSmall?.copyWith(
                      letterSpacing: 1.4,
                      color: t.colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    current?.tokenNo ?? '—',
                    style: t.textTheme.displaySmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: t.colorScheme.onPrimaryContainer,
                    ),
                  ),
                  Text(
                    current == null
                        ? '$waitingCount waiting'
                        : '${current!.patientName} · $waitingCount waiting',
                    style: TextStyle(color: t.colorScheme.onPrimaryContainer),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onRecall != null)
                    OutlinedButton.icon(
                      onPressed: onRecall,
                      icon: const Icon(Icons.campaign_outlined),
                      label: const Text('Recall'),
                    ),
                  FilledButton.icon(
                    onPressed: (current == null && waitingCount == 0)
                        ? null
                        : onNext,
                    icon: Icon(
                      waitingCount == 0 && current != null
                          ? Icons.check
                          : Icons.skip_next,
                    ),
                    label: Text(
                      waitingCount == 0 && current != null
                          ? 'Finish'
                          : 'Call next',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WaitingList extends StatelessWidget {
  const _WaitingList({
    required this.tokens,
    required this.notifier,
    required this.doctor,
    required this.all,
  });
  final List<QueueToken> tokens;
  final QueueNotifier notifier;
  final Doctor? doctor;
  final List<QueueToken> all;

  @override
  Widget build(BuildContext context) {
    if (tokens.isEmpty) {
      return const EmptyState(
        icon: Icons.event_seat_outlined,
        title: 'Queue is empty',
        message: 'New check-ins appear here instantly.',
      );
    }
    return ReorderableListView.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 90),
      buildDefaultDragHandles: false,
      itemCount: tokens.length,
      onReorderItem: (oldIndex, newIndex) {
        final ids = tokens.map((t) => t.id).toList();
        ids.insert(newIndex, ids.removeAt(oldIndex));
        // Keep the patient currently in consultation at the front.
        final consulting = all.where((t) => t.inConsultation).map((t) => t.id);
        runAction(context, () => notifier.reorder([...consulting, ...ids]));
      },
      itemBuilder: (c, i) {
        final t = tokens[i];
        return Padding(
          key: ValueKey(t.id),
          padding: const EdgeInsets.only(bottom: 8),
          child: _TokenTile(
            t,
            position: i + 1,
            leading: ReorderableDragStartListener(
              index: i,
              child: const Icon(Icons.drag_indicator),
            ),
            menu: PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'nudge':
                    await runAction(
                      context,
                      () => notifier.nudge(t.id),
                      success: 'Patient notified',
                    );
                  case 'skip':
                    await runAction(
                      context,
                      () => notifier.skip(t.id),
                      success: '${t.tokenNo} skipped',
                    );
                  case 'noshow':
                    if (await confirm(
                          context,
                          'Mark no-show?',
                          '${t.patientName} (${t.tokenNo}) will be removed from the queue.',
                          action: 'Mark no-show',
                          destructive: true,
                        ) &&
                        context.mounted) {
                      await runAction(
                        context,
                        () => notifier.noShow(t.id),
                        success: '${t.tokenNo} marked no-show',
                      );
                    }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'nudge',
                  child: ListTile(
                    leading: Icon(Icons.notifications_active_outlined),
                    title: Text('Nudge patient'),
                  ),
                ),
                PopupMenuItem(
                  value: 'skip',
                  child: ListTile(
                    leading: Icon(Icons.skip_next),
                    title: Text('Skip'),
                  ),
                ),
                PopupMenuItem(
                  value: 'noshow',
                  child: ListTile(
                    leading: Icon(Icons.person_off_outlined),
                    title: Text('No-show'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SimpleList extends StatelessWidget {
  const _SimpleList(this.tokens, {required this.empty, this.menuFor});
  final List<QueueToken> tokens;
  final String empty;
  final Widget Function(QueueToken)? menuFor;
  @override
  Widget build(BuildContext context) {
    if (tokens.isEmpty) {
      return EmptyState(icon: Icons.inbox_outlined, title: empty);
    }
    return ListView.separated(
      padding: const EdgeInsets.only(top: 8, bottom: 90),
      itemCount: tokens.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) =>
          _TokenTile(tokens[i], menu: menuFor?.call(tokens[i])),
    );
  }
}

class _TokenTile extends StatelessWidget {
  const _TokenTile(this.t, {this.position, this.leading, this.menu});
  final QueueToken t;
  final int? position;
  final Widget? leading;
  final Widget? menu;
  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 8)],
            Container(
              width: 74,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: th.colorScheme.primary.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                t.tokenNo,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: th.colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.patientName,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    [
                      t.patientPhone,
                      if (t.chiefComplaint?.isNotEmpty == true)
                        t.chiefComplaint!,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: th.textTheme.bodySmall?.copyWith(
                      color: th.colorScheme.outline,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    children: [
                      if (t.type != 'GENERAL') StatusChip(t.type),
                      if (t.visitType == 'FOLLOW_UP')
                        const StatusChip('FOLLOW_UP', color: Color(0xFF6A1B9A)),
                      if (t.seatStatus == 'WAITING_OUTSIDE')
                        const StatusChip('OUTSIDE', color: Color(0xFFEF6C00)),
                      if (t.status != 'WAITING') StatusChip(t.status),
                    ],
                  ),
                ],
              ),
            ),
            if (position != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Column(
                  children: [
                    Text(
                      '#$position',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text('~${t.estimatedWait}m', style: th.textTheme.bodySmall),
                  ],
                ),
              ),
            ?menu,
          ],
        ),
      ),
    );
  }
}

class _WalkInForm extends StatefulWidget {
  const _WalkInForm({required this.notifier});
  final QueueNotifier notifier;
  @override
  State<_WalkInForm> createState() => _WalkInFormState();
}

class _WalkInFormState extends State<_WalkInForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _complaint = TextEditingController();
  String _type = 'GENERAL';
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _complaint.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final ok = await runAction(
      context,
      () => widget.notifier.addToken(
        name: _name.text.trim(),
        phone: _phone.text.trim(),
        type: _type,
        complaint: _complaint.text.trim(),
      ),
      success: 'Token issued',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Add walk-in patient',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Patient name'),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Required' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone'),
            validator: (v) => (v == null || v.trim().length < 6)
                ? 'Enter a phone number'
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _complaint,
            decoration: const InputDecoration(
              labelText: 'Chief complaint (optional)',
            ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'GENERAL', label: Text('General')),
              ButtonSegment(value: 'PRIORITY', label: Text('Priority')),
              ButtonSegment(value: 'EMERGENCY', label: Text('Emergency')),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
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
                : const Text('Issue token'),
          ),
        ],
      ),
    );
  }
}

/// Per-patient billing actions on the Served tab.
class _BillMenu extends ConsumerWidget {
  const _BillMenu({
    required this.token,
    required this.branchId,
    required this.doctorId,
  });
  final QueueToken token;
  final String branchId;
  final String doctorId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      tooltip: 'Bill',
      icon: const Icon(Icons.receipt_long_outlined),
      onSelected: (v) async {
        if (v == 'quick') {
          try {
            final inv = await ref
                .read(apiProvider)
                .post('/billing/$branchId/from-token/${token.id}');
            if (context.mounted) {
              final m = ScaffoldMessenger.of(context);
              m.hideCurrentSnackBar();
              m.showSnackBar(
                SnackBar(
                  content: Text(
                    'Bill ${inv['invoiceNo']} created for ${token.patientName}',
                  ),
                  behavior: SnackBarBehavior.floating,
                  action: SnackBarAction(
                    label: 'VIEW',
                    onPressed: () => context.go('/billing'),
                  ),
                ),
              );
            }
          } catch (e) {
            if (context.mounted) toast(context, errorText(e), error: true);
          }
        } else {
          await showAdaptiveForm<void>(
            context,
            (_) => NewInvoiceForm(
              onCreated: () {},
              prefill: InvoicePrefill(
                name: token.patientName,
                phone: token.patientPhone,
                doctorId: doctorId,
                tokenId: token.id,
              ),
            ),
          );
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: 'quick',
          child: ListTile(
            leading: Icon(Icons.flash_on),
            title: Text('Quick bill (template)'),
          ),
        ),
        PopupMenuItem(
          value: 'custom',
          child: ListTile(
            leading: Icon(Icons.auto_awesome),
            title: Text('Custom / AI bill…'),
          ),
        ),
      ],
    );
  }
}
