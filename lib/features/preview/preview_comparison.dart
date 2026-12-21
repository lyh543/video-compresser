import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/utils/format.dart';
import 'preview_playback.dart';

String _heroTag(int index) => 'preview-video-$index';

String _labelFor(PreviewPlaybackController playback, int index) {
  final source = playback.sources[index];
  final bitrate = formatBitrate(source.bitrate);
  if (source.isOriginal) return '原始 · $bitrate';
  return '${source.label} 码率 · $bitrate';
}

/// Four-way comparison grid with one shared playback timeline.
class PreviewComparison extends StatelessWidget {
  const PreviewComparison({
    super.key,
    required this.playback,
    required this.videoTitle,
    required this.segmentLabel,
    required this.videoAspectRatio,
    required this.onChangeSegment,
  });

  final PreviewPlaybackController playback;
  final String videoTitle;
  final String segmentLabel;
  final double videoAspectRatio;
  final VoidCallback onChangeSegment;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Column(
        children: [
          _header(),
          Expanded(child: _grid(context)),
          _PreviewControls(playback: playback),
        ],
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  videoTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '片段 $segmentLabel · 点击任意视频可放大',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onChangeSegment,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: const Text('更改片段'),
          ),
        ],
      ),
    );
  }

  Widget _grid(BuildContext context) {
    const spacing = 8.0;
    final ratio = videoAspectRatio > 0 ? videoAspectRatio : 16 / 9;
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableHeight = math.max(0.0, constraints.maxHeight);
        final widthByHeight = math.max(
          0.0,
          (availableHeight - spacing) * ratio + spacing,
        );
        final width = math.min(constraints.maxWidth, widthByHeight);
        if (width <= 0) return const SizedBox.shrink();
        final height = (width - spacing) / ratio + spacing;
        return Center(
          child: SizedBox(
            width: width,
            height: height,
            child: GridView.count(
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              crossAxisCount: 2,
              mainAxisSpacing: spacing,
              crossAxisSpacing: spacing,
              childAspectRatio: ratio,
              children: [
                for (var i = 0; i < playback.length; i++) _tile(context, i),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tile(BuildContext context, int index) {
    return Semantics(
      button: true,
      label: '${_labelFor(playback, index)}，放大',
      child: GestureDetector(
        key: ValueKey('preview-tile-$index'),
        onTap: () => _openEnlarged(context, index),
        child: Hero(
          tag: _heroTag(index),
          child: _VideoFrame(playback: playback, index: index),
        ),
      ),
    );
  }

  void _openEnlarged(BuildContext context, int index) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (context, animation, secondaryAnimation) {
          return PreviewEnlargedPage(
            playback: playback,
            index: index,
            videoAspectRatio: videoAspectRatio,
          );
        },
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
            child: child,
          );
        },
      ),
    );
  }
}

/// Full-screen view of one of the four previews.
///
/// The other three controllers keep playing, exactly like they do in the
/// grid, so returning to the grid is seamless and the four videos stay on the
/// same timeline.
class PreviewEnlargedPage extends StatelessWidget {
  const PreviewEnlargedPage({
    super.key,
    required this.playback,
    required this.index,
    required this.videoAspectRatio,
  });

  final PreviewPlaybackController playback;
  final int index;
  final double videoAspectRatio;

  @override
  Widget build(BuildContext context) {
    final ratio = videoAspectRatio > 0 ? videoAspectRatio : 16 / 9;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: '返回四格',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          _labelFor(playback, index),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = math.min(
                  constraints.maxWidth,
                  constraints.maxHeight * ratio,
                );
                final height = width / ratio;
                return Center(
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: Hero(
                      tag: _heroTag(index),
                      child: _VideoFrame(playback: playback, index: index),
                    ),
                  ),
                );
              },
            ),
          ),
          _PreviewControls(playback: playback),
        ],
      ),
    );
  }
}

class _VideoFrame extends StatelessWidget {
  const _VideoFrame({required this.playback, required this.index});

