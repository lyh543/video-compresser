import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class FakeVideoPlayer {
  FakeVideoPlayer(
    this.id,
    this.dataSource,
    this.videoPlayerOptions,
    this.viewType,
  );

  final int id;
  final DataSource dataSource;
  final VideoPlayerOptions? videoPlayerOptions;
  final VideoViewType viewType;
  Duration duration = const Duration(seconds: 10);
  Duration position = Duration.zero;
  double volume = 1;
  double speed = 1;
  bool playing = false;
  bool looping = false;
  int playCalls = 0;
  int pauseCalls = 0;
  final List<Duration> seeks = [];
}

/// Minimal video player platform used by host-side widget/unit tests.
class FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  FakeVideoPlayerPlatform({this.duration = const Duration(seconds: 10)});

  final Duration duration;
  final Map<int, FakeVideoPlayer> players = {};
  int _nextId = 1;

  FakeVideoPlayer playerForPath(String path) {
    return players.values.firstWhere(
      (player) => player.dataSource.uri?.contains(path) ?? false,
      orElse: () => throw StateError('No fake player for $path'),
    );
  }

  Iterable<FakeVideoPlayer> get playingPlayers =>
      players.values.where((player) => player.playing);

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    final player = FakeVideoPlayer(
      id,
      options.dataSource,
      options.videoPlayerOptions,
      options.viewType,
    );
    player.duration = duration;
    players[id] = player;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final player = players[playerId]!;
    return Stream<VideoEvent>.value(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: player.duration,
        size: const Size(1920, 1080),
      ),
    );
  }

  @override
  Future<void> dispose(int playerId) async {
    players.remove(playerId);
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    players[playerId]?.looping = looping;
  }

  @override
  Future<void> play(int playerId) async {
    final player = players[playerId];
    if (player == null) return;
    player.playing = true;
    player.playCalls++;
  }

  @override
  Future<void> pause(int playerId) async {
    final player = players[playerId];
    if (player == null) return;
    player.playing = false;
    player.pauseCalls++;
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    players[playerId]?.volume = volume;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    final player = players[playerId];
    if (player == null) return;
    player.position = position;
    player.seeks.add(position);
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    players[playerId]?.speed = speed;
  }

  @override
  Future<Duration> getPosition(int playerId) async {
    return players[playerId]?.position ?? Duration.zero;
  }

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool preventsDisplaySleepDuringVideoPlayback,
  ) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) {
    return SizedBox.expand(
      key: ValueKey<int>(options.playerId),
      child: const ColoredBox(color: Colors.black),
    );
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  Future<void> close() async {
    players.clear();
  }
}
