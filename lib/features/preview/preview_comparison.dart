import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/utils/format.dart';
import 'preview_playback.dart';

const double kPreviewLandscapeSidebarFraction = 0.25;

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
      key: const ValueKey('preview-comparison'),
      color: Colors.black,
      child: Column(
        children: [
          PreviewHeader(
            videoTitle: videoTitle,
            segmentLabel: segmentLabel,
            onChangeSegment: onChangeSegment,
          ),
          Expanded(
            child: PreviewGrid(
              playback: playback,
              videoAspectRatio: videoAspectRatio,
            ),
          ),
          PreviewControls(playback: playback),
        ],
      ),
    );
  }
}

/// Title and segment information for the preview.
///
/// [compact] stacks the information vertically so it fits in the 25% side
/// panel used in landscape orientation.
class PreviewHeader extends StatelessWidget {
  const PreviewHeader({
    super.key,
    required this.videoTitle,
    required this.segmentLabel,
    required this.onChangeSegment,
    this.compact = false,
  });

  final String videoTitle;
  final String segmentLabel;
  final VoidCallback onChangeSegment;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            videoTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '片段 $segmentLabel',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 2),
          const Text(
            '点击任意视频可放大',
            style: TextStyle(color: Colors.white54, fontSize: 11),
          ),
          const SizedBox(height: 2),
          TextButton(
            onPressed: onChangeSegment,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 28),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('更改片段'),
          ),
        ],
      );
    }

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
}

/// The four preview tiles, sized to preserve the source aspect ratio.
class PreviewGrid extends StatelessWidget {
  const PreviewGrid({
    super.key,
    required this.playback,
    required this.videoAspectRatio,
  });

  final PreviewPlaybackController playback;
  final double videoAspectRatio;

  @override
  Widget build(BuildContext context) {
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
    if (MediaQuery.orientationOf(context) == Orientation.landscape) {
      return _buildLandscape(context);
    }
    return _buildPortrait(context);
  }

  Widget _buildPortrait(BuildContext context) {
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
          Expanded(child: _buildVideo(context)),
          PreviewControls(playback: playback),
        ],
      ),
    );
  }

  /// Enlarged preview uses the same left/right split as the four-way page:
  /// title and controls on the left, the video on the right.
  Widget _buildLandscape(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    key: const ValueKey('preview-enlarged-side-panel'),
                    width:
                        constraints.maxWidth * kPreviewLandscapeSidebarFraction,
                    child: _buildSidePanel(context),
                  ),
                  Expanded(
                    child: Container(
                      key: const ValueKey('preview-enlarged-video-area'),
                      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                      child: _buildVideo(context),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildSidePanel(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: '返回四格',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _labelFor(playback, index),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          const Text(
            '点击返回按钮回到四宫格',
            style: TextStyle(color: Colors.white54, fontSize: 11),
          ),
          const Spacer(),
          PreviewControls(playback: playback, compact: true),
        ],
      ),
    );
  }

  Widget _buildVideo(BuildContext context) {
    final ratio = videoAspectRatio > 0 ? videoAspectRatio : 16 / 9;
    return LayoutBuilder(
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

/// Shared playback timeline and controls.
///
/// [compact] is used in the narrow left panel in landscape orientation.
class PreviewControls extends StatefulWidget {
  const PreviewControls({
    super.key,
    required this.playback,
    this.compact = false,
  });

  final PreviewPlaybackController playback;
  final bool compact;

  @override
  State<PreviewControls> createState() => _PreviewControlsState();
}

class _PreviewControlsState extends State<PreviewControls> {
  bool _resumeAfterScrub = false;
  double? _dragMs;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.playback,
      builder: (context, child) {
        final playback = widget.playback;
        final compact = widget.compact;
        final durationMs = playback.duration.inMilliseconds;
        final canScrub = durationMs > 0;
        final max = canScrub ? durationMs.toDouble() : 1.0;
        final positionMs =
            _dragMs ??
            playback.position.inMilliseconds.clamp(0, durationMs).toDouble();
        final sliderValue = canScrub
            ? positionMs.clamp(0, max).toDouble()
            : 0.0;

        final playButton = IconButton(
          tooltip: playback.isPlaying ? '暂停' : '播放',
          onPressed: playback.isInitialized
              ? () => unawaited(playback.togglePlay())
              : null,
          icon: Icon(
            playback.isPlaying ? Icons.pause : Icons.play_arrow,
            color: Colors.white,
          ),
          iconSize: compact ? 22 : null,
          padding: compact ? EdgeInsets.zero : null,
          constraints: compact
              ? const BoxConstraints.tightFor(width: 36, height: 36)
              : null,
          visualDensity: compact ? VisualDensity.compact : null,
        );
        final audioButton = PopupMenuButton<int>(
          tooltip: '声音来源',
          iconSize: compact ? 22 : null,
          padding: compact ? EdgeInsets.zero : const EdgeInsets.all(8.0),
          style: compact
              ? IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
              : null,
          icon: Icon(
            playback.audioSource < 0 ? Icons.volume_off : Icons.volume_up,
            color: Colors.white,
          ),
          onSelected: (index) => unawaited(playback.setAudioSource(index)),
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
        );
        final timeText = Text(
          '${formatDuration(playback.position.inMilliseconds)} / '
          '${formatDuration(durationMs)}',
          maxLines: 1,
          style: TextStyle(
            color: Colors.white70,
            fontSize: compact ? 12 : null,
          ),
        );

        return Padding(
          padding: compact
              ? const EdgeInsets.fromLTRB(0, 4, 0, 0)
              : const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: compact ? 3 : 4,
                  thumbShape: RoundSliderThumbShape(
                    enabledThumbRadius: compact ? 6 : 7,
                  ),
                  overlayShape: RoundSliderOverlayShape(
                    overlayRadius: compact ? 18 : 22,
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
              if (compact)
                Row(
                  children: [
                    playButton,
                    const SizedBox(width: 4),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: timeText,
                      ),
                    ),
                    const SizedBox(width: 4),
                    audioButton,
                  ],
                )
              else
                Row(
                  children: [playButton, timeText, const Spacer(), audioButton],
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
