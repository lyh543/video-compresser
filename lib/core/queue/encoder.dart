import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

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
  });

  final ConversionTask task;
  final String tmpPath;
  final bool zeroCopy;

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
/// codecs are available, otherwise 8-bit H.264 through libx264.
///
/// Some vendor HEVC encoders emit periodic I frames without marking them as
/// IRAP (IDR/CRA) while still flagging them as keyframes in the container.
/// ExoPlayer then seeks to those frames, audio keeps playing and video stalls.
/// [FfmpegEncoder] validates the actual bitstream and falls back to hardware
/// H.264 (and finally software H.264) when that happens.
class FfmpegEncoder implements EncoderGateway {
  int? _sessionId;
  bool? _hardwareHevcSeekable;
  bool? _hardwareAvcSeekable;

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
    var result = await _encodeMain(request, logs);
    if (!result.success || result.canceled) return result;
    if (request.isCancelled()) {
      return EncoderResult(
        success: false,
        canceled: true,
        returnCode: result.returnCode,
        output: result.output,
        logs: logs,
      );
    }

    final mainOutputSize = await _lengthOf(request.tmpPath);
    if (mainOutputSize <= 0) {
      return EncoderResult(
        success: false,
        canceled: request.isCancelled(),
        returnCode: result.returnCode,
        output: result.output,
        logs: logs,
      );
    }

