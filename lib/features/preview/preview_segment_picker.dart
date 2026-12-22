import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/models/video_item.dart';
import '../../core/platform/video_view.dart';
import '../../core/preview/preview_plan.dart';
import '../../core/utils/format.dart';

enum _DragMode { start, end, move }

/// Video preview with a draggable trim timeline.
///
/// The preview plays only the selected segment. Dragging the handles changes
/// the clip bounds, dragging the highlighted region moves the whole clip, and
/// the video frame follows what is being dragged.
class PreviewSegmentPicker extends StatefulWidget {
  const PreviewSegmentPicker({
    super.key,
    required this.video,
    required this.segment,
    required this.durationSeconds,
    required this.aspectRatio,
    required this.enabled,
    required this.onChanged,
  });

  /// Width of the touch target around each visual handle.
  static const double handleHitWidth = 30;

  /// Horizontal space reserved around the timeline for the handles.
  static const double timelineInset = handleHitWidth / 2;

  final VideoItem video;
  final PreviewSegment segment;
  final int durationSeconds;
  final double aspectRatio;

  /// When false the preview player is released and the timeline is read-only.
  final bool enabled;

  final ValueChanged<PreviewSegment> onChanged;

  @override
  State<PreviewSegmentPicker> createState() => _PreviewSegmentPickerState();
}

class _PreviewSegmentPickerState extends State<PreviewSegmentPicker> {
  static const double _timelineHeight = 64;
  static const double _trackHeight = 20;
  static const double _handleVisualWidth = 6;
  static const double _handleHeight = 48;

  VideoPlayerController? _controller;
  String? _error;
  int _controllerToken = 0;
  bool _jumpingToStart = false;

