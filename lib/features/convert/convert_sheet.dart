import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/bitrate_bucket.dart';
import '../../core/models/convert_plan.dart';
import '../../core/models/video_item.dart';
import '../../core/models/video_meta.dart';
import '../../core/queue/queue_engine.dart';
import '../../core/utils/format.dart';
import '../../widgets/video_thumbnail.dart';

class _Entry {
  _Entry({
    required this.video,
    required this.meta,
    required this.bucket,
    required this.targetMbps,
    required this.selected,
    this.skipReason,
  });

  final VideoItem video;
  final VideoMeta meta;
  final BitrateBucket bucket;
  int targetMbps;
  bool selected;
  String? skipReason;

  int get targetBps => targetMbps * 1000000;
}

/// Bottom sheet that pre-checks the selected videos and lets the user adjust
/// the per-video target bitrate before enqueueing.
class ConvertSheet extends ConsumerStatefulWidget {
  const ConvertSheet({super.key, required this.videos});

  final List<VideoItem> videos;

  @override
  ConsumerState<ConvertSheet> createState() => _ConvertSheetState();
}

class _ConvertSheetState extends ConsumerState<ConvertSheet> {
  bool _loading = true;
  int _loaded = 0;
  String? _loadError;
  final List<_Entry> _entries = [];
  Map<BitrateBucket, int> _presets = Map.of(kDefaultPresets);
  bool _keepOriginal = false;
  double _batchT = 0.5;
  BitrateBucket _batchBucket = BitrateBucket.p1080;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final settings = ref.read(settingsRepositoryProvider);
      final bridge = ref.read(nativeBridgeProvider);
      _presets = await settings.loadPresets();
      final keepOriginal = await settings.loadKeepOriginal();

      final metas = <VideoMeta>[];
      for (final video in widget.videos) {
        VideoMeta meta;
        try {
          meta = await bridge.videoMetadata(video.path);
        } catch (_) {
          meta = VideoMeta(
            durationMs: video.durationMs,
            width: video.width,
            height: video.height,
            hasAudio: true,
          );
        }
        metas.add(meta);
        _loaded++;
        if (mounted) setState(() {});
      }

      final candidates = buildConversionCandidates(
        videos: widget.videos,
        metas: metas,
        presets: _presets,
      );
      final entries = candidates
          .map(
            (candidate) => _Entry(
              video: candidate.video,
              meta: candidate.meta,
              bucket: candidate.bucket,
              targetMbps: candidate.targetMbps,
              selected: candidate.selected,
              skipReason: candidate.skipReason,
            ),
          )
          .toList();