    // Preserve the original display rotation. FFmpeg does not reliably carry
    // the display matrix through MediaCodec hardware pipelines, so the frame
    // data is kept unrotated (`-noautorotate`) and the matrix is copied back
    // with a lossless stream-copy pass.
    if (!request.isCancelled() &&
        rotationMetadataValue(request.task.rotation) != null) {
      final rotatedPath = '${request.tmpPath}.rotate.mp4';
      await _deleteIfExists(rotatedPath);
      final rotationResult = await _runSession(
        buildRotationArguments(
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
        return EncoderResult(
          success: false,
          canceled: request.isCancelled(),
          returnCode: rotationResult.returnCode,
          output: rotationResult.output,
          logs: logs,
        );
      }
      try {
        await _replaceWithRotatedFile(request.tmpPath, rotatedPath);
      } catch (_) {
        await _deleteIfExists(rotatedPath);
        return EncoderResult(
          success: false,
          canceled: request.isCancelled(),
          returnCode: rotationResult.returnCode,
          output: rotationResult.output,
          logs: logs,
        );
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
  }

  Future<EncoderResult> _encodeMain(
    EncodeRequest request,
    List<String> logs,
  ) async {
    if (request.software) {
      return _runEncodeAttempt(
        request,
        logs,
        software: true,
        hardwareH264: false,
      );
    }

    if (_hardwareHevcSeekable != false) {
      final hevcResult = await _runEncodeAttempt(
        request,
        logs,
        software: false,
        hardwareH264: false,
      );
      if (!hevcResult.success || hevcResult.canceled) return hevcResult;
      if (!request.isCancelled() &&
          await _hasValidKeyframes(request, logs, hevc: true)) {
        _hardwareHevcSeekable = true;
        return hevcResult;
      }
      if (request.isCancelled()) return hevcResult;
      _hardwareHevcSeekable = false;
      logs.add('硬件 HEVC 编码器未生成可随机访问的 IDR/CRA 关键帧，改用 H.264');
    }

    if (_hardwareAvcSeekable != false) {
      final avcResult = await _runEncodeAttempt(
        request,
        logs,
        software: false,
        hardwareH264: true,
      );
      if (avcResult.canceled) return avcResult;
      if (avcResult.success) {
        if (!request.isCancelled() &&
            await _hasValidKeyframes(request, logs, hevc: false)) {
          _hardwareAvcSeekable = true;
          return avcResult;
        }
        if (request.isCancelled()) return avcResult;
        _hardwareAvcSeekable = false;
        logs.add('硬件 H.264 编码器未生成有效 IDR 关键帧，改用软件编码');
      }
    }

    return _runEncodeAttempt(
      request,
      logs,
      software: true,
      hardwareH264: false,
    );
  }

  Future<EncoderResult> _runEncodeAttempt(
    EncodeRequest request,
    List<String> logs, {
    required bool software,
    required bool hardwareH264,
  }) async {
    await _deleteIfExists(request.tmpPath);
    final result = await _runSession(
      buildArguments(
        task: request.task,
        tmpPath: request.tmpPath,
        zeroCopy: request.zeroCopy,
        software: software,
        hardwareH264: hardwareH264,
      ),
      request,
      logs,
      reportStatistics: true,
    );
    if (!result.success || result.canceled) return result;
    final outputSize = await _lengthOf(request.tmpPath);
    if (outputSize <= 0) {
      return EncoderResult(
        success: false,
        canceled: request.isCancelled(),
        returnCode: result.returnCode,
        output: result.output,
        logs: logs,
      );
    }
    return result;
  }

  Future<bool> _hasValidKeyframes(
    EncodeRequest request,
    List<String> logs, {
    required bool hevc,
  }) async {
    final durationMs = request.task.durationMs;
    if (durationMs > 0 && durationMs < 1500) return true;
    final probePath =
        '${request.tmpPath}.keyframe_probe.${hevc ? 'hevc' : 'h264'}';
    await _deleteIfExists(probePath);
    try {
      final result = await _runSession(
        buildKeyframeProbeArguments(
          inputPath: request.tmpPath,
          outputPath: probePath,
          hevc: hevc,
          durationMs: durationMs,
        ),
        request,
        logs,
        reportStatistics: false,
      );
      if (result.canceled) return false;
      if (!result.success) {
        logs.add('关键帧探测失败，跳过校验');
        return true;
      }
      final bytes = await File(probePath).readAsBytes();
      final count = countRandomAccessNals(bytes, hevc: hevc);
      final required = durationMs <= 0 || durationMs >= 1500 ? 2 : 1;
      return count >= required;
    } catch (_) {
      logs.add('关键帧探测异常，跳过校验');
      return true;
    } finally {
      await _deleteIfExists(probePath);
    }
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

  /// Builds the FFmpeg argument list for a conversion task.
  ///
  /// Kept static so it can be unit-tested without loading the native library.
  static List<String> buildArguments({
    required ConversionTask task,
    required String tmpPath,
    required bool zeroCopy,
    required bool software,
    bool hardwareH264 = false,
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
      // restored after encoding by [buildRotationArguments].
      '-noautorotate',
      '-i',
      task.sourcePath,
      '-map',
      '0:v:0',
      '-map',
      '0:a?',
      '-map_metadata',
      '0',
      if (software) ...[
        // The bundled libx265 is a 10-bit-only build. Its Main 10 output is
        // rejected by most Android hardware decoders, so the software
        // fallback uses 8-bit H.264 for broad playback/seek compatibility.
        '-c:v',
        'libx264',
        '-preset',
        'ultrafast',
        '-b:v',
        '${task.targetBitrate}',
        '-pix_fmt',
        'yuv420p',
      ] else if (hardwareH264) ...[
        '-c:v',
        'h264_mediacodec',
        '-b:v',
        '${task.targetBitrate}',
        '-bitrate_mode',
        'cbr',
      ] else ...[
        '-c:v',
        'hevc_mediacodec',
        // Pin the profile instead of relying on the encoder default, which
        // is device-specific and may select Main 10 (hard to seek on some
        // decoders). Main is 8-bit and the most compatible HEVC profile.
        '-profile:v',
        'main',
        '-b:v',
        '${task.targetBitrate}',
        '-bitrate_mode',
        'cbr',
        '-tag:v',
        'hvc1',
      ],
      // A 1-second GOP keeps keyframes close so seeks resolve quickly.
      // FFmpeg's MediaCodec encoder converts this frame count to seconds
      // using the input frame rate.
      '-g',
      '30',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-sn',
      '-dn',
      '-movflags',
      '+faststart',
      tmpPath,
    ];
  }

  /// Builds the command that extracts the first few seconds of video so the
  /// encoder can verify that real random-access frames exist in the bitstream.
  ///
  /// Container keyframe flags are not trusted: some hardware encoders mark
  /// ordinary I frames as sync samples even though only the first frame is an
  /// actual IDR/CRA frame.
  static List<String> buildKeyframeProbeArguments({
    required String inputPath,
    required String outputPath,
    required bool hevc,
    required int durationMs,
  }) {
    final probeMs = durationMs <= 0 ? 5000 : math.min(durationMs, 5000);
    return <String>[
      '-hide_banner',
      '-loglevel',
      'error',
      '-y',
      '-i',
      inputPath,
      '-t',
      (probeMs / 1000).toStringAsFixed(3),
      '-map',
      '0:v:0',
      '-an',
      '-c',
      'copy',
      '-bsf:v',
      hevc ? 'hevc_mp4toannexb' : 'h264_mp4toannexb',
      '-f',
      hevc ? 'hevc' : 'h264',
      outputPath,
    ];
  }

  /// Counts HEVC IRAP (IDR/CRA) NAL units or H.264 IDR NAL units in an
  /// Annex-B elementary stream.
  static int countRandomAccessNals(List<int> bytes, {required bool hevc}) {
    var count = 0;
    var i = 0;
    while (i + 4 <= bytes.length) {
      if (bytes[i] != 0 || bytes[i + 1] != 0) {
        i++;
        continue;
      }
      var headerIndex = -1;
      if (bytes[i + 2] == 1) {
        headerIndex = i + 3;
      } else if (bytes[i + 2] == 0 && bytes[i + 3] == 1) {
        headerIndex = i + 4;
      }
      if (headerIndex < 0) {
        i++;
        continue;
      }
      if (headerIndex >= bytes.length) break;
      final header = bytes[headerIndex];
      final type = hevc ? (header >> 1) & 0x3f : header & 0x1f;
      if (hevc ? (type >= 16 && type <= 21) : type == 5) count++;
      i = headerIndex + 1;
    }
    return count;
  }

  /// Builds the stream-copy pass that restores the display rotation metadata.
  static List<String> buildRotationArguments({
    required String inputPath,
    required String outputPath,
    required int rotation,
  }) {
    final displayRotation = rotationMetadataValue(rotation);
    if (displayRotation == null) {
      throw ArgumentError.value(rotation, 'rotation', 'must not be zero');
    }
    return <String>[
      '-hide_banner',
      '-y',
      '-display_rotation',
      '$displayRotation',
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
      outputPath,
    ];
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
