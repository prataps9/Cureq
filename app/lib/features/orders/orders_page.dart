import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../../widgets/context_bar.dart';
import '../shell/shell.dart';

class _OrdersKey {
  const _OrdersKey(this.branchId, this.lab);
  final String branchId;
  final bool lab;
  @override
  bool operator ==(Object o) =>
      o is _OrdersKey && o.branchId == branchId && o.lab == lab;
  @override
  int get hashCode => Object.hash(branchId, lab);
}

final _ordersProvider = FutureProvider.autoDispose
    .family<List<ClinicOrder>, _OrdersKey>((ref, k) async {
      // Refresh instantly when the pharmacy / lab changes an order elsewhere.
      final rt = ref.read(realtimeProvider)..joinBranch(k.branchId);
      final sub = rt.events
          .where(
            (e) =>
                e.name ==
                (k.lab ? 'lab:order-updated' : 'pharmacy:order-updated'),
          )
          .listen((_) => ref.invalidateSelf());
      ref.onDispose(sub.cancel);

      final data = await ref
          .read(apiProvider)
          .get(
            '/prescriptions/orders/${k.lab ? 'lab' : 'pharmacy'}/${k.branchId}',
          );
      return asMapList(data['orders'])
          .map((j) => ClinicOrder.fromJson(j, lab: k.lab))
          .toList();
    });

const _pharmacyFlow = ['PENDING', 'PROCESSING', 'READY', 'DISPENSED'];
const _labFlow = [
  'PENDING',
  'SAMPLE_COLLECTED',
  'PROCESSING',
  'REPORT_READY',
  'COMPLETED',
];

class OrdersPage extends ConsumerWidget {
  const OrdersPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branchId = ref.watch(workContextProvider).branchId;
    if (branchId == null) {
      return const PageFrame(
        title: 'Pharmacy & Lab',
        child: EmptyState(icon: Icons.medication, title: 'No branch available'),
      );
    }
    return DefaultTabController(
      length: 2,
      child: PageFrame(
        title: 'Pharmacy & Lab',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ContextBar(showDoctor: false),
            const TabBar(
              tabs: [
                Tab(icon: Icon(Icons.medication_outlined), text: 'Pharmacy'),
                Tab(icon: Icon(Icons.science_outlined), text: 'Lab'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _OrderList(
                    key: ValueKey('p$branchId'),
                    keyArgs: _OrdersKey(branchId, false),
                  ),
                  _OrderList(
                    key: ValueKey('l$branchId'),
                    keyArgs: _OrdersKey(branchId, true),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderList extends ConsumerWidget {
  const _OrderList({super.key, required this.keyArgs});
  final _OrdersKey keyArgs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(_ordersProvider(keyArgs));
    final flow = keyArgs.lab ? _labFlow : _pharmacyFlow;
    final done = keyArgs.lab ? 'COMPLETED' : 'DISPENSED';

    return AsyncView<List<ClinicOrder>>(
      value: orders,
      onRetry: () => ref.invalidate(_ordersProvider(keyArgs)),
      builder: (all) {
        if (all.isEmpty) {
          return EmptyState(
            icon: keyArgs.lab
                ? Icons.science_outlined
                : Icons.medication_outlined,
            title: 'No orders yet',
            message: 'Orders sent from a doctor\'s prescription appear here in real time.',
          );
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(_ordersProvider(keyArgs)),
          child: ListView.separated(
            padding: const EdgeInsets.only(top: 12, bottom: 24),
            itemCount: all.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final o = all[i];
              final idx = flow.indexOf(o.status);
              final next = (idx >= 0 && idx < flow.length - 1)
                  ? flow[idx + 1]
                  : null;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (o.tokenNo != null) ...[
                            Text(
                              o.tokenNo!,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              o.patientName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (o.urgent)
                            const Padding(
                              padding: EdgeInsets.only(right: 6),
                              child: StatusChip('URGENT'),
                            ),
                          StatusChip(o.status),
                        ],
                      ),
                      Text(
                        '${o.patientPhone}${o.doctorName == null ? '' : ' · Dr. ${o.doctorName}'} · ${niceDateTime(o.createdAt)}',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.outline,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final l in o.lines) Text('• $l'),
                      if (o.specialNotes?.isNotEmpty == true) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Note: ${o.specialNotes}',
                          style: const TextStyle(fontStyle: FontStyle.italic),
                        ),
                      ],
                      if (next != null && o.status != done) ...[
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.tonal(
                            onPressed: () => runAction(
                              context,
                              () async {
                                await ref
                                    .read(apiProvider)
                                    .put(
                                      '/prescriptions/orders/${keyArgs.lab ? 'lab' : 'pharmacy'}/${o.id}/status',
                                      body: {'status': next},
                                    );
                                ref.invalidate(_ordersProvider(keyArgs));
                              },
                              success:
                                  'Marked ${titleCase(next).toLowerCase()}',
                            ),
                            child: Text(
                              'Mark ${titleCase(next).toLowerCase()}',
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
