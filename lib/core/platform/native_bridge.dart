import 'package:flutter/services.dart';

import '../models/video_codec_support.dart';
import '../models/video_meta.dart';

/// Thin wrapper around the small native Android bridge.
class NativeBridge {
  NativeBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('video_compressor/native');

  final MethodChannel _channel;
  VoidCallback? _onStatusTap;

  Future<VideoMeta> videoMetadata(String path) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'videoMetadata',
      {'path': path},
    );
    if (map == null) {
      throw PlatformException(code: 'metadata_failed', message: '无法读取视频信息');
    }
    return VideoMeta.fromMap(map);
  }

  Future<Uint8List?> extractThumbnail(String path, {int width = 480}) async {
    try {
      return await _channel.invokeMethod<Uint8List>('extractThumbnail', {
        'path': path,
        'width': width,
      });
    } catch (_) {
      return null;
    }
  }

  Future<void> refreshMedia(String path) async {
    try {
      await _channel.invokeMethod<void>('refreshMedia', {'path': path});
    } catch (_) {
      // Rescanning is best-effort; the file itself is already in place.
    }
  }

  /// Asks the system for an app that can open the video. Returns false when
  /// the video is missing or no app can handle it.
  Future<bool> openWith(String path) async {
    try {
      return await _channel.invokeMethod<bool>('openWith', {'path': path}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the folder containing the video in the system file manager.
  Future<bool> openDirectory(String path) async {
    try {
      return await _channel.invokeMethod<bool>('openDirectory', {
            'path': path,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Shares one or more videos through the system share sheet.
  Future<bool> shareVideos(List<String> paths) async {
    if (paths.isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('shareVideos', {
            'paths': paths,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> startConversionService({
    required String title,
    required String text,
    required int progress,
  }) async {
    try {
      await _channel.invokeMethod<void>('startService', {
        'title': title,
        'text': text,
        'progress': progress,
      });
    } catch (_) {}
  }

  Future<void> updateConversionService({
    required String title,
    required String text,
    required int progress,
  }) async {
    try {
      await _channel.invokeMethod<void>('updateService', {
        'title': title,
        'text': text,
        'progress': progress,
      });
    } catch (_) {}
  }

  Future<void> stopConversionService() async {
    try {
      await _channel.invokeMethod<void>('stopService');
    } catch (_) {}
  }

  void listenStatusTap(VoidCallback callback) {
    _onStatusTap = callback;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openStatusTab') _onStatusTap?.call();
    });
  }

  Future<bool> consumeOpenStatus() async {
    try {
      return await _channel.invokeMethod<bool>('consumeOpenStatus') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<VideoCodecSupport> videoCodecSupport() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'videoCodecSupport',
      );
      if (map == null) return VideoCodecSupport.softwareOnly;
      return VideoCodecSupport.fromMap(map);
    } catch (_) {
      // If the native probe fails, prefer the safe software path.
      return VideoCodecSupport.softwareOnly;
    }
  }

  Future<bool> hasNotificationPermission() async {
    try {
      return await _channel.invokeMethod<bool>('notificationPermission') ??
          true;
    } catch (_) {
      return true;
    }
  }
}
