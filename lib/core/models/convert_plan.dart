import 'bitrate_bucket.dart';
import 'video_item.dart';
import 'video_meta.dart';

/// Why a video can be skipped by default, or null when conversion is useful.
String? conversionSkipReason({
  required String path,
  required VideoMeta meta,
  required int targetMbps,
}) {
  if (path.isEmpty) return '无法读取文件路径';
  final targetBps = targetMbps * 1000000;
  if (meta.hdr) return 'HDR 视频暂不支持硬件转码';
  final bitrate = meta.bitrate;
  if (meta.isHevc && bitrate != null && bitrate <= targetBps * 1.1) {
    return '已是 H.265 且码率不高于目标';
  }
  if (bitrate != null && bitrate <= targetBps * 0.95) {
    return '源码率低于目标码率';
  }
  return null;
}

/// A selected video with its preset-derived target bitrate and skip reason.
class ConversionCandidate {
  const ConversionCandidate({
    required this.video,
    required this.meta,
    required this.bucket,
    required this.targetMbps,
    required this.selected,
    this.skipReason,
  });

  final VideoItem video;
  final VideoMeta meta;
  final BitrateBucket bucket;
  final int targetMbps;
  final bool selected;
  final String? skipReason;
}

/// Builds the initial conversion sheet entries for [videos].
List<ConversionCandidate> buildConversionCandidates({
  required List<VideoItem> videos,
  required List<VideoMeta> metas,
  required Map<BitrateBucket, int> presets,
}) {
  final result = <ConversionCandidate>[];
  for (var i = 0; i < videos.length; i++) {
    final video = videos[i];
    final meta = metas[i];
    final pixels = meta.pixels > 0 ? meta.pixels : video.pixels;
    final bucket = BitrateBucket.forPixels(pixels);
    final targetMbps = presets[bucket] ?? bucket.defaultMbps;
    final reason = conversionSkipReason(
      path: video.path,
      meta: meta,
      targetMbps: targetMbps,
    );
    result.add(
      ConversionCandidate(
        video: video,
        meta: meta,
        bucket: bucket,
        targetMbps: targetMbps,
        selected: reason == null,
        skipReason: reason,
      ),
    );
  }
  return result;
}