      if (!mounted) return;
      setState(() {
        _entries
          ..clear()
          ..addAll(entries);
        _keepOriginal = keepOriginal;
        _loading = false;
        if (entries.isNotEmpty) {
          _batchBucket = entries.first.bucket;
          _batchT = _batchBucket.normalize(entries.first.targetMbps);
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = '$error';
        });
      }
    }
  }

  void _toggle(_Entry entry) {
    setState(() => entry.selected = !entry.selected);
  }

  void _applyBatch(double t) {
    setState(() {
      _batchT = t;
      for (final entry in _entries) {
        entry.targetMbps = entry.bucket.denormalize(t);
        entry.skipReason = conversionSkipReason(
          path: entry.video.path,
          meta: entry.meta,
          targetMbps: entry.targetMbps,
        );
      }
    });
  }

  Future<void> _editTarget(_Entry entry) async {
    var value = entry.targetMbps;
    final result = await showDialog<int>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(
                entry.bucket.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${entry.video.title} 的目标码率',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: Text(
                      '$value Mbps',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  Slider(
                    value: value.toDouble(),
                    min: entry.bucket.minMbps.toDouble(),
                    max: entry.bucket.maxMbps.toDouble(),
                    divisions: entry.bucket.divisions,
                    label: '$value Mbps',
                    onChanged: (v) => setDialogState(() => value = v.round()),
                  ),
                  Text(
                    '范围 ${entry.bucket.minMbps}–${entry.bucket.maxMbps} Mbps',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, value),
                  child: const Text('确定'),
                ),
              ],
            );
          },
        );
      },
    );
    if (result == null || !mounted) return;
    setState(() {
      entry.targetMbps = entry.bucket.clampMbps(result);
      entry.skipReason = conversionSkipReason(
        path: entry.video.path,
        meta: entry.meta,
        targetMbps: entry.targetMbps,
      );
    });
  }

  Future<void> _onKeepOriginalChanged(bool value) async {
    setState(() => _keepOriginal = value);
    await ref.read(settingsRepositoryProvider).saveKeepOriginal(value);
  }

  Future<void> _submit() async {
    final selected = _entries.where((e) => e.selected).toList();
    if (selected.isEmpty) return;
    final requests = selected
        .map(
          (e) => EnqueueRequest(
            video: e.video,
            meta: e.meta,
            targetBitrate: e.targetBps,
          ),
        )
        .toList();
    await ref.read(settingsRepositoryProvider).saveKeepOriginal(_keepOriginal);
    if (!mounted) return;
    Navigator.of(context).pop(requests);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final selected = _entries.where((e) => e.selected).toList();
    final selectedDuration = selected.fold<int>(
      0,
      (sum, e) => sum + e.meta.durationMs,
    );
    final sourceBytes = selected.fold<int>(
      0,
      (sum, e) => sum + e.video.sizeBytes,
    );
    final estimatedBytes = selected.fold<int>(
      0,
      (sum, e) =>
          sum +
          ((e.targetBps / 8 + 16000) * (e.meta.durationMs / 1000)).round(),
    );

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.92,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('转换设置', style: textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.videos.length} 个视频 · 已选 ${selected.length} 个',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                  tooltip: '关闭',
                ),
              ],
            ),
          ),
          if (_loading)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(
                      '正在读取视频信息 $_loaded/${widget.videos.length}',
                      style: textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            )
          else if (_loadError != null)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '读取视频信息失败：$_loadError',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 16,
                        runSpacing: 6,
                        children: [
                          _SummaryItem(
                            label: '总时长',
                            value: formatDuration(selectedDuration),
                          ),
                          _SummaryItem(
                            label: '原始大小',
                            value: formatBytes(sourceBytes),
                          ),
                          _SummaryItem(
                            label: '预计输出',
                            value: formatBytes(estimatedBytes),
                          ),
                          _SummaryItem(
                            label: '预计节省',
                            value: formatBytes(
                              (sourceBytes - estimatedBytes).clamp(0, 1 << 62),
                            ),
                          ),
                        ],
                      ),
                      if (selected.any(
                        (e) =>
                            e.meta.bitrate != null &&
                            e.meta.bitrate! < e.targetBps,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 16,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '有视频的目标码率高于源码率，输出文件可能更大',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              child: Row(
                children: [
                  Text('整体目标码率', style: textTheme.titleSmall),
                  const SizedBox(width: 8),
                  Text(
                    '${_batchBucket.denormalize(_batchT)} Mbps',
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _entries.map((e) => e.bucket).toSet().length > 1
                        ? '${_batchBucket.label} 基准 · 按分辨率比例'
                        : '按分辨率比例',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Slider(
              value: _batchBucket.denormalize(_batchT).toDouble(),
              min: _batchBucket.minMbps.toDouble(),
              max: _batchBucket.maxMbps.toDouble(),
              divisions: _batchBucket.divisions,
              label: '${_batchBucket.denormalize(_batchT)} Mbps',
              onChanged: _entries.isEmpty
                  ? null
                  : (v) => _applyBatch(_batchBucket.normalize(v.round())),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: _entries.length,
                separatorBuilder: (context, index) =>
                    const Divider(height: 1, indent: 84),
                itemBuilder: (context, index) {
                  final entry = _entries[index];
                  return _EntryTile(
                    entry: entry,
                    onToggle: () => _toggle(entry),
                    onEdit: () => _editTarget(entry),
                  );
                },
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CheckboxListTile(
                      key: const ValueKey('keep-original-checkbox'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _keepOriginal,
                      onChanged: (value) =>
                          _onKeepOriginalChanged(value ?? false),
                      title: Text('保留原视频', style: textTheme.bodyMedium),
                      subtitle: Text(
                        _keepOriginal
                            ? '压缩结果另存为「文件名_h265.mp4」，不覆盖原视频'
                            : '覆盖原视频，原视频移入回收站',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    FilledButton.icon(
                      onPressed: selected.isEmpty ? null : _submit,
                      icon: const Icon(Icons.play_arrow),
                      label: Text('开始转换 (${selected.length})'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      selected.isEmpty
                          ? '请至少勾选一个视频'
                          : '转换期间请保持应用运行，可随时在状态页查看进度',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryItem extends StatelessWidget {
  const _SummaryItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        Text(value, style: Theme.of(context).textTheme.titleSmall),
      ],
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.onToggle,
    required this.onEdit,
  });

  final _Entry entry;
  final VoidCallback onToggle;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final warning = entry.skipReason != null;
    return InkWell(
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(value: entry.selected, onChanged: (_) => onToggle()),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: VideoThumbnail(item: entry.video, width: 64, height: 44),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.video.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${formatDuration(entry.meta.durationMs)} · ${formatBytes(entry.video.sizeBytes)} · ${entry.meta.codecLabel}',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${formatBitrate(entry.meta.bitrate)} → ${entry.targetMbps} Mbps',
                    style: textTheme.bodySmall?.copyWith(color: scheme.primary),
                  ),
                  if (warning)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 13,
                            color: scheme.tertiary,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              entry.skipReason!,
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.tertiary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              onPressed: onEdit,
              icon: const Icon(Icons.tune, size: 20),
              tooltip: '调整码率',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}
