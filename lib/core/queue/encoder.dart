import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';

import '../db/database.dart';

/// Result of one encoder attempt.
class EncoderResult {
  const EncoderResult({
    required this.success,
    required this.canceled,
    this.returnCode,
    this.output,
    this.logs = const [],
  });

  final bool success;
  final bool canceled;
  final int? returnCode;
  final String? output;
  final List<String> logs;
}

/// Everything the gateway needs for one encode attempt.
class EncodeRequest {
  const EncodeRequest({
    required this.task,
    required this.tmpPath,
    required this.zeroCopy,
    required this.software,
    required this.onStatistics,
    required this.onLog,
    required this.isCancelled,
    this.trimStartMs,
    this.trimDurationMs,
    this.frameRate,
  });

  final ConversionTask task;
  final String tmpPath;
  final bool zeroCopy;

  /// Optional clip range for previews. Both values are milliseconds.
  /// Conversion tasks leave them null and encode the whole source.
  final int? trimStartMs;
  final int? trimDurationMs;

  /// Source frame rate. When set the output is encoded at exactly this rate,
  /// so hardware encoders cannot silently drop to a much lower rate.
  final double? frameRate;

  /// Use FFmpeg's software decoder/encoder instead of MediaCodec.
  final bool software;

  /// Called with FFmpeg statistics (time in ms, speed multiplier).
  final void Function(int timeMs, double speed) onStatistics;
  final void Function(String message) onLog;
  final bool Function() isCancelled;
}

/// Abstraction over the encoder so tests can replace FFmpeg/hardware codecs.
abstract class EncoderGateway {
  /// Whether this build/device supports the zero-copy MediaCodec hwaccel path.
  Future<bool> probeZeroCopy();

  Future<EncoderResult> encode(EncodeRequest request);

  /// Cancels the currently running session, if any.
  Future<void> cancel();
}

/// Real implementation backed by ffmpeg-kit: MediaCodec H.265 when hardware
/// codecs are available, otherwise software H.265 through libx265.
class FfmpegEncoder implements EncoderGateway {
  int? _sessionId;

  @override
  Future<bool> probeZeroCopy() async {
    try {
      final session = await FFmpegKit.execute('-hide_banner -hwaccels');
      final output = await session.getOutput() ?? '';
      return output.toLowerCase().contains('mediacodec');
    } catch (_) {
      return false;
    }
  }

