import 'dart:math' as math;

import '../models/video_item.dart';
import '../models/video_meta.dart';

/// Default length of the preview clip in seconds.
const int kPreviewDefaultClipSeconds = 5;

/// Shortest selectable clip.
const int kPreviewMinClipSeconds = 1;

/// Longest selectable clip. Three clips are encoded for every preview, so a
/// long segment would make generation noticeably slow.
const int kPreviewMaxClipSeconds = 30;

/// Lower bound for the generated video bitrate, to keep every FFmpeg target
/// positive for very low-bitrate sources.
const int kPreviewMinBitrate = 10000;

/// The three preview rates, in the order shown in the comparison grid.
enum PreviewQualityFraction {
  quarter(label: '1/4', fraction: 0.25),
  half(label: '1/2', fraction: 0.5),
  threeQuarters(label: '3/4', fraction: 0.75);

  const PreviewQualityFraction({required this.label, required this.fraction});

  final String label;
  final double fraction;
}

/// One generated preview target.
class PreviewRate {
  const PreviewRate({required this.fraction, required this.bitrate});

  final PreviewQualityFraction fraction;

  /// Target video bitrate in bits per second.
  final int bitrate;

  String get label => fraction.label;
}

/// A segment of the source video, in whole seconds.
class PreviewSegment {
  const PreviewSegment({
    required this.startSeconds,
    required this.lengthSeconds,
  });

  final int startSeconds;
  final int lengthSeconds;

  int get startMs => startSeconds * 1000;
  int get lengthMs => lengthSeconds * 1000;
  int get endSeconds => startSeconds + lengthSeconds;
  int get endMs => endSeconds * 1000;

  @override
  bool operator ==(Object other) {
    return other is PreviewSegment &&
        other.startSeconds == startSeconds &&
        other.lengthSeconds == lengthSeconds;
  }

  @override
  int get hashCode => Object.hash(startSeconds, lengthSeconds);
}

/// Source bitrate in bits per second, using the same notion as the rest of
/// the app: metadata first, then the file-size estimate.
int? previewSourceBitrate({required VideoItem video, required VideoMeta meta}) {
  final bitrate = meta.bitrate;
  if (bitrate != null && bitrate > 0) return bitrate;
  final estimated = video.estimatedBitrate;
  if (estimated != null && estimated > 0) return estimated;
  return null;
}

/// Builds the three preview rates from the source bitrate.
List<PreviewRate> buildPreviewRates(int sourceBitrate) {
  return [
    for (final fraction in PreviewQualityFraction.values)
      PreviewRate(
        fraction: fraction,
        bitrate: math.max(
          kPreviewMinBitrate,
          (sourceBitrate * fraction.fraction).round(),
        ),
      ),
  ];
}

/// Usable whole-second duration of the source video.
int previewDurationSeconds({
  required VideoItem video,
  required VideoMeta meta,
}) {
  final durationMs = meta.durationMs > 0 ? meta.durationMs : video.durationMs;
  return durationMs <= 0 ? 0 : durationMs ~/ 1000;
}

/// Display aspect ratio of the source, accounting for its rotation metadata.
double previewDisplayAspectRatio({
  required VideoItem video,
  required VideoMeta meta,
}) {
  var width = meta.width > 0 ? meta.width : video.width;
  var height = meta.height > 0 ? meta.height : video.height;
  final rotation = meta.rotation % 360;
  if (rotation == 90 || rotation == 270) {
    final swapped = width;
    width = height;
    height = swapped;
  }
  if (width <= 0 || height <= 0) return 16 / 9;
  return width / height;
}

/// Whether the video should be presented in landscape orientation.
bool previewIsLandscape({required VideoItem video, required VideoMeta meta}) {
  return previewDisplayAspectRatio(video: video, meta: meta) > 1.0;
}

/// Moves the start handle while keeping the end of the clip fixed.
PreviewSegment resizePreviewSegmentStart({
  required PreviewSegment segment,
  required int startSeconds,
  required int durationSeconds,
}) {
  if (durationSeconds < kPreviewMinClipSeconds) {
    return PreviewSegment(
      startSeconds: 0,
      lengthSeconds: math.max(0, durationSeconds),
    );
  }
  final maxLength = math.min(kPreviewMaxClipSeconds, durationSeconds);
  final end = segment.endSeconds;
  final minStart = math.max(0, end - maxLength);
  final maxStart = end - kPreviewMinClipSeconds;
  final start = startSeconds.clamp(minStart, maxStart).toInt();
  return PreviewSegment(startSeconds: start, lengthSeconds: end - start);
}

/// Moves the end handle while keeping the start of the clip fixed.
PreviewSegment resizePreviewSegmentEnd({
  required PreviewSegment segment,
  required int endSeconds,
  required int durationSeconds,
}) {
  if (durationSeconds < kPreviewMinClipSeconds) {
    return PreviewSegment(
      startSeconds: 0,
      lengthSeconds: math.max(0, durationSeconds),
    );
  }
  final maxLength = math.min(kPreviewMaxClipSeconds, durationSeconds);
  final minEnd = segment.startSeconds + kPreviewMinClipSeconds;
  final maxEnd = math.min(durationSeconds, segment.startSeconds + maxLength);
  final end = endSeconds.clamp(minEnd, maxEnd).toInt();
  return PreviewSegment(
    startSeconds: segment.startSeconds,
    lengthSeconds: end - segment.startSeconds,
  );
}

/// Drags the whole selected range without changing its length.
PreviewSegment movePreviewSegment({
  required PreviewSegment segment,
  required int deltaSeconds,
  required int durationSeconds,
}) {
  if (durationSeconds < kPreviewMinClipSeconds) {
    return PreviewSegment(
      startSeconds: 0,
      lengthSeconds: math.max(0, durationSeconds),
    );
  }
  final maxLength = math.min(kPreviewMaxClipSeconds, durationSeconds);
  final length = segment.lengthSeconds
      .clamp(kPreviewMinClipSeconds, maxLength)
      .toInt();
  final start = (segment.startSeconds + deltaSeconds)
      .clamp(0, math.max(0, durationSeconds - length))
      .toInt();
  return PreviewSegment(startSeconds: start, lengthSeconds: length);
}

/// Initial clip: the first 5 seconds, or the whole video when it is shorter.
/// Returns null when the video is too short to make a 1 second clip.
PreviewSegment? initialPreviewSegment(int durationSeconds) {
  if (durationSeconds < kPreviewMinClipSeconds) return null;
  final maxLength = math.min(kPreviewMaxClipSeconds, durationSeconds);
  return PreviewSegment(
    startSeconds: 0,
    lengthSeconds: math.min(kPreviewDefaultClipSeconds, maxLength),
  );
}

/// Keeps a segment inside the video and inside the 1–30 second bounds.
PreviewSegment clampPreviewSegment({
  required int startSeconds,
  required int lengthSeconds,
  required int durationSeconds,
}) {
  if (durationSeconds < kPreviewMinClipSeconds) {
    return PreviewSegment(
      startSeconds: 0,
      lengthSeconds: math.max(0, durationSeconds),
    );
  }
  final maxLength = math.min(kPreviewMaxClipSeconds, durationSeconds);
  final length = lengthSeconds.clamp(kPreviewMinClipSeconds, maxLength).toInt();
  final maxStart = math.max(0, durationSeconds - length);
  final start = startSeconds.clamp(0, maxStart).toInt();
  return PreviewSegment(startSeconds: start, lengthSeconds: length);
}
