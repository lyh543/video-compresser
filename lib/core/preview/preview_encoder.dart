import '../db/database.dart';
import '../models/video_item.dart';
import '../models/video_meta.dart';
import '../queue/encoder.dart';

/// One temporary clip to encode for a preview.
class PreviewClipJob {
  const PreviewClipJob({
    required this.video,
    required this.meta,
    required this.startMs,
    required this.durationMs,
    required this.targetBitrate,
    required this.outputPath,
  });

  final VideoItem video;
  final VideoMeta meta;
  final int startMs;
  final int durationMs;
  final int targetBitrate;
  final String outputPath;
}

/// Result of one preview clip encode.
class PreviewClipResult {
  const PreviewClipResult({
    required this.success,
    required this.canceled,
    this.error,
  });

  final bool success;
  final bool canceled;
  final String? error;
}

/// Encoder used by the preview page so tests can replace FFmpeg entirely.
abstract class PreviewClipEncoder {
  /// Whether the zero-copy MediaCodec decode path is available.
  Future<bool> probeZeroCopy();

  Future<PreviewClipResult> encode(
    PreviewClipJob job, {
    required bool software,
    required bool zeroCopy,
    required void Function(double progress) onProgress,
    required bool Function() isCancelled,
  });

  /// Cancels the currently running encode, if any.
  Future<void> cancel();
}

/// Real implementation backed by the conversion encoder. It shares the
/// rotation and hardware-remux handling of normal conversions.
class FfmpegPreviewClipEncoder implements PreviewClipEncoder {
  final FfmpegEncoder _encoder = FfmpegEncoder();

  @override
  Future<bool> probeZeroCopy() => _encoder.probeZeroCopy();

  @override
  Future<PreviewClipResult> encode(
    PreviewClipJob job, {
    required bool software,
    required bool zeroCopy,
    required void Function(double progress) onProgress,
    required bool Function() isCancelled,
  }) async {
    final task = ConversionTask(
      id: 'preview-${job.targetBitrate}-${job.startMs}',
      mediaId: job.video.id,
      sourcePath: job.video.path,
      displayName: job.video.title,
      durationMs: job.durationMs,
      sizeBytes: job.video.sizeBytes,
      width: job.video.width > 0 ? job.video.width : job.meta.width,
      height: job.video.height > 0 ? job.video.height : job.meta.height,
      rotation: job.meta.rotation,
      sourceBitrate: job.meta.bitrate,
      sourceCodec: job.meta.codec,
      targetBitrate: job.targetBitrate,
      status: TaskStatus.queued,
      progress: 0,
      sortIndex: 0,
      attempt: 0,
      createdAt: DateTime.now(),
    );

    final result = await _encoder.encode(
      EncodeRequest(
        task: task,
        tmpPath: job.outputPath,
        zeroCopy: zeroCopy,
        software: software,
        trimStartMs: job.startMs,
        trimDurationMs: job.durationMs,
        frameRate: job.meta.frameRate,
        onStatistics: (timeMs, speed) {
          if (job.durationMs <= 0) return;
          // Keep the bar short of 100% until the remux pass and size check
          // both succeed.
          onProgress((timeMs / job.durationMs).clamp(0.0, 0.98));
        },
        onLog: (_) {},
        isCancelled: isCancelled,
      ),
    );

    return PreviewClipResult(
      success: result.success,
      canceled: result.canceled,
      error: result.success || result.canceled ? null : _failureMessage(result),
    );
  }

  String _failureMessage(EncoderResult result) {
    final code = result.returnCode;
    final logs = result.logs;
    final last = logs.isEmpty ? null : logs.last.trim();
    final buffer = StringBuffer('编码失败');
    if (code != null) buffer.write('（返回码 $code）');
    if (last != null && last.isNotEmpty) {
      final detail = last.length > 180 ? '${last.substring(0, 180)}…' : last;
      buffer.write('：$detail');
    }
    return buffer.toString();
  }

  @override
  Future<void> cancel() => _encoder.cancel();
}
