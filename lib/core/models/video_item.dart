import 'package:photo_manager/photo_manager.dart';

import '../utils/format.dart';

/// A video displayed in the media library.
class VideoItem {
  const VideoItem({
    required this.id,
    required this.path,
    required this.title,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.sizeBytes,
    this.createdAt,
    this.asset,
  });

  final String id;
  final String path;
  final String title;
  final int durationMs;
  final int width;
  final int height;
  final int sizeBytes;

  /// Date used for grouping/sorting in the library.
  ///
  /// This is the asset's modification date rather than its creation date:
  /// moving a video out of the media store and restoring it later resets
  /// Android's `DATE_ADDED` to the rescan time, while the file's modification
  /// date is preserved by the conversion and trash/restore code.
  final DateTime? createdAt;
  final AssetEntity? asset;

  int get pixels => width * height;

  static Future<VideoItem> fromAsset(AssetEntity asset) async {
    String path = '';
    try {
      final file = await asset.originFile ?? await asset.file;
      path = file?.path ?? '';
    } catch (_) {
      path = '';
    }
    int size = 0;
    try {
      size = await asset.fileSize;
    } catch (_) {
      size = 0;
    }
    final title = (asset.title == null || asset.title!.trim().isEmpty)
        ? (path.isEmpty ? '未命名视频' : path.split(RegExp(r'[\\/]')).last)
        : asset.title!.trim();
    return VideoItem(
      id: asset.id,
      path: path,
      title: title,
      durationMs: asset.duration * 1000,
      width: asset.width,
      height: asset.height,
      sizeBytes: size,
      createdAt: asset.modifiedDateTime,
      asset: asset,
    );
  }

  /// Overall bitrate (video + audio) estimated from file size and duration.
  /// Used when the container does not expose a bitrate for the video track.
  int? get estimatedBitrate {
    if (sizeBytes <= 0 || durationMs <= 0) return null;
    return (sizeBytes * 8 * 1000 / durationMs).round();
  }

  String get durationLabel => formatDuration(durationMs);
  String get sizeLabel => formatBytes(sizeBytes);
  String get resolutionLabel {
    if (width <= 0 || height <= 0) return '未知分辨率';
    final shortEdge = width < height ? width : height;
    final longEdge = width < height ? height : width;
    return '${longEdge}x$shortEdge';
  }
}
