import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import '../shell/shell.dart';

final analyticsProvider = FutureProvider.autoDispose.family<Analytics, String>((
  ref,
  clinicId,
) async {
  final data = await ref.read(apiProvider).get('/analytics/$clinicId');
  return Analytics.fromJson((data as Map).cast<String, dynamic>());
});

final revenueProvider = FutureProvider.autoDispose.family<Revenue, String>((
  ref,
  clinicId,
) async {
  final data = await ref
      .read(apiProvider)
      .get('/features/clinics/$clinicId/revenue');
  return Revenue.fromJson((data as Map).cast<String, dynamic>());
});

final todayApptsProvider = FutureProvider.autoDispose
    .family<TodayAppointments, String>((ref, clinicId) async {
      final data = await ref
          .read(apiProvider)
          .get('/analytics/$clinicId/today-appointments');
      return TodayAppointments.fromJson((data as Map).cast<String, dynamic>());
    });

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clinic = ref.watch(sessionProvider.select((s) => s.clinic));
    if (clinic == null) {
      return const PageFrame(
        title: 'Dashboard',
        child: EmptyState(
          icon: Icons.local_hospital_outlined,
          title: 'No clinic yet',
          message: 'Finish clinic onboarding on the CureQ website, then sign in again.',
        ),
      );
    }
    final analytics = ref.watch(analyticsProvider(clinic.id));
    final revenue = ref.watch(revenueProvider(clinic.id));
    final appts = ref.watch(todayApptsProvider(clinic.id));

    Future<void> refresh() async {
      ref.invalidate(analyticsProvider(clinic.id));
      ref.invalidate(revenueProvider(clinic.id));
      ref.invalidate(todayApptsProvider(clinic.id));
      await ref.read(analyticsProvider(clinic.id).future);
    }

    return PageFrame(
      title: clinic.name,
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
      child: AsyncView<Analytics>(
        value: analytics,
        onRetry: refresh,
        builder: (a) => RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            children: [
              _Grid(
                children: [
                  StatCard(
                    label: 'Registered',
                    value: '${a.registered}',
                    icon: Icons.how_to_reg,
                  ),
                  StatCard(
                    label: 'In queue',
                    value: '${a.inQueue}',
                    icon: Icons.hourglass_bottom,
                    color: const Color(0xFFEF6C00),
                  ),
                  StatCard(
                    label: 'Served',
                    value: '${a.served}',
                    icon: Icons.check_circle_outline,
                    color: const Color(0xFF2E7D32),
                  ),
                  StatCard(
                    label: 'No-shows',
                    value: '${a.noShow}',
                    icon: Icons.person_off_outlined,
                    color: const Color(0xFFC62828),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (revenue.hasValue)
                _Grid(
                  columns: 3,
                  children: [
                    StatCard(
                      label: 'Revenue today',
                      value: money(revenue.requireValue.today),
                      icon: Icons.payments_outlined,
                    ),
                    StatCard(
                      label: 'Last 7 days',
                      value: money(revenue.requireValue.week),
                      icon: Icons.calendar_view_week,
                    ),
                    StatCard(
                      label: 'This month',
                      value: money(revenue.requireValue.month),
                      icon: Icons.calendar_month,
                    ),
                  ],
                ),
              const SizedBox(height: 12),
              _Grid(
                columns: 2,
                ratio: 1.7,
                children: [
                  SectionCard(
                    title: 'Patient volume (7 days)',
                    child: SizedBox(height: 190, child: _BarSeries(a.volume)),
                  ),
                  SectionCard(
                    title: 'Average wait (min)',
                    child: SizedBox(
                      height: 190,
                      child: _LineSeries(a.waitTrend),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (appts.hasValue) _AppointmentsCard(appts.requireValue),
              const SizedBox(height: 12),
              SectionCard(
                title: 'Doctor performance',
                child: a.doctors.isEmpty
                    ? const Text('No doctors yet.')
                    : Column(
                        children: [
                          for (final d in a.doctors)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                child: Text(initials(d.name)),
                              ),
                              title: Text('Dr. ${d.name}'),
                              subtitle: Text(d.speciality),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${d.served} served · ${d.avgMinutes} min avg',
                                  ),
                                  Text(
                                    '${d.noShowRate}% no-show',
                                    style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outline,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

/// Responsive grid: collapses to 2 columns on phones, 1 for 2-wide chart rows.
class _Grid extends StatelessWidget {
  const _Grid({required this.children, this.columns = 4, this.ratio = 2.4});
  final List<Widget> children;
  final int columns;
  final double ratio;
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        var cols = columns;
        if (c.maxWidth < 560) cols = columns >= 4 ? 2 : 1;
        if (c.maxWidth < 760 && columns == 3) cols = 1;
        const gap = 12.0;
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final ch in children) SizedBox(width: w, child: ch)],
        );
      },
    );
  }
}

class _AppointmentsCard extends StatelessWidget {
  const _AppointmentsCard(this.a);
  final TodayAppointments a;
  @override
  Widget build(BuildContext context) => SectionCard(
    title: "Today's appointments",
    trailing: Text(
      '${a.checkedIn}/${a.total} checked in · ${a.cancelled} cancelled',
    ),
    child: a.upcoming.isEmpty
        ? const Text('Nothing pending.')
        : Column(
            children: [
              for (final u in a.upcoming)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Text(
                    u.time,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  title: Text(u.patient),
                  subtitle: Text('Dr. ${u.doctor}'),
                ),
            ],
          ),
  );
}

class _BarSeries extends StatelessWidget {
  const _BarSeries(this.data);
  final List<({String label, double value})> data;
  @override
  Widget build(BuildContext context) {
    if (data.isEmpty) return const Center(child: Text('No data'));
    final c = Theme.of(context).colorScheme.primary;
    return BarChart(
      BarChartData(
        gridData: const FlGridData(drawVerticalLine: false),
        borderData: FlBorderData(show: false),
        titlesData: _titles(data),
        barGroups: [
          for (var i = 0; i < data.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: data[i].value,
                  color: c,
                  width: 18,
                  borderRadius: BorderRadius.circular(4),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _LineSeries extends StatelessWidget {
  const _LineSeries(this.data);
  final List<({String label, double value})> data;
  @override
  Widget build(BuildContext context) {
    if (data.isEmpty) return const Center(child: Text('No data'));
    final c = Theme.of(context).colorScheme.primary;
    return LineChart(
      LineChartData(
        gridData: const FlGridData(drawVerticalLine: false),
        borderData: FlBorderData(show: false),
        titlesData: _titles(data),
        minY: 0,
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (var i = 0; i < data.length; i++)
                FlSpot(i.toDouble(), data[i].value),
            ],
            isCurved: true,
            color: c,
            barWidth: 3,
            belowBarData: BarAreaData(
              show: true,
              color: c.withValues(alpha: .12),
            ),
          ),
        ],
      ),
    );
  }
}

FlTitlesData _titles(List<({String label, double value})> data) => FlTitlesData(
  topTitles: const AxisTitles(),
  rightTitles: const AxisTitles(),
  leftTitles: const AxisTitles(
    sideTitles: SideTitles(showTitles: true, reservedSize: 32),
  ),
  bottomTitles: AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      interval: 1,
      getTitlesWidget: (v, meta) {
        final i = v.toInt();
        if (i < 0 || i >= data.length || v != i.toDouble()) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(data[i].label, style: const TextStyle(fontSize: 11)),
        );
      },
    ),
  ),
);
