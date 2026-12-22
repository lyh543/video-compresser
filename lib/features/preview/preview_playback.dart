import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../../core/platform/video_view.dart';

/// One of the four videos shown in the comparison grid.
class PreviewPlaybackSource {
  const PreviewPlaybackSource({
    required this.label,
    required this.path,
    required this.offsetMs,
    required this.isOriginal,
    this.bitrate,
  });

  final String label;
  final String path;

  /// Position in the source file where this clip's timeline starts. The
  /// original video uses the segment start; generated clips start at zero.
  final int offsetMs;

  final bool isOriginal;

  /// Target video bitrate for generated clips, source bitrate for the original.
  final int? bitrate;
}

/// Shared playback state for the four preview videos.
///
/// All four players stay active and play together, including while one of
/// them is enlarged. The shared timeline is read from one active controller
/// (the original when available) instead of a wall clock. Players are only
/// seeked when the user plays, pauses or scrubs; periodically seeking players
/// to "correct" clock drift made the preview stutter badly.
class PreviewPlaybackController extends ChangeNotifier {
  PreviewPlaybackController({
    required List<PreviewPlaybackSource> sources,
    required this.clipDuration,
    this.tickInterval = const Duration(milliseconds: 200),
  }) : sources = List.unmodifiable(sources);

  final List<PreviewPlaybackSource> sources;
  final Duration clipDuration;

  /// How often the active controller's position is sampled for the timeline.
  final Duration tickInterval;

  List<VideoPlayerController?> _controllers = [];
  List<String?> _errors = [];
  List<bool> _ready = [];

  bool _initStarted = false;
  bool _initialized = false;
  bool _playing = false;
  bool _closed = false;
  bool _notifierDisposed = false;
  int _operation = 0;

  Duration _position = Duration.zero;
  Timer? _ticker;
  int _audioSource = -1;

  bool get isInitialized => _initialized;
  bool get isPlaying => _playing;
  Duration get duration => clipDuration;
  int get audioSource => _audioSource;
  int get length => sources.length;
  Duration get position => _position;

  VideoPlayerController? controllerAt(int index) {
    if (index < 0 || index >= _controllers.length) return null;
    return _controllers[index];
  }

  bool isReady(int index) {
    if (index < 0 || index >= _ready.length) return false;
    return _ready[index];
  }

  String? errorAt(int index) {
    if (index < 0 || index >= _errors.length) return null;
    return _errors[index];
  }

  /// Initializes every controller and positions it on the segment start.
  Future<void> initialize() async {
    if (_initStarted || _closed) return;
    _initStarted = true;

    _controllers = List<VideoPlayerController?>.filled(sources.length, null);
    _errors = List<String?>.filled(sources.length, null);
    _ready = List<bool>.filled(sources.length, false);

    await Future.wait([
      for (var i = 0; i < sources.length; i++) _initializeSlot(i),
    ]);
    if (_closed) return;

    _audioSource = _preferredAudioSource();
    await _applyVolumes();
    if (_closed) return;
    await _seekIndices(_readyIndices(), Duration.zero);
    if (_closed) return;

    _initialized = true;
    notifyListeners();
  }