  final PreviewPlaybackController playback;
  final int index;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ColoredBox(
        color: Colors.white10,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _surface(),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(6, 12, 6, 4),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Text(
                  _labelFor(playback, index),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _surface() {
    final controller = playback.controllerAt(index);
    if (controller == null) {
      return _errorTile(playback.errorAt(index) ?? '无法播放该视频');
    }
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, child) {
        if (value.hasError) {
          return _errorTile(value.errorDescription ?? '无法播放该视频');
        }
        if (!value.isInitialized) {
          return const Center(
            child: CircularProgressIndicator(color: Colors.white70),
          );
        }
        final aspectRatio = value.aspectRatio > 0 ? value.aspectRatio : 16 / 9;
        return Center(
          child: AspectRatio(
            aspectRatio: aspectRatio,
            child: VideoPlayer(controller),
          ),
        );
      },
    );
  }

  Widget _errorTile(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.white70),
            const SizedBox(height: 6),
            Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewControls extends StatefulWidget {
  const _PreviewControls({required this.playback});

  final PreviewPlaybackController playback;

  @override
  State<_PreviewControls> createState() => _PreviewControlsState();
}

class _PreviewControlsState extends State<_PreviewControls> {
  bool _resumeAfterScrub = false;
  double? _dragMs;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.playback,
      builder: (context, child) {
        final playback = widget.playback;
        final durationMs = playback.duration.inMilliseconds;
        final canScrub = durationMs > 0;
        final max = canScrub ? durationMs.toDouble() : 1.0;
        final positionMs =
            _dragMs ??
            playback.position.inMilliseconds.clamp(0, durationMs).toDouble();
        final sliderValue = canScrub
            ? positionMs.clamp(0, max).toDouble()
            : 0.0;

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 22,
                  ),
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  overlayColor: Colors.white24,
                ),
                child: Slider(
                  value: sliderValue,
                  min: 0,
                  max: max,
                  onChangeStart: canScrub ? (_) => _startScrub() : null,
                  onChanged: canScrub
                      ? (value) => setState(() => _dragMs = value)
                      : null,
                  onChangeEnd: canScrub ? _endScrub : null,
                ),
              ),
              Row(
                children: [
                  IconButton(
                    tooltip: playback.isPlaying ? '暂停' : '播放',
                    onPressed: playback.isInitialized
                        ? () => unawaited(playback.togglePlay())
                        : null,
                    icon: Icon(
                      playback.isPlaying ? Icons.pause : Icons.play_arrow,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    '${formatDuration(playback.position.inMilliseconds)} / '
                    '${formatDuration(durationMs)}',
                    style: const TextStyle(color: Colors.white70),
                  ),
                  const Spacer(),
                  PopupMenuButton<int>(
                    tooltip: '声音来源',
                    icon: Icon(
                      playback.audioSource < 0
                          ? Icons.volume_off
                          : Icons.volume_up,
                      color: Colors.white,
                    ),
                    onSelected: (index) =>
                        unawaited(playback.setAudioSource(index)),
                    itemBuilder: (context) => [
                      const PopupMenuItem(value: -1, child: Text('静音')),
                      for (var i = 0; i < playback.length; i++)
                        PopupMenuItem(
                          value: i,
                          enabled: playback.isReady(i),
                          child: Text(
                            playback.sources[i].isOriginal
                                ? '原始声音'
                                : '${playback.sources[i].label} 码率声音',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _startScrub() {
    _resumeAfterScrub = widget.playback.isPlaying;
    if (widget.playback.isPlaying) unawaited(widget.playback.pause());
    setState(() {
      _dragMs = widget.playback.position.inMilliseconds.toDouble();
    });
  }

  Future<void> _endScrub(double milliseconds) async {
    final resume = _resumeAfterScrub;
    await widget.playback.seekTo(Duration(milliseconds: milliseconds.round()));
    if (!mounted) return;
    setState(() => _dragMs = null);
    if (resume) await widget.playback.play();
  }
}