  @override
  Future<EncoderResult> encode(EncodeRequest request) async {
    final logs = <String>[];
    final hardware = !request.software;

    // FFmpeg's MediaCodec + MP4/global-header path writes a dummy frame and
    // flushes the codec before encoding real content. On some vendor HEVC
    // encoders that makes later GOP boundaries TRAIL_R frames instead of
    // IRAPs. Encoding to MPEG-TS avoids that path; the final stream-copy pass
    // writes MP4 (and restores the display matrix).
    final encodePath = hardware ? '${request.tmpPath}.ts' : request.tmpPath;

    try {
      if (hardware) {
        await _deleteIfExists(encodePath);
        await _deleteIfExists(request.tmpPath);
      }

      var result = await _runSession(
        buildArguments(
          task: request.task,
          outputPath: encodePath,
          zeroCopy: request.zeroCopy,
          software: request.software,
          trimStartMs: request.trimStartMs,
          trimDurationMs: request.trimDurationMs,
          frameRate: request.frameRate,
        ),
        request,
        logs,
        reportStatistics: true,
      );

      if (!result.success || result.canceled) return result;

      final mainOutputSize = await _lengthOf(encodePath);
      if (mainOutputSize <= 0) {
        return _emptyOutputFailure(result, request, logs);
      }

      if (hardware) {
        if (!request.isCancelled()) {
          // The TS intermediate has no display matrix. Apply it while
          // remuxing to the final MP4, which also adds faststart/hvc1.
          final remuxResult = await _runSession(
            buildRemuxArguments(
              inputPath: encodePath,
              outputPath: request.tmpPath,
              rotation: request.task.rotation,
            ),
            request,
            logs,
            reportStatistics: false,
          );
          if (!remuxResult.success || remuxResult.canceled) {
            await _deleteIfExists(request.tmpPath);
            return remuxResult;
          }
          if (await _lengthOf(request.tmpPath) <= 0) {
            await _deleteIfExists(request.tmpPath);
            return _emptyOutputFailure(remuxResult, request, logs);
          }
          result = remuxResult;
        }
      } else if (!request.isCancelled() &&
          rotationMetadataValue(request.task.rotation) != null) {
        // Preserve the original display rotation. FFmpeg does not reliably
        // carry the display matrix through MediaCodec hardware pipelines, so
        // the frame data is kept unrotated (`-noautorotate`) and the matrix is
        // copied back with a lossless stream-copy pass.
        final rotatedPath = '${request.tmpPath}.rotate.mp4';
        await _deleteIfExists(rotatedPath);
        final rotationResult = await _runSession(
          buildRemuxArguments(
            inputPath: request.tmpPath,
            outputPath: rotatedPath,
            rotation: request.task.rotation,
          ),
          request,
          logs,
          reportStatistics: false,
        );
        if (!rotationResult.success || rotationResult.canceled) {
          await _deleteIfExists(rotatedPath);
          return rotationResult;
        }
        if (await _lengthOf(rotatedPath) <= 0) {
          await _deleteIfExists(rotatedPath);
          return _emptyOutputFailure(rotationResult, request, logs);
        }
        try {
          await _replaceWithRotatedFile(request.tmpPath, rotatedPath);
        } catch (_) {
          await _deleteIfExists(rotatedPath);
          return _emptyOutputFailure(rotationResult, request, logs);
        }
        result = rotationResult;
      }

      final outputSize = await _lengthOf(request.tmpPath);
      return EncoderResult(
        success: !request.isCancelled() && result.success && outputSize > 0,
        canceled: request.isCancelled(),
        returnCode: result.returnCode,
        output: result.output,
        logs: logs,
      );
    } finally {
      if (hardware) await _deleteIfExists(encodePath);
    }
  }

  EncoderResult _emptyOutputFailure(
    EncoderResult result,
    EncodeRequest request,
    List<String> logs,
  ) {
    return EncoderResult(
      success: false,
      canceled: request.isCancelled(),
      returnCode: result.returnCode,
      output: result.output,
      logs: logs,
    );
  }

  Future<EncoderResult> _runSession(
    List<String> arguments,
    EncodeRequest request,
    List<String> logs, {
    required bool reportStatistics,
  }) async {
    final completer = Completer<FFmpegSession>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      arguments,
      (session) {
        if (!completer.isCompleted) completer.complete(session);
      },
      (log) {
        final message = log.getMessage().trim();
        if (message.isNotEmpty) {
          logs.add(message);
          if (logs.length > 60) logs.removeAt(0);
          request.onLog(message);
        }
      },
      (statistics) {
        if (reportStatistics) {
          request.onStatistics(statistics.getTime(), statistics.getSpeed());
        }
      },
    );

    _sessionId = session.getSessionId();
    if (request.isCancelled() && _sessionId != null) {
      await FFmpegKit.cancel(_sessionId);
    }

    final finished = await completer.future;
    _sessionId = null;
    final returnCode = await finished.getReturnCode();
    final output = await finished.getOutput();

