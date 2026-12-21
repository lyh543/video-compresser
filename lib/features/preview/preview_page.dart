import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/video_item.dart';
import '../../core/models/video_meta.dart';
import '../../core/preview/preview_encoder.dart';
import '../../core/preview/preview_file_store.dart';
import '../../core/preview/preview_plan.dart';
import '../../core/utils/format.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/video_thumbnail.dart';
import 'preview_comparison.dart';
import 'preview_playback.dart';
import 'preview_segment_picker.dart';
import 'preview_video_picker_page.dart';

typedef _EncoderProfile = ({bool software, bool zeroCopy});

/// Select a video and a short segment, then compare the original with three
/// re-encodes at 1/4, 1/2 and 3/4 of the source bitrate.
class PreviewPage extends ConsumerStatefulWidget {
  const PreviewPage({super.key});

  @override
  ConsumerState<PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends ConsumerState<PreviewPage>
    with WidgetsBindingObserver {
  static const int _variantCount = 3;

  late final PreviewClipEncoder _encoder;
  late final PreviewFileStore _files;

  final List<String?> _variantPaths = List.filled(_variantCount, null);
  final List<String?> _variantErrors = List.filled(_variantCount, null);
  final List<double> _variantProgress = List.filled(_variantCount, 0);

  VideoItem? _video;
  VideoMeta? _meta;
  List<PreviewRate> _rates = const [];
  PreviewSegment? _segment;
  int _durationSeconds = 0;
  int? _sourceBitrate;
  double _videoAspectRatio = 16 / 9;

  PreviewPlaybackController? _playback;
  Directory? _sessionDir;
  Future<void>? _generationTask;

  bool _loadingMeta = false;
  bool _picking = false;
  bool _generating = false;
  bool _startingGeneration = false;
  bool _cancelRequested = false;
  bool _initializingPlayback = false;

  @override
  void initState() {
    super.initState();
    _encoder = ref.read(previewClipEncoderProvider);
    _files = ref.read(previewFileStoreProvider);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_pickVideo());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(SystemChrome.setPreferredOrientations(const []));
    _cancelRequested = true;
    unawaited(_encoder.cancel());
    final playback = _playback;
    _playback = null;
    final session = _sessionDir;
    _sessionDir = null;
    final generationTask = _generationTask;
    _generationTask = null;
    unawaited(_cleanupAfterDispose(playback, session, generationTask));
    super.dispose();
  }

