import 'dart:async';
import 'dart:io';

import 'package:video_compressor/core/queue/encoder.dart';

/// A GPU/FFmpeg-free encoder used by engine and UI tests.
class FakeEncoder implements EncoderGateway {
  FakeEncoder({
    this.zeroCopySupported = true,
    this.failZeroCopy = false,
    this.failAll = false,
    this.delay = Duration.zero,
    this.onEncode,
    this.outputBytes = const [9, 9, 9, 9],
  });

  bool zeroCopySupported;
  bool failZeroCopy;
  bool failAll;
  Duration delay;
  Future<void> Function(EncodeRequest request)? onEncode;
  List<int> outputBytes;

  final List<EncodeRequest> requests = [];
  int cancelCalls = 0;

  /// When set, [cancel] completes it so a blocked fake encode can finish.
  Completer<void>? heldCompleter;

  @override
  Future<bool> probeZeroCopy() async => zeroCopySupported;

  @override
  Future<void> cancel() async {
    cancelCalls++;
    final held = heldCompleter;
    if (held != null && !held.isCompleted) held.complete();
  }

  @override
  Future<EncoderResult> encode(EncodeRequest request) async {
    requests.add(request);
    final hook = onEncode;
    if (hook != null) await hook(request);
    if (delay > Duration.zero) await Future<void>.delayed(delay);

    if (request.isCancelled()) {
      return const EncoderResult(
        success: false,
        canceled: true,
        returnCode: 255,
      );
    }
    if (failAll) {
      return const EncoderResult(
        success: false,
        canceled: false,
        returnCode: 1,
        output: 'mock encode failure',
        logs: ['mock encode failure'],
      );
    }
    if (failZeroCopy && request.zeroCopy) {
      return const EncoderResult(
        success: false,
        canceled: false,
        returnCode: 1,
        output: 'zero copy failure',
        logs: ['zero copy failure'],
      );
    }

    await File(request.tmpPath).writeAsBytes(outputBytes, flush: true);
    return const EncoderResult(success: true, canceled: false, returnCode: 0);
  }
}