    return EncoderResult(
      success: ReturnCode.isSuccess(returnCode),
      canceled: request.isCancelled(),
      returnCode: returnCode?.getValue(),
      output: output,
      logs: logs,
    );
  }

  @override
  Future<void> cancel() async {
    final id = _sessionId;
    if (id != null) {
      await FFmpegKit.cancel(id);
    }
  }

  /// Builds the first FFmpeg pass for a conversion task.
  ///
  /// The MediaCodec path writes MPEG-TS so it does not enter FFmpeg's
  /// MP4/global-header path, which breaks periodic IRAP generation on some
  /// vendor HEVC encoders. The software path can write the final MP4 directly.
  /// Kept static so it can be unit-tested without loading the native library.
  static List<String> buildArguments({
    required ConversionTask task,
    required String outputPath,
    required bool zeroCopy,
    required bool software,
    int? trimStartMs,
    int? trimDurationMs,
    double? frameRate,
  }) {
    final decoder = software || zeroCopy ? null : decoderFor(task.sourceCodec);
    return <String>[
      '-hide_banner',
      '-y',
      if (zeroCopy) ...[
        '-hwaccel',
        'mediacodec',
        '-hwaccel_output_format',
        'mediacodec',
      ],
      if (decoder != null) ...['-c:v', decoder],
      // Keep the encoded frame orientation unchanged. The display matrix is
      // restored by [buildRemuxArguments].
      '-noautorotate',
      if (trimStartMs != null && trimStartMs > 0) ...[
        '-ss',
        _secondsArgument(trimStartMs),
      ],
      '-i',
      task.sourcePath,
      '-map',
      '0:v:0',
      '-map',
      '0:a?',
      if (trimDurationMs != null) ...['-t', _secondsArgument(trimDurationMs)],
      if (frameRate != null && frameRate > 0) ...[
        '-r',
        _frameRateArgument(frameRate),
      ],
      '-map_metadata',
      '0',
      if (software) ...[
        '-c:v',
        'libx265',
        '-preset',
        'ultrafast',
        '-b:v',
        '${task.targetBitrate}',
      ] else ...[
        '-c:v',
        'hevc_mediacodec',
        '-b:v',
        '${task.targetBitrate}',
        '-bitrate_mode',
        'cbr',
      ],
      '-g',
      '60',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-sn',
      '-dn',
      if (software) ...[
        '-movflags',
        '+faststart',
        '-tag:v',
        'hvc1',
      ] else ...[
        '-f',
        'mpegts',
      ],
      outputPath,
    ];
  }

  /// Builds the stream-copy pass that writes the final MP4.
  ///
  /// Used for the hardware MPEG-TS intermediate and for software outputs that
  /// need their display matrix restored. Rotation is an input option for
  /// stream copy; zero means the source has no rotation metadata.
  static List<String> buildRemuxArguments({
    required String inputPath,
    required String outputPath,
    required int rotation,
  }) {
    final displayRotation = rotationMetadataValue(rotation);
    return <String>[
      '-hide_banner',
      '-y',
      if (displayRotation != null) ...['-display_rotation', '$displayRotation'],
      '-i',
      inputPath,
      '-map',
      '0',
      '-c',
      'copy',
      '-map_metadata',
      '0',
      '-movflags',
      '+faststart',
      '-tag:v',
      'hvc1',
      outputPath,
    ];
  }

  static String _secondsArgument(int milliseconds) {
    return (milliseconds / 1000).toStringAsFixed(3);
  }

  static String _frameRateArgument(double frameRate) {
    return frameRate.toStringAsFixed(3);
  }

  /// ffmpeg's `-display_rotation` is counter-clockwise, while Android reports
  /// the clockwise rotation needed for display.
  static int? rotationMetadataValue(int rotation) {
    final normalized = rotation % 360;
    return normalized == 0 ? null : (360 - normalized) % 360;
  }

  /// MediaCodec decoder wrapper for a source track MIME type.
  static String? decoderFor(String? codec) {
    return switch (codec) {
      'video/avc' || 'video/h264' => 'h264_mediacodec',
      'video/hevc' || 'video/h265' => 'hevc_mediacodec',
      'video/av01' => 'av1_mediacodec',
      'video/x-vnd.on2.vp9' => 'vp9_mediacodec',
      'video/mp4v-es' => 'mpeg4_mediacodec',
      _ => null,
    };
  }

  Future<void> _replaceWithRotatedFile(
    String targetPath,
    String rotatedPath,
  ) async {
    final target = File(targetPath);
    final backup = File('$targetPath.rotate-bak');
    if (await backup.exists()) await backup.delete();
    await target.rename(backup.path);
    try {
      await File(rotatedPath).rename(targetPath);
    } catch (_) {
      if (!await target.exists() && await backup.exists()) {
        await backup.rename(targetPath);
      }
      rethrow;
    }
    if (await backup.exists()) await backup.delete();
  }

  Future<int> _lengthOf(String path) async {
    try {
      return await File(path).length();
    } catch (_) {
      return 0;
    }
  }

  Future<void> _deleteIfExists(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