  _DragMode? _dragMode;
  PreviewSegment? _dragOrigin;
  PreviewSegment? _lastEmitted;
  double _dragDx = 0;
  double _trackWidth = 0;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) unawaited(_startController());
  }

  @override
  void didUpdateWidget(covariant PreviewSegmentPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final videoChanged = oldWidget.video.path != widget.video.path;
    if (videoChanged) {
      _stopController();
      _resetDrag();
      if (widget.enabled) unawaited(_startController());
    } else if (oldWidget.enabled != widget.enabled) {
      _resetDrag();
      if (widget.enabled) {
        unawaited(_startController());
      } else {
        _stopController();
      }
    }
  }

  @override
  void dispose() {
    _stopController();
    super.dispose();
  }

  Future<void> _startController() async {
    if (_controller != null) return;
    final token = ++_controllerToken;
    final controller = VideoPlayerController.file(
      File(widget.video.path),
      viewType: kInAppVideoViewType,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
    );
    _controller = controller;
    _error = null;
    controller.addListener(_onValue);
    try {
      await controller.initialize();
      if (!mounted ||
          token != _controllerToken ||
          _controller != controller ||
          !widget.enabled) {
        return;
      }
      await controller.seekTo(Duration(seconds: widget.segment.startSeconds));
    } catch (_) {
      if (!mounted || token != _controllerToken || _controller != controller) {
        return;
      }
      controller.removeListener(_onValue);
      _controller = null;
      unawaited(controller.dispose());
      setState(() => _error = '无法预览源视频');
    }
  }

  void _stopController() {
    _controllerToken++;
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onValue);
      unawaited(controller.dispose());
    }
    _jumpingToStart = false;
  }

  void _onValue() {
    if (!mounted || !widget.enabled) return;
    final controller = _controller;
    if (controller == null) return;
    final value = controller.value;
    if (!value.isInitialized || !value.isPlaying) return;
    final end = Duration(seconds: widget.segment.endSeconds);
    if (value.position >= end) unawaited(_pauseAndRewind());
  }

  Future<void> _pauseAndRewind() async {
    if (_jumpingToStart) return;
    _jumpingToStart = true;
    try {
      final controller = _controller;
      if (controller == null) return;
      await controller.pause();
      if (!mounted || _controller != controller) return;
      await controller.seekTo(Duration(seconds: widget.segment.startSeconds));
    } finally {
      _jumpingToStart = false;
    }
  }

  Future<void> _togglePlay() async {
    if (!widget.enabled) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      await controller.pause();
      return;
    }
    final start = Duration(seconds: widget.segment.startSeconds);
    final end = Duration(seconds: widget.segment.endSeconds);
    final position = controller.value.position;
    if (position < start || position >= end) {
      await controller.seekTo(start);
    }
    if (!mounted || _controller != controller) return;
    await controller.play();
  }

  void _resetDrag() {
    _dragMode = null;
    _dragOrigin = null;
    _lastEmitted = null;
    _dragDx = 0;
  }

  void _beginDrag(_DragMode mode) {
    if (!widget.enabled) return;
    unawaited(_controller?.pause());
    _dragMode = mode;
    _dragOrigin = widget.segment;
    _lastEmitted = widget.segment;
    _dragDx = 0;
  }

  void _updateDrag(double dx) {
    final mode = _dragMode;
    final origin = _dragOrigin;
    if (!widget.enabled || mode == null || origin == null) return;
    if (_trackWidth <= 0 || widget.durationSeconds <= 0) return;
    final pixelsPerSecond = _trackWidth / widget.durationSeconds;
    _dragDx += dx;
    final steps = (_dragDx / pixelsPerSecond).round();
    if (steps == 0) return;
    final next = switch (mode) {
      _DragMode.start => resizePreviewSegmentStart(
        segment: origin,
        startSeconds: origin.startSeconds + steps,
        durationSeconds: widget.durationSeconds,
      ),
      _DragMode.end => resizePreviewSegmentEnd(
        segment: origin,
        endSeconds: origin.endSeconds + steps,
        durationSeconds: widget.durationSeconds,
      ),
      _DragMode.move => movePreviewSegment(
        segment: origin,
        deltaSeconds: steps,
        durationSeconds: widget.durationSeconds,
      ),
    };
    // Consume the whole seconds that were just applied and keep the
    // sub-second remainder. Advancing from the last applied segment (rather
    // than the drag origin) lets a drag reverse direction immediately after
    // hitting a boundary.
    _dragOrigin = next;
    _dragDx -= steps * pixelsPerSecond;
    if (next == _lastEmitted) return;
    _lastEmitted = next;
    widget.onChanged(next);
    unawaited(_seekPreview(next, mode));
  }

  void _endDrag() {
    _resetDrag();
  }

  Future<void> _seekPreview(PreviewSegment segment, _DragMode mode) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    var target = Duration(seconds: segment.startSeconds);
    if (mode == _DragMode.end) {
      target = Duration(milliseconds: segment.endMs - 200);
      final start = Duration(seconds: segment.startSeconds);
      if (target < start) target = start;
    }
    await controller.seekTo(target);
  }

  String _time(int seconds) => formatDuration(seconds * 1000);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPreview(context),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: PreviewSegmentPicker.timelineInset,
          ),
          child: Row(
            children: [
              Text(
                '起点 ${_time(widget.segment.startSeconds)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Spacer(),
              Text(
                '结束 ${_time(widget.segment.endSeconds)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        _buildTimeline(context),
        const SizedBox(height: 4),
        Text(
          widget.enabled ? '拖动两端调整片段，拖动中间整体移动' : '生成过程中暂不可调整片段',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildPreview(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.42;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Center(
        child: AspectRatio(
          aspectRatio: widget.aspectRatio,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ColoredBox(
              color: Colors.black,
              child: widget.enabled
                  ? _buildEnabledPreview(context)
                  : _buildDisabledPreview(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEnabledPreview(BuildContext context) {
    final controller = _controller;
    if (_error != null) return _buildErrorPreview();
    if (controller == null) return _buildLoadingPreview();
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, child) {
        if (value.hasError) return _buildErrorPreview();
        if (!value.isInitialized) return _buildLoadingPreview();
        final aspect = value.aspectRatio > 0
            ? value.aspectRatio
            : widget.aspectRatio;
        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(_togglePlay()),
              child: Center(
                child: AspectRatio(
                  aspectRatio: aspect,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 22, 8, 6),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 150;
                    return Row(
                      children: [
                        IconButton(
                          key: const ValueKey('preview-segment-play'),
                          tooltip: value.isPlaying ? '暂停预览片段' : '播放预览片段',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          padding: EdgeInsets.zero,
                          iconSize: 22,
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.black54,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => unawaited(_togglePlay()),
                          icon: Icon(
                            value.isPlaying ? Icons.pause : Icons.play_arrow,
                          ),
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 2),
                          Expanded(
                            child: Text(
                              '${formatDuration(_relativePosition(value.position))} / '
                              '${formatDuration(widget.segment.lengthMs)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  int _relativePosition(Duration position) {
    final relative = position.inMilliseconds - widget.segment.startMs;
    return relative.clamp(0, widget.segment.lengthMs).toInt();
  }

  Widget _buildDisabledPreview(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.movie_outlined, color: Colors.white54, size: 30),
          const SizedBox(height: 8),
          Text(
            '正在生成预览…',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingPreview() {
    return const Center(
      child: CircularProgressIndicator(color: Colors.white70),
    );
  }

  Widget _buildErrorPreview() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.white70),
            const SizedBox(height: 8),
            Text(
              _error ?? '无法预览源视频',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimeline(BuildContext context) {
    final controller = _controller;
    if (controller == null) return _timelineBody(context, null);
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, child) {
        final seconds = value.isInitialized
            ? value.position.inMilliseconds / 1000.0
            : null;
        return _timelineBody(context, seconds);
      },
    );
  }

  Widget _timelineBody(BuildContext context, double? playheadSeconds) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = PreviewSegmentPicker.timelineInset;
        final trackWidth = math.max(0.0, constraints.maxWidth - inset * 2);
        _trackWidth = trackWidth;
        final duration = widget.durationSeconds.toDouble();
        final startFraction = duration > 0
            ? widget.segment.startSeconds / duration
            : 0.0;
        final endFraction = duration > 0
            ? widget.segment.endSeconds / duration
            : 0.0;
        final startX = inset + startFraction * trackWidth;
        final endX = inset + endFraction * trackWidth;
        final selectionWidth = math.max(0.0, endX - startX);
        final playheadX = duration <= 0
            ? null
            : playheadSeconds == null
            ? null
            : inset +
                  (playheadSeconds.clamp(0.0, duration) / duration) *
                      trackWidth;

        return SizedBox(
          key: const ValueKey('preview-segment-timeline'),
          height: _timelineHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: inset,
                top: (_timelineHeight - _trackHeight) / 2,
                width: trackWidth,
                height: _trackHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(_trackHeight / 2),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                ),
              ),
              Positioned(
                left: startX,
                top: (_timelineHeight - _trackHeight) / 2,
                width: selectionWidth,
                height: _trackHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(_trackHeight / 2),
                    border: Border.all(color: scheme.primary),
                  ),
                ),
              ),
              if (selectionWidth > 34)
                Positioned(
                  left: startX,
                  top: 0,
                  bottom: 0,
                  width: selectionWidth,
                  child: GestureDetector(
                    key: const ValueKey('preview-segment-body'),
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: widget.enabled
                        ? (_) => _beginDrag(_DragMode.move)
                        : null,
                    onHorizontalDragUpdate: widget.enabled
                        ? (details) => _updateDrag(details.delta.dx)
                        : null,
                    onHorizontalDragEnd: widget.enabled
                        ? (_) => _endDrag()
                        : null,
                    onHorizontalDragCancel: widget.enabled ? _endDrag : null,
                    child: Center(
                      child: Icon(
                        Icons.drag_indicator,
                        size: 16,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ),
              if (playheadX != null)
                Positioned(
                  left: playheadX - 1,
                  top: 14,
                  width: 2,
                  height: _timelineHeight - 28,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.onSurface,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
                ),
              _handle(
                key: const ValueKey('preview-segment-start-handle'),
                left: startX - inset,
                mode: _DragMode.start,
                scheme: scheme,
              ),
              _handle(
                key: const ValueKey('preview-segment-end-handle'),
                left: endX - inset,
                mode: _DragMode.end,
                scheme: scheme,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _handle({
    required Key key,
    required double left,
    required _DragMode mode,
    required ColorScheme scheme,
  }) {
    return Positioned(
      left: left,
      top: (_timelineHeight - _handleHeight) / 2,
      width: PreviewSegmentPicker.handleHitWidth,
      height: _handleHeight,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: widget.enabled ? (_) => _beginDrag(mode) : null,
        onHorizontalDragUpdate: widget.enabled
            ? (details) => _updateDrag(details.delta.dx)
            : null,
        onHorizontalDragEnd: widget.enabled ? (_) => _endDrag() : null,
        onHorizontalDragCancel: widget.enabled ? _endDrag : null,
        child: Center(
          child: Container(
            width: _handleVisualWidth,
            height: _handleHeight - 8,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(_handleVisualWidth / 2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
