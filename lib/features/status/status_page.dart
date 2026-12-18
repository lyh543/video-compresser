import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/db/database.dart';
import '../../core/utils/format.dart';
import '../../widgets/empty_state.dart';

class StatusPage extends ConsumerWidget {
  const StatusPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeAsync = ref.watch(activeTasksProvider);
    final historyAsync = ref.watch(historyTasksProvider);
    final codecSupport = ref.watch(videoCodecSupportProvider).value;
    final softwareMode = codecSupport != null && !codecSupport.hasHardwareHevc;

    return Scaffold(
      appBar: AppBar(title: const Text('状态')),
      body: Column(
        children: [
          if (softwareMode) const _SoftwareCodecWarning(),
          Expanded(
            child: activeAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stack) => EmptyState(
                icon: Icons.error_outline,
                title: '加载失败',
                subtitle: '$error',
              ),
              data: (tasks) {
                final running = tasks
                    .where(
                      (t) =>
                          t.status == TaskStatus.running ||
                          t.status == TaskStatus.committing,
                    )
                    .toList();
                final queued = tasks
                    .where((t) => t.status == TaskStatus.queued)
                    .toList();
                final history = historyAsync.value ?? const <ConversionTask>[];

                if (running.isEmpty && queued.isEmpty && history.isEmpty) {
                  return EmptyState(
                    icon: Icons.downloading_outlined,
                    title: '暂无转换任务',
                    subtitle: '在「视频」页点选视频后，点击「转换」开始',
                    action: FilledButton(
                      onPressed: () =>
                          ref.read(homeTabProvider.notifier).select(0),
                      child: const Text('去选择视频'),
                    ),
                  );
                }

                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    if (running.isNotEmpty) ...[
                      _SectionHeader(title: '正在转换', count: running.length),
                      for (final task in running) _RunningCard(task: task),
                    ],
                    if (queued.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _SectionHeader(title: '排队中', count: queued.length),
                      for (var i = 0; i < queued.length; i++)
                        _QueuedTile(task: queued[i], index: i),
                    ],
                    if (running.isEmpty && queued.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          '队列已清空',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    if (history.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _HistorySection(tasks: history),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SoftwareCodecWarning extends StatelessWidget {
  const _SoftwareCodecWarning();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: scheme.onTertiaryContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '正在使用软件编解码',
                  style: textTheme.titleSmall?.copyWith(
                    color: scheme.onTertiaryContainer,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '当前设备没有可用的硬件 HEVC 编解码器，转换将由 CPU 完成并输出更兼容的 H.264，速度会更慢。',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onTertiaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
      child: Row(
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(width: 8),
          Chip(
            visualDensity: VisualDensity.compact,
            label: Text('$count'),
            padding: EdgeInsets.zero,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }
}

class _RunningCard extends ConsumerWidget {
  const _RunningCard({required this.task});

  final ConversionTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final percent = (task.progress * 100).clamp(0, 100).toStringAsFixed(0);
    final remaining = task.speed != null && task.speed! > 0
        ? ((task.durationMs * (1 - task.progress)) / task.speed!).round()
        : null;
    final committing = task.status == TaskStatus.committing;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        committing
                            ? '正在写回原位置…'
                            : '${formatBitrate(task.sourceBitrate)} → ${formatBitrate(task.targetBitrate)}',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '取消',
                  onPressed: () => _confirmCancel(context, ref, task),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: committing ? null : task.progress.clamp(0.0, 1.0),
                minHeight: 8,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  '$percent%',
                  style: textTheme.titleSmall?.copyWith(color: scheme.primary),
                ),
                const SizedBox(width: 12),
                if (!committing) ...[
                  Text(
                    '速度 ${formatSpeed(task.speed)}',
                    style: textTheme.bodySmall,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '剩余 ${formatEta(remaining)}',
                    style: textTheme.bodySmall,
                  ),
                ],
                const Spacer(),
                Text(formatBytes(task.sizeBytes), style: textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmCancel(
    BuildContext context,
    WidgetRef ref,
    ConversionTask task,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('取消转换？'),
        content: Text('「${task.displayName}」的转换将停止，临时文件会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续转换'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('取消任务'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await ref.read(queueEngineProvider).cancelTask(task.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已取消任务')));
  }
}

class _QueuedTile extends ConsumerWidget {
  const _QueuedTile({required this.task, required this.index});

  final ConversionTask task;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: scheme.secondaryContainer,
              child: Text(
                '${index + 1}',
                style: textTheme.labelMedium?.copyWith(
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${formatDuration(task.durationMs)} · ${formatBytes(task.sizeBytes)} · 目标 ${formatBitrate(task.targetBitrate)}',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '置顶',
              onPressed: index == 0
                  ? null
                  : () => ref.read(queueEngineProvider).pinTask(task.id),
              icon: const Icon(Icons.vertical_align_top, size: 20),
            ),
            IconButton(
              tooltip: '取消',
              onPressed: () => _cancel(context, ref),
              icon: const Icon(Icons.close, size: 20),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    await ref.read(queueEngineProvider).cancelTask(task.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已从队列移除')));
  }
}

class _HistorySection extends ConsumerWidget {
  const _HistorySection({required this.tasks});

  final List<ConversionTask> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 4),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      shape: const Border(),
      collapsedShape: const Border(),
      title: Text(
        '最近完成 (${tasks.length})',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      trailing: IconButton(
        tooltip: '清空记录',
        onPressed: () => ref.read(appDatabaseProvider).clearHistory(),
        icon: const Icon(Icons.delete_sweep_outlined),
      ),
      children: [for (final task in tasks) _HistoryTile(task: task)],
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.task});

  final ConversionTask task;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final (icon, color, label) = switch (task.status) {
      TaskStatus.completed => (Icons.check_circle, scheme.primary, '已完成'),
      TaskStatus.failed => (Icons.error, scheme.error, '失败'),
      _ => (Icons.cancel, scheme.outline, '已取消'),
    };

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: Icon(icon, color: color, size: 22),
      title: Text(
        task.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: task.errorMessage == null
          ? Text(
              '$label · ${task.finishedAt == null ? '' : _formatTime(task.finishedAt!)}',
              style: textTheme.bodySmall,
            )
          : Text(
              task.errorMessage!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
      trailing: task.status == TaskStatus.completed
          ? Text(formatBitrate(task.targetBitrate), style: textTheme.bodySmall)
          : null,
    );
  }

  String _formatTime(DateTime time) {
    final now = DateTime.now();
    if (now.difference(time).inDays == 0) {
      return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    }
    return '${time.month}月${time.day}日';
  }
}
