import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.path, required this.title});

  final String path;
  final String title;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _controller;
  String? _error;
  Duration? _dragPosition;
  bool _resumeAfterScrub = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final controller = VideoPlayerController.file(File(widget.path));
    _controller = controller;
    try {
      await controller.initialize();
      await controller.play();
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = '无法播放该视频：$error');
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _onScrubStart(VideoPlayerController controller, VideoPlayerValue value) {
    _resumeAfterScrub = value.isPlaying;
    if (value.isPlaying) controller.pause();
    setState(() => _dragPosition = value.position);
  }

  void _onScrubChanged(double milliseconds) {
    setState(
      () => _dragPosition = Duration(milliseconds: milliseconds.round()),
    );
  }

  Future<void> _onScrubEnd(
    VideoPlayerController controller,
    double milliseconds,
  ) async {
    final target = Duration(milliseconds: milliseconds.round());
    final resume = _resumeAfterScrub;
    _resumeAfterScrub = false;
    setState(() => _dragPosition = target);
    try {
      await controller.seekTo(target);
    } catch (_) {
      // Seeks can fail for clips whose index is still being built. Still
      // restore playback so a failed seek does not leave the video paused.
    }
    if (resume) {
      try {
        await controller.play();
      } catch (_) {}
    }
    if (mounted) setState(() => _dragPosition = null);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.4),
        foregroundColor: Colors.white,
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            )
          : controller == null || !controller.value.isInitialized
          ? const Center(child: CircularProgressIndicator())
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: controller.value.aspectRatio,
                      child: VideoPlayer(controller),
                    ),
                  ),
                ),
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: controller,
                  builder: (context, value, child) {
                    final duration = value.duration;
                    final position = _dragPosition ?? value.position;
                    final durationMs = duration.inMilliseconds;
                    final canScrub = value.isInitialized && durationMs > 0;
                    final sliderMax = canScrub ? durationMs.toDouble() : 1.0;
                    final sliderValue = position.inMilliseconds
                        .clamp(0, sliderMax.toInt())
                        .toDouble();
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                      child: Column(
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
                              max: sliderMax,
                              onChangeStart: canScrub
                                  ? (v) => _onScrubStart(controller, value)
                                  : null,
                              onChanged: canScrub ? _onScrubChanged : null,
                              onChangeEnd: canScrub
                                  ? (v) => _onScrubEnd(controller, v)
                                  : null,
                            ),
                          ),
                          Row(
                            children: [
                              IconButton(
                                onPressed: () {
                                  if (value.isPlaying) {
                                    controller.pause();
                                  } else {
                                    controller.play();
                                  }
                                },
                                icon: Icon(
                                  value.isPlaying
                                      ? Icons.pause
                                      : Icons.play_arrow,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                '${_time(position)} / ${_time(duration)}',
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
    );
  }

  String _time(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (duration.inHours > 0) return '${duration.inHours}:$minutes:$seconds';
    return '$minutes:$seconds';
  }
}