  Future<void> _cleanupAfterDispose(
    PreviewPlaybackController? playback,
    Directory? session,
    Future<void>? generationTask,
  ) async {
    if (playback != null) await playback.close();
    if (generationTask != null) {
      try {
        await generationTask;
      } catch (_) {
        // The page is already gone; the remaining cleanup is best effort.
      }
    }
    await _files.deleteSession(session);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(_playback?.pause());
    }
  }

  Future<void> _pickVideo() async {
    if (_picking || _generating || _startingGeneration) return;
    setState(() => _picking = true);
    unawaited(_playback?.pause());
    VideoItem? item;
    try {
      if (!mounted) return;
      item = await Navigator.of(context).push<VideoItem>(
        MaterialPageRoute<VideoItem>(
          builder: (context) => const PreviewVideoPickerPage(),
        ),
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
    if (!mounted || item == null) return;
    await _selectVideo(item);
  }

  Future<void> _selectVideo(VideoItem video) async {
    await _clearSession();
    if (!mounted) return;
    setState(() {
      _video = video;
      _meta = null;
      _loadingMeta = true;
      _sourceBitrate = null;
      _rates = const [];
      _segment = null;
      _durationSeconds = 0;
    });

    VideoMeta meta;
    try {
      meta = await ref.read(nativeBridgeProvider).videoMetadata(video.path);
    } catch (_) {
      meta = VideoMeta(
        durationMs: video.durationMs,
        width: video.width,
        height: video.height,
        hasAudio: true,
      );
    }
    if (!mounted) return;
    final durationSeconds = previewDurationSeconds(video: video, meta: meta);
    final sourceBitrate = previewSourceBitrate(video: video, meta: meta);
    final aspectRatio = previewDisplayAspectRatio(video: video, meta: meta);
    final landscape = previewIsLandscape(video: video, meta: meta);
    unawaited(_applyOrientation(landscape));
    setState(() {
      _meta = meta;
      _loadingMeta = false;
      _durationSeconds = durationSeconds;
      _sourceBitrate = sourceBitrate;
      _videoAspectRatio = aspectRatio;
      _rates = sourceBitrate == null
          ? const <PreviewRate>[]
          : buildPreviewRates(sourceBitrate);
      _segment = initialPreviewSegment(durationSeconds);
    });
  }

  Future<void> _applyOrientation(bool landscape) {
    return SystemChrome.setPreferredOrientations(
      landscape
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
    );
  }

  /// Stops playback and discards every generated clip.
  Future<void> _clearSession() async {
    _generating = false;
    _cancelRequested = false;
    _initializingPlayback = false;
    final playback = _playback;
    _playback = null;
    final session = _sessionDir;
    _sessionDir = null;
    for (var i = 0; i < _variantCount; i++) {
      _variantPaths[i] = null;
      _variantErrors[i] = null;
      _variantProgress[i] = 0;
    }
    if (mounted) setState(() {});
    if (playback != null) await playback.close();
    await _files.deleteSession(session);
  }

  Future<void> _onChangeSegment() async {
    if (_generating || _startingGeneration) return;
    await _clearSession();
  }

  void _setSegment(PreviewSegment next) {
    if (_generating || _startingGeneration || next == _segment) return;
    final session = _sessionDir;
    _sessionDir = null;
    setState(() {
      _segment = next;
      for (var i = 0; i < _variantCount; i++) {
        _variantPaths[i] = null;
        _variantErrors[i] = null;
        _variantProgress[i] = 0;
      }
    });
    if (session != null) unawaited(_files.deleteSession(session));
  }

  Future<_EncoderProfile> _resolveProfile() async {
    final support = await ref.read(nativeBridgeProvider).videoCodecSupport();
    if (!support.hasHardwareHevc) {
      return (software: true, zeroCopy: false);
    }
    final zeroCopy = await _encoder.probeZeroCopy();
    return (software: false, zeroCopy: zeroCopy);
  }

  Future<void> _startGeneration({bool retryFailed = false}) async {
    if (_generating || _startingGeneration || _loadingMeta) return;
    final video = _video;
    final meta = _meta;
    final segment = _segment;
    final rates = _rates;
    if (video == null ||
        meta == null ||
        segment == null ||
        rates.length != _variantCount) {
      return;
    }
    if ((ref.read(activeCountProvider).value ?? 0) > 0) return;

    _startingGeneration = true;
    if (mounted) setState(() {});
    try {
      final List<int> indices;
      if (retryFailed) {
        indices = [
          for (var i = 0; i < _variantCount; i++)
            if (_variantErrors[i] != null) i,
        ];
        if (indices.isEmpty) return;
      } else {
        await _clearSession();
        indices = [for (var i = 0; i < _variantCount; i++) i];
      }
      if (!mounted) return;

      if (_sessionDir == null) {
        try {
          _sessionDir = await _files.createSession();
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('无法创建临时目录：$error')));
          }
          return;
        }
      }
      if (!mounted) return;
      final session = _sessionDir!;

      setState(() {
        _generating = true;
        _cancelRequested = false;
        for (final index in indices) {
          _variantErrors[index] = null;
          _variantPaths[index] = null;
          _variantProgress[index] = 0;
        }
      });

      final task = _runGeneration(
        indices: indices,
        video: video,
        meta: meta,
        segment: segment,
        rates: rates,
        session: session,
      );
      _generationTask = task;
      await task;
      if (identical(_generationTask, task)) _generationTask = null;
    } finally {
      _startingGeneration = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _runGeneration({
    required List<int> indices,
    required VideoItem video,
    required VideoMeta meta,
    required PreviewSegment segment,
    required List<PreviewRate> rates,
    required Directory session,
  }) async {
    _EncoderProfile profile;
    try {
      profile = await _resolveProfile();
    } catch (_) {
      profile = (software: true, zeroCopy: false);
    }
    if (!mounted) return;

    var canceled = false;
    for (final index in indices) {
      if (_cancelRequested) {
        canceled = true;
        break;
      }
      final rate = rates[index];
      final outputPath = _files.clipPath(session, rate.fraction);
      final job = PreviewClipJob(
        video: video,
        meta: meta,
        startMs: segment.startMs,
        durationMs: segment.lengthMs,
        targetBitrate: rate.bitrate,
        outputPath: outputPath,
      );
      setState(() {
        _variantProgress[index] = 0;
        _variantErrors[index] = null;
        _variantPaths[index] = null;
      });

      PreviewClipResult result;
      try {
        result = await _encodeJob(job, profile, index);
      } catch (error) {
        result = PreviewClipResult(
          success: false,
          canceled: _cancelRequested,
          error: '生成失败：$error',
        );
      }
      if (!mounted) return;
      if (result.canceled || _cancelRequested) {
        canceled = true;
        break;
      }
      setState(() {
        if (result.success) {
          _variantPaths[index] = outputPath;
          _variantErrors[index] = null;
          _variantProgress[index] = 1;
        } else {
          _variantPaths[index] = null;
          _variantErrors[index] = result.error ?? '生成失败';
        }
      });
    }
    if (!mounted) return;

    if (canceled) {
      await _clearSession();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已取消生成')));
      }
      return;
    }

    setState(() => _generating = false);
    final allReady = _variantPaths.every((path) => path != null);
    if (allReady) await _openComparison(video, segment, rates);
  }

  Future<PreviewClipResult> _encodeJob(
    PreviewClipJob job,
    _EncoderProfile profile,
    int index,
  ) async {
    Future<PreviewClipResult> attempt({
      required bool software,
      required bool zeroCopy,
      required bool resetProgress,
    }) {
      if (resetProgress && mounted) {
        setState(() => _variantProgress[index] = 0);
      }
      return _encoder.encode(
        job,
        software: software,
        zeroCopy: zeroCopy,
        onProgress: (progress) {
          if (!mounted || !_generating) return;
          setState(() {
            _variantProgress[index] = progress.clamp(0.0, 1.0);
          });
        },
        isCancelled: () => _cancelRequested,
      );
    }

    var result = await attempt(
      software: profile.software,
      zeroCopy: profile.zeroCopy,
      resetProgress: false,
    );
    if (!result.success &&
        !result.canceled &&
        !profile.software &&
        profile.zeroCopy &&
        !_cancelRequested) {
      // Match the conversion queue: a few devices reject the zero-copy
      // pipeline even when it is advertised, so retry with the explicit
      // MediaCodec decoder.
      result = await attempt(
        software: false,
        zeroCopy: false,
        resetProgress: true,
      );
    }
    return result;
  }

  Future<void> _cancelGeneration() async {
    if (!_generating || _cancelRequested) return;
    setState(() => _cancelRequested = true);
    try {
      await _encoder.cancel();
    } catch (_) {
      // The loop also checks _cancelRequested between clips.
    }
  }

  Future<void> _openComparison(
    VideoItem video,
    PreviewSegment segment,
    List<PreviewRate> rates,
  ) async {
    final sources = <PreviewPlaybackSource>[
      for (var i = 0; i < rates.length; i++)
        PreviewPlaybackSource(
          label: rates[i].label,
          path: _variantPaths[i]!,
          offsetMs: 0,
          isOriginal: false,
          bitrate: rates[i].bitrate,
        ),
      PreviewPlaybackSource(
        label: '原始',
        path: video.path,
        offsetMs: segment.startMs,
        isOriginal: true,
        bitrate: _sourceBitrate,
      ),
    ];
    final playback = PreviewPlaybackController(
      sources: sources,
      clipDuration: Duration(seconds: segment.lengthSeconds),
    );
    if (!mounted) {
      await playback.close();
      return;
    }
    setState(() {
      _playback = playback;
      _initializingPlayback = true;
    });
    try {
      await playback.initialize();
    } catch (_) {
      // Individual controller errors are surfaced inside the comparison view.
    }
    if (!mounted || _playback != playback) {
      await playback.close();
      return;
    }
    setState(() => _initializingPlayback = false);
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = ref.watch(activeCountProvider).value ?? 0;
    final video = _video;
    final canChangeVideo =
        video != null &&
        !_loadingMeta &&
        !_generating &&
        !_startingGeneration &&
        !_initializingPlayback;

    return Scaffold(
      appBar: AppBar(
        title: const Text('效果预览'),
        actions: [
          if (canChangeVideo)
            TextButton(
              onPressed: _picking ? null : _pickVideo,
              child: const Text('更换视频'),
            ),
        ],
      ),
      body: _buildBody(activeCount),
    );
  }

  Widget _buildBody(int activeCount) {
    final video = _video;
    if (video == null) {
      return EmptyState(
        icon: Icons.video_library_outlined,
        title: '还没有选择视频',
        subtitle: '选择一个视频，对比原始与三档码率的预览效果',
        action: FilledButton(
          onPressed: _picking ? null : _pickVideo,
          child: const Text('选择视频'),
        ),
      );
    }
    if (_loadingMeta) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('正在读取视频信息'),
          ],
        ),
      );
    }
    if (_initializingPlayback) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('正在准备播放器'),
          ],
        ),
      );
    }
    final playback = _playback;
    if (playback != null) {
      final segment = _segment;
      return PreviewComparison(
        playback: playback,
        videoTitle: video.title,
        segmentLabel: segment == null ? '' : _segmentLabel(segment),
        videoAspectRatio: _videoAspectRatio,
        onChangeSegment: () => unawaited(_onChangeSegment()),
      );
    }
    if (_sourceBitrate == null || _rates.isEmpty) {
      return EmptyState(
        icon: Icons.help_outline,
        title: '无法获取源码率',
        subtitle: '无法估算该视频的初始码率，请选择其他视频',
        action: FilledButton(onPressed: _pickVideo, child: const Text('更换视频')),
      );
    }
    final segment = _segment;
    if (segment == null) {
      return EmptyState(
        icon: Icons.timer_off_outlined,
        title: '视频时长不足 1 秒',
        subtitle: '请选择时长至少 1 秒的视频',
        action: FilledButton(onPressed: _pickVideo, child: const Text('更换视频')),
      );
    }
    return _segmentView(
      video: video,
      segment: segment,
      rates: _rates,
      activeCount: activeCount,
    );
  }

  Widget _segmentView({
    required VideoItem video,
    required PreviewSegment segment,
    required List<PreviewRate> rates,
    required int activeCount,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final totalSeconds = _durationSeconds;
    final maxLength = math.min(kPreviewMaxClipSeconds, totalSeconds);
    final editable =
        !_generating && !_startingGeneration && !_initializingPlayback;
    final hasResults =
        _generating ||
        _variantPaths.any((path) => path != null) ||
        _variantErrors.any((error) => error != null) ||
        _variantProgress.any((progress) => progress > 0);
    final hasFailures = _variantErrors.any((error) => error != null);
    final canGenerate = editable && activeCount == 0 && _sourceBitrate != null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                VideoThumbnail(item: video, width: 96, height: 64),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${formatDuration(video.durationMs)} · ${video.resolutionLabel}'
                        ' · 源码率 ${formatBitrate(_sourceBitrate)}'
                        '${_meta?.frameRate != null ? ' · ${formatFrameRate(_meta!.frameRate)}' : ''}',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (activeCount > 0) ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('转换队列正在运行'),
              subtitle: const Text('为避免争用编解码器，预览生成暂不可用'),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('选择片段', style: textTheme.titleSmall),
                    const Spacer(),
                    Text(
                      '${segment.lengthSeconds} 秒',
                      style: textTheme.titleSmall?.copyWith(
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                PreviewSegmentPicker(
                  video: video,
                  segment: segment,
                  durationSeconds: totalSeconds,
                  aspectRatio: _videoAspectRatio,
                  enabled: editable,
                  onChanged: _setSegment,
                ),
                const SizedBox(height: 4),
                Text(
                  '片段长度可选 1–$maxLength 秒，默认 ${math.min(kPreviewDefaultClipSeconds, maxLength)} 秒',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('目标码率', style: textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  '源码率 ${formatBitrate(_sourceBitrate)} · 音频固定 128 kbps · 分辨率与帧率不变',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < rates.length; i++)
                  _RateRow(
                    rate: rates[i],
                    path: _variantPaths[i],
                    error: _variantErrors[i],
                    progress: _variantProgress[i],
                    generating: _generating,
                    showStatus: hasResults,
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (!_generating && !hasFailures && !hasResults)
          FilledButton(
            onPressed: canGenerate ? () => unawaited(_startGeneration()) : null,
            child: const Text('生成预览'),
          ),
        if (!_generating && hasFailures)
          FilledButton(
            onPressed: canGenerate
                ? () => unawaited(_startGeneration(retryFailed: true))
                : null,
            child: Text(
              '重试失败项 (${_variantErrors.where((e) => e != null).length})',
            ),
          ),
        if (_generating)
          OutlinedButton(
            onPressed: _cancelRequested
                ? null
                : () => unawaited(_cancelGeneration()),
            child: Text(_cancelRequested ? '正在取消…' : '取消生成'),
          ),
        const SizedBox(height: 8),
        Text(
          '生成的三段临时视频会缓存在应用临时目录，离开页面后自动清理。',
          style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  String _segmentLabel(PreviewSegment segment) {
    return '${_time(segment.startSeconds)}–${_time(segment.endSeconds)}（${segment.lengthSeconds} 秒）';
  }

  String _time(int seconds) => formatDuration(seconds * 1000);
}

class _RateRow extends StatelessWidget {
  const _RateRow({
    required this.rate,
    required this.path,
    required this.error,
    required this.progress,
    required this.generating,
    required this.showStatus,
  });

  final PreviewRate rate;
  final String? path;
  final String? error;
  final double progress;
  final bool generating;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final done = path != null;
    final failed = error != null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            child: Text(rate.label, style: textTheme.labelLarge),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '目标 ${formatBitrate(rate.bitrate)}',
                  style: textTheme.bodyMedium?.copyWith(color: scheme.primary),
                ),
                if (showStatus && !failed)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: LinearProgressIndicator(
                      value: done ? 1 : progress.clamp(0.0, 1.0),
                      minHeight: 4,
                    ),
                  ),
                if (failed)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      error!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(color: scheme.error),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (done)
            Icon(Icons.check_circle, color: scheme.primary, size: 20)
          else if (failed)
            Icon(Icons.error_outline, color: scheme.error, size: 20)
          else if (generating)
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            const SizedBox(width: 20, height: 20),
        ],
      ),
    );
  }
}
