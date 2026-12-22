import 'package:flutter_test/flutter_test.dart';
import 'package:video_compressor/features/preview/preview_playback.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'support/fake_video_player_platform.dart';

const sources = [
  PreviewPlaybackSource(
    label: '1/4',
    path: '/clip/quarter.mp4',
    offsetMs: 0,
    isOriginal: false,
    bitrate: 3000000,
  ),
  PreviewPlaybackSource(
    label: '1/2',
    path: '/clip/half.mp4',
    offsetMs: 0,
    isOriginal: false,
    bitrate: 6000000,
  ),
  PreviewPlaybackSource(
    label: '3/4',
    path: '/clip/three_quarters.mp4',
    offsetMs: 0,
    isOriginal: false,
    bitrate: 9000000,
  ),
  PreviewPlaybackSource(
    label: '原始',
    path: '/clip/original.mp4',
    offsetMs: 2000,
    isOriginal: true,
    bitrate: 12000000,
  ),
];

Future<void> withPlatform(
  Future<void> Function(FakeVideoPlayerPlatform platform) body,
) async {
  final platform = FakeVideoPlayerPlatform();
  final previous = VideoPlayerPlatform.instance;
  VideoPlayerPlatform.instance = platform;
  try {
    await body(platform);
  } finally {
    await platform.close();
    VideoPlayerPlatform.instance = previous;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'initializes four players, seeks the original and mutes previews',
    () async {
      await withPlatform((platform) async {
        final playback = PreviewPlaybackController(
          sources: sources,
          clipDuration: const Duration(seconds: 5),
          tickInterval: const Duration(hours: 1),
        );
        try {
          await playback.initialize();

          expect(playback.isInitialized, isTrue);
          expect(platform.players, hasLength(4));
          expect(
            platform.players.values.every(
              (player) => player.videoPlayerOptions?.mixWithOthers == true,
            ),
            isTrue,
            reason: 'all four players must ignore audio focus so they can play together',
          );
          expect(
            platform.players.values.every(
              (player) => player.viewType == VideoViewType.platformView,
            ),
            isTrue,
            reason:
                'the texture view ignores the decoder crop and shows encoder '
                'padding as a green edge; the platform view applies the crop',
          );
          expect(playback.isReady(3), isTrue);
          expect(playback.audioSource, 3);

          final original = platform.playerForPath('/clip/original.mp4');
          final quarter = platform.playerForPath('/clip/quarter.mp4');
          expect(original.position, const Duration(seconds: 2));
          expect(original.volume, 1.0);
          expect(quarter.volume, 0.0);
          expect(playback.position, Duration.zero);

          await playback.setAudioSource(0);
          expect(quarter.volume, 1.0);
          expect(original.volume, 0.0);

          await playback.play();
          expect(playback.isPlaying, isTrue);
          expect(platform.playingPlayers, hasLength(4));

          await playback.pause();
          expect(playback.isPlaying, isFalse);
          expect(platform.playingPlayers, isEmpty);
        } finally {
          await playback.close();
        }
      });
    },
  );

  test(
    'playback follows one active controller without seeking lagging players',
    () async {
      await withPlatform((platform) async {
        final playback = PreviewPlaybackController(
          sources: sources,
          clipDuration: const Duration(seconds: 5),
          tickInterval: const Duration(hours: 1),
        );
        try {
          await playback.initialize();
          await playback.play();

          final original = platform.playerForPath('/clip/original.mp4');
          final quarter = platform.playerForPath('/clip/quarter.mp4');
          final master = playback.controllerAt(3)!;
          expect(master.value.isPlaying, isTrue);
          final seeksBefore = {
            for (final entry in platform.players.entries)
              entry.key: entry.value.seeks.length,
          };

          // The original is the timing master. Move it to 1 second into the
          // segment (3 seconds from the start of the file); the preview clips
          // are intentionally left behind to prove that the clock tick does
          // not seek every player back into place.
          original.position = const Duration(seconds: 3);
          master.value = master.value.copyWith(
            position: const Duration(seconds: 3),
          );
          playback.debugSyncTick();

          expect(playback.position, const Duration(seconds: 1));
          expect(quarter.position, Duration.zero);
          for (final entry in platform.players.entries) {
            expect(
              entry.value.seeks.length,
              seeksBefore[entry.key],
              reason: 'playing must not seek players to correct clock drift',
            );
          }

          // The master reaching the end stops the shared timeline.
          original.position = const Duration(seconds: 7);
          master.value = master.value.copyWith(
            position: const Duration(seconds: 7),
          );
          playback.debugSyncTick();
          expect(playback.position, const Duration(seconds: 5));
          expect(playback.isPlaying, isFalse);
          await Future<void>.delayed(Duration.zero);
          expect(platform.playingPlayers, isEmpty);
        } finally {
          await playback.close();
        }
      });
    },
  );
}
