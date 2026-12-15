import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';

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
    required this.onStatistics,
    required this.onLog,
    required this.isCancelled,
  });

  final ConversionTask task;
  final String tmpPath;
  final bool zeroCopy;

  /// Called with FFmpeg statistics (time in ms, speed multiplier).
  final void Function(int timeMs, double speed) onStatistics;
  final void Function(String message) onLog;
  final bool Function() isCancelled;
}

/// Abstraction over the hardware encoder so tests can replace FFmpeg/GPU.
abstract class EncoderGateway {
  /// Whether this build/device supports the zero-copy MediaCodec hwaccel path.
  Future<bool> probeZeroCopy();

  Future<EncoderResult> encode(EncodeRequest request);

  /// Cancels the currently running session, if any.
  Future<void> cancel();
}

/// Real implementation backed by ffmpeg-kit (MediaCodec H.265, CBR).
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
    final arguments = buildArguments(
      task: request.task,
      tmpPath: request.tmpPath,
      zeroCopy: request.zeroCopy,
    );
    final logs = <String>[];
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
        request.onStatistics(statistics.getTime(), statistics.getSpeed());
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

    var outputSize = 0;
    try {
      outputSize = await File(request.tmpPath).length();
    } catch (_) {
      outputSize = 0;
    }

    return EncoderResult(
      success: ReturnCode.isSuccess(returnCode) && outputSize > 0,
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
  }) {
    final decoder = zeroCopy ? null : decoderFor(task.sourceCodec);
    return <String>[
      '-hide_banner',
      '-y',
      if (zeroCopy) ...[
        '-hwaccel',
        'mediacodec',
        '-hwaccel_output_format',
        'mediacodec',
        '-noautorotate',
      ],
      if (!zeroCopy && decoder != null) ...['-c:v', decoder],
      '-i',
      task.sourcePath,
      '-map',
      '0:v:0',
      '-map',
      '0:a?',
      '-map_metadata',
      '0',
      '-c:v',
      'hevc_mediacodec',
      '-b:v',
      '${task.targetBitrate}',
      '-bitrate_mode',
      'cbr',
      '-g',
      '60',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-sn',
      '-dn',
      '-movflags',
      '+faststart',
      '-tag:v',
      'hvc1',
      tmpPath,
    ];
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
}
