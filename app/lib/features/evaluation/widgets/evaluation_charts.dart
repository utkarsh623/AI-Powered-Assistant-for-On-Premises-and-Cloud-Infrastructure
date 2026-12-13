import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'package:infra_assist/core/models/evaluation_models.dart';

class EvalQualityBarChartCard extends StatelessWidget {
  const EvalQualityBarChartCard({required this.runs, super.key});

  final List<EvalRunItem> runs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chartRuns = runs.where((r) => r.summary != null).take(6).toList();

    final hitColor = scheme.primary;
    final mrrColor = scheme.secondary;
    final supportColor = scheme.tertiary;
    const refusalColor = Color(0xFF8E24AA);
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 2.2);

    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Retrieval & Grounding Metrics by Run (%)',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _LegendDot(color: hitColor, label: 'Hit@k'),
                _LegendDot(color: mrrColor, label: 'MRR'),
                _LegendDot(color: supportColor, label: 'Citation Support'),
                _LegendDot(color: refusalColor, label: 'Correct Refusal'),
              ],
            ),
            const SizedBox(height: 16),
            if (chartRuns.isEmpty)
              Text(
                'No completed runs available to chart yet.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              Semantics(
                label:
                    'Bar chart comparing Hit at k, MRR, citation support, and refusal accuracy across ${chartRuns.length} runs.',
                child: SizedBox(
                  height: 230,
                  child: BarChart(
                    BarChartData(
                      maxY: 100,
                      minY: 0,
                      alignment: BarChartAlignment.spaceAround,
                      gridData: const FlGridData(show: true),
                      borderData: FlBorderData(show: false),
                      barTouchData: BarTouchData(enabled: true),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 44 * textScale,
                            interval: 25,
                            getTitlesWidget: (value, meta) {
                              return SideTitleWidget(
                                meta: meta,
                                space: 4,
                                child: Text(
                                  '${value.toInt()}%',
                                  style: theme.textTheme.labelSmall,
                                ),
                              );
                            },
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 42 * textScale,
                            getTitlesWidget: (value, meta) {
                              final idx = value.toInt();
                              if (idx < 0 || idx >= chartRuns.length) {
                                return const SizedBox.shrink();
                              }
                              final run = chartRuns[idx];
                              final shortLabel = run.chunkSize != null
                                  ? '${run.mode}\n${run.chunkSize}t'
                                  : run.mode;
                              return SideTitleWidget(
                                meta: meta,
                                space: 6,
                                child: Text(
                                  shortLabel,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.labelSmall,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      barGroups: [
                        for (int i = 0; i < chartRuns.length; i += 1)
                          _buildGroup(
                            index: i,
                            summary: chartRuns[i].summary!,
                            hitColor: hitColor,
                            mrrColor: mrrColor,
                            supportColor: supportColor,
                            refusalColor: refusalColor,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  BarChartGroupData _buildGroup({
    required int index,
    required EvalRunSummary summary,
    required Color hitColor,
    required Color mrrColor,
    required Color supportColor,
    required Color refusalColor,
  }) {
    double toPct(double? val) => ((val ?? 0) * 100).clamp(0.0, 100.0);

    return BarChartGroupData(
      x: index,
      barsSpace: 3,
      barRods: [
        BarChartRodData(
          toY: toPct(summary.hitRateAtK),
          color: hitColor,
          width: 10,
          borderRadius: BorderRadius.circular(3),
        ),
        BarChartRodData(
          toY: toPct(summary.mrr),
          color: mrrColor,
          width: 10,
          borderRadius: BorderRadius.circular(3),
        ),
        BarChartRodData(
          toY: toPct(summary.meanCitationSupportRate),
          color: supportColor,
          width: 10,
          borderRadius: BorderRadius.circular(3),
        ),
        BarChartRodData(
          toY: toPct(summary.correctRefusalRate),
          color: refusalColor,
          width: 10,
          borderRadius: BorderRadius.circular(3),
        ),
      ],
    );
  }
}

class EvalLatencyBarChartCard extends StatelessWidget {
  const EvalLatencyBarChartCard({required this.runs, super.key});

  final List<EvalRunItem> runs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chartRuns = runs
        .where((r) => r.summary?.medianLatencyMs != null)
        .take(6)
        .toList();

    final medianColor = scheme.primary;
    final p95Color = scheme.error;
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 2.2);

    var maxLatency = 500.0;
    for (final run in chartRuns) {
      maxLatency = math.max(
        maxLatency,
        (run.summary?.p95LatencyMs ?? run.summary?.medianLatencyMs ?? 0)
            .toDouble(),
      );
    }
    final chartMaxY = (maxLatency * 1.15).ceilToDouble();

    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Response Latency by Run (Median vs p95 ms)',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _LegendDot(color: medianColor, label: 'Median (ms)'),
                _LegendDot(color: p95Color, label: 'p95 (ms)'),
              ],
            ),
            const SizedBox(height: 16),
            if (chartRuns.isEmpty)
              Text(
                'No latency timings recorded yet.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              Semantics(
                label:
                    'Bar chart comparing median and p95 latency in milliseconds across ${chartRuns.length} runs.',
                child: SizedBox(
                  height: 220,
                  child: BarChart(
                    BarChartData(
                      minY: 0,
                      maxY: chartMaxY,
                      alignment: BarChartAlignment.spaceAround,
                      gridData: const FlGridData(show: true),
                      borderData: FlBorderData(show: false),
                      barTouchData: BarTouchData(enabled: true),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 52 * textScale,
                            getTitlesWidget: (value, meta) {
                              return SideTitleWidget(
                                meta: meta,
                                space: 4,
                                child: Text(
                                  '${value.toInt()}',
                                  style: theme.textTheme.labelSmall,
                                ),
                              );
                            },
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 42 * textScale,
                            getTitlesWidget: (value, meta) {
                              final idx = value.toInt();
                              if (idx < 0 || idx >= chartRuns.length) {
                                return const SizedBox.shrink();
                              }
                              final run = chartRuns[idx];
                              final shortLabel = run.chunkSize != null
                                  ? '${run.mode}\n${run.chunkSize}t'
                                  : run.mode;
                              return SideTitleWidget(
                                meta: meta,
                                space: 6,
                                child: Text(
                                  shortLabel,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.labelSmall,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      barGroups: [
                        for (int i = 0; i < chartRuns.length; i += 1)
                          BarChartGroupData(
                            x: i,
                            barsSpace: 4,
                            barRods: [
                              BarChartRodData(
                                toY:
                                    (chartRuns[i].summary?.medianLatencyMs ?? 0)
                                        .toDouble(),
                                color: medianColor,
                                width: 14,
                                borderRadius: BorderRadius.circular(3),
                              ),
                              BarChartRodData(
                                toY: (chartRuns[i].summary?.p95LatencyMs ?? 0)
                                    .toDouble(),
                                color: p95Color,
                                width: 14,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }
}