  Future<void> _initializeSlot(int index) async {
    final source = sources[index];
    final controller = VideoPlayerController.file(
      File(source.path),
      viewType: kInAppVideoViewType,
      // Each ExoPlayer requests audio focus by default. With four players the
      // last one to start steals focus and the others are paused by Android.
      // Only one controller is unmuted, so the players may all mix safely.
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _controllers[index] = controller;
    try {
      await controller.initialize();
      if (_closed) return;
      if (controller.value.hasError) {
        throw StateError(controller.value.errorDescription ?? '播放器初始化失败');
      }
      await controller.setLooping(false);
      final offset = Duration(milliseconds: source.offsetMs);
      await controller.seekTo(offset < Duration.zero ? Duration.zero : offset);
      if (_closed) return;
      _ready[index] = true;
    } catch (error) {
      if (_closed) return;
      _ready[index] = false;
      _errors[index] = '无法播放：$error';
      _controllers[index] = null;
      try {
        await controller.dispose();
      } catch (_) {
        // The controller may have failed before it was created.
      }
    }
  }

  int _preferredAudioSource() {
    final original = sources.indexWhere((source) => source.isOriginal);
    if (original >= 0 && isReady(original)) return original;
    for (var i = 0; i < sources.length; i++) {
      if (isReady(i)) return i;
    }
    return -1;
  }

  List<int> _readyIndices() {
    return [
      for (var i = 0; i < sources.length; i++)
        if (isReady(i)) i,
    ];
  }

  int? _masterIndex() {
    int? fallback;
    for (var i = 0; i < sources.length; i++) {
      if (!isReady(i)) continue;
      if (sources[i].isOriginal) return i;
      fallback ??= i;
    }
    return fallback;
  }

  Duration _localPositionOf(int index, VideoPlayerController controller) {
    final raw = controller.value.position;
    final offset = Duration(milliseconds: sources[index].offsetMs);
    return _clampToClip(raw - offset);
  }

  Duration _masterPosition() {
    final index = _masterIndex();
    if (index == null) return _position;
    final controller = _controllers[index];
    if (controller == null || !controller.value.isInitialized) return _position;
    return _localPositionOf(index, controller);
  }

  Future<void> _applyVolumes() async {
    final tasks = <Future<void>>[];
    for (var i = 0; i < sources.length; i++) {
      final controller = _controllers[i];
      if (controller == null || !isReady(i)) continue;
      tasks.add(
        controller
            .setVolume(i == _audioSource ? 1.0 : 0.0)
            .catchError((Object _) {}),
      );
    }
    await Future.wait(tasks);
  }

  Future<void> setAudioSource(int index) async {
    if (_closed) return;
    if (index < -1 || index >= sources.length) return;
    if (index >= 0 && !isReady(index)) return;
    if (index == _audioSource) return;
    _audioSource = index;
    await _applyVolumes();
    if (_closed) return;
    notifyListeners();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(tickInterval, (_) => _onTick());
  }

  Future<void> togglePlay() async {
    if (_playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> play() async {
    if (_closed || _playing || !_initialized) return;
    final active = _readyIndices();
    if (active.isEmpty) return;

    final token = ++_operation;
    var start = _position;
    if (start >= clipDuration) start = Duration.zero;
    _position = start;
    await _seekIndices(active, start);
    if (_closed || token != _operation) return;

    _playing = true;
    _startTicker();
    notifyListeners();
    await _playIndices(active);
  }

  Future<void> pause() async {
    if (_closed) return;
    _operation++;
    if (!_playing) return;
    _position = _masterPosition();
    _playing = false;
    _ticker?.cancel();
    _ticker = null;
    notifyListeners();
    await _pauseIndices(_readyIndices());
  }

  /// Seeks the shared timeline. The caller pauses first (as the scrub handle
  /// does) and can resume with [play] when desired.
  Future<void> seekTo(Duration target) async {
    if (_closed) return;
    final token = ++_operation;
    if (_playing) {
      _position = _masterPosition();
      _playing = false;
      _ticker?.cancel();
      _ticker = null;
      await _pauseIndices(_readyIndices());
      if (_closed || token != _operation) return;
    }
    _position = _clampToClip(target);
    await _seekIndices(_readyIndices(), _position);
    if (_closed) return;
    notifyListeners();
  }

  Future<void> _playIndices(List<int> indices) async {
    final tasks = <Future<void>>[];
    for (final index in indices) {
      final controller = _controllers[index];
      if (controller == null) continue;
      tasks.add(controller.play().catchError((Object _) {}));
    }
    await Future.wait(tasks);
  }

  Future<void> _pauseIndices(List<int> indices) async {
    final tasks = <Future<void>>[];
    for (final index in indices) {
      final controller = _controllers[index];
      if (controller == null) continue;
      tasks.add(controller.pause().catchError((Object _) {}));
    }
    await Future.wait(tasks);
  }

  Future<void> _seekIndices(List<int> indices, Duration position) async {
    final tasks = <Future<void>>[];
    for (final index in indices) {
      final controller = _controllers[index];
      if (controller == null) continue;
      tasks.add(
        controller
            .seekTo(
              _clampToController(controller, _slotTarget(index, position)),
            )
            .catchError((Object _) {}),
      );
    }
    await Future.wait(tasks);
  }

  Duration _slotTarget(int index, Duration position) {
    return position + Duration(milliseconds: sources[index].offsetMs);
  }

  Duration _clampToClip(Duration value) {
    if (value < Duration.zero) return Duration.zero;
    if (value > clipDuration) return clipDuration;
    return value;
  }

  Duration _clampToController(
    VideoPlayerController controller,
    Duration target,
  ) {
    final duration = controller.value.duration;
    if (duration <= Duration.zero) {
      return target < Duration.zero ? Duration.zero : target;
    }
    if (target < Duration.zero) return Duration.zero;
    if (target > duration) return duration;
    return target;
  }

  /// Exposes one clock tick so host tests can drive playback without waiting
  /// for real timers.
  @visibleForTesting
  void debugSyncTick() => _onTick();

  void _onTick() {
    if (_closed || !_playing) return;
    final index = _masterIndex();
    if (index == null) {
      _finish();
      return;
    }
    final master = _controllers[index];
    if (master == null || !master.value.isInitialized) {
      _finish();
      return;
    }
    final current = _localPositionOf(index, master);
    if (current >= clipDuration) {
      _finish();
      return;
    }
    if (!master.value.isPlaying) {
      final masterDuration = master.value.duration;
      final reachedOwnEnd =
          master.value.isCompleted ||
          (masterDuration > Duration.zero &&
              master.value.position >= masterDuration);
      if (reachedOwnEnd) {
        _finish();
      } else {
        // The platform paused this player for an external reason (for
        // example audio focus loss). Reflect that without jumping to the end.
        _position = current;
        _playing = false;
        _ticker?.cancel();
        _ticker = null;
        notifyListeners();
        unawaited(_pauseIndices(_readyIndices()));
      }
      return;
    }
    _position = current;
    notifyListeners();
  }

  void _finish() {
    _operation++;
    _position = clipDuration;
    _playing = false;
    _ticker?.cancel();
    _ticker = null;
    notifyListeners();
    unawaited(_pauseIndices(_readyIndices()));
  }

  /// Releases the video controllers. Safe to call more than once, and safe to
  /// call instead of [dispose] when temporary files are about to be deleted.
  Future<void> close() async {
    if (_closed) {
      _disposeNotifier();
      return;
    }
    _closed = true;
    _operation++;
    _playing = false;
    _ticker?.cancel();
    _ticker = null;
    final controllers = _controllers
        .whereType<VideoPlayerController>()
        .toList();
    for (final controller in controllers) {
      try {
        await controller.dispose();
      } catch (_) {
        // A controller that failed to initialize may already be disposed.
      }
    }
    _disposeNotifier();
  }

  @override
  void dispose() {
    if (!_closed) {
      _closed = true;
      _operation++;
      _playing = false;
      _ticker?.cancel();
      _ticker = null;
      for (final controller
          in _controllers.whereType<VideoPlayerController>()) {
        unawaited(controller.dispose());
      }
    }
    if (!_notifierDisposed) {
      _notifierDisposed = true;
      super.dispose();
    }
  }

  void _disposeNotifier() {
    if (_notifierDisposed) return;
    _notifierDisposed = true;
    super.dispose();
  }
}
