/// Metadata extracted from the original media file via MediaExtractor /
/// MediaMetadataRetriever.
class VideoMeta {
  const VideoMeta({
    required this.durationMs,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.bitrate,
    this.frameRate,
    this.codec,
    this.hdr = false,
    this.hasAudio = true,
  });

  final int durationMs;
  final int width;
  final int height;
  final int rotation;
  final int? bitrate;

  /// Frame rate in frames per second, when the container exposes it.
  final double? frameRate;

  /// MIME type of the video track, e.g. `video/avc` or `video/hevc`.
  final String? codec;
  final bool hdr;
  final bool hasAudio;

  int get pixels => width * height;

  bool get isHevc => codec == 'video/hevc' || codec == 'video/h265';

  String get codecLabel {
    switch (codec) {
      case 'video/avc':
        return 'H.264';
      case 'video/hevc':
        return 'H.265';
      case 'video/av01':
        return 'AV1';
      case 'video/x-vnd.on2.vp9':
        return 'VP9';
      case 'video/mp4v-es':
        return 'MPEG-4';
      default:
        return codec == null
            ? '未知'
            : codec!.replaceFirst('video/', '').toUpperCase();
    }
  }

  factory VideoMeta.fromMap(Map<dynamic, dynamic> map) {
    final frameRate = (map['frameRate'] as num?)?.toDouble();
    return VideoMeta(
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      width: (map['width'] as num?)?.toInt() ?? 0,
      height: (map['height'] as num?)?.toInt() ?? 0,
      rotation: (map['rotation'] as num?)?.toInt() ?? 0,
      bitrate: ((map['bitrate'] as num?)?.toInt() ?? 0) > 0
          ? (map['bitrate'] as num).toInt()
          : null,
      frameRate: frameRate != null && frameRate > 0 ? frameRate : null,
      codec: map['codec'] as String?,
      hdr: map['hdr'] as bool? ?? false,
      hasAudio: map['hasAudio'] as bool? ?? true,
    );
  }
}
