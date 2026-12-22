import 'package:flutter/foundation.dart';
import 'package:video_compressor/core/models/video_codec_support.dart';
import 'package:video_compressor/core/models/video_meta.dart';
import 'package:video_compressor/core/platform/native_bridge.dart';

/// Native bridge that records notifications and never touches platform channels.
class FakeNativeBridge extends NativeBridge {
  final List<String> refreshed = [];
  final List<String> started = [];
  final List<Map<String, Object?>> updates = [];
  final List<String> stopped = [];
  final List<String> openedWith = [];
  final List<String> openedDirectories = [];
  final List<List<String>> shared = [];
  bool openWithSucceeds = true;
  bool openDirectorySucceeds = true;
  bool shareSucceeds = true;
  Uint8List? thumbnail = Uint8List.fromList([1, 2, 3]);
  VideoCodecSupport codecSupport = VideoCodecSupport.hardware;
  VideoMeta metadata = const VideoMeta(
    durationMs: 10000,
    width: 1920,
    height: 1080,
    bitrate: 12000000,
    frameRate: 30,
    codec: 'video/avc',
  );

  @override
  Future<VideoMeta> videoMetadata(String path) async => metadata;

  @override
  Future<Uint8List?> extractThumbnail(String path, {int width = 480}) async {
    return thumbnail;
  }

  @override
  Future<void> refreshMedia(String path) async {
    refreshed.add(path);
  }

  @override
  Future<bool> openWith(String path) async {
    openedWith.add(path);
    return openWithSucceeds;
  }

  @override
  Future<bool> openDirectory(String path) async {
    openedDirectories.add(path);
    return openDirectorySucceeds;
  }

  @override
  Future<bool> shareVideos(List<String> paths) async {
    shared.add(List<String>.of(paths));
    return shareSucceeds;
  }

  @override
  Future<void> startConversionService({
    required String title,
    required String text,
    required int progress,
  }) async {
    started.add('$title|$text|$progress');
  }

  @override
  Future<void> updateConversionService({
    required String title,
    required String text,
    required int progress,
  }) async {
    updates.add({'title': title, 'text': text, 'progress': progress});
  }

  @override
  Future<void> stopConversionService() async {
    stopped.add('stopped');
  }

  @override
  Future<VideoCodecSupport> videoCodecSupport() async => codecSupport;

  @override
  void listenStatusTap(VoidCallback callback) {}

  @override
  Future<bool> consumeOpenStatus() async => false;

  @override
  Future<bool> hasNotificationPermission() async => true;
}
