import 'package:flutter/services.dart';

import '../models/cpu_usage.dart';
import '../models/gpu_usage.dart';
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

  Future<CpuUsage> cpuUsage() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('cpuUsage');
      if (map == null) return const CpuUsage(scope: 'system');
      return CpuUsage.fromMap(map);
    } catch (_) {
      return const CpuUsage(scope: 'system');
    }
  }

  Future<void> resetCpuUsage() async {
    try {
      await _channel.invokeMethod<void>('resetCpuUsage');
    } catch (_) {}
  }

  Future<GpuUsage> gpuUsage() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('gpuUsage');
      if (map == null) return GpuUsage.unsupported;
      return GpuUsage.fromMap(map);
    } catch (_) {
      return GpuUsage.unsupported;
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
