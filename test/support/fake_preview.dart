import 'dart:io';

import 'package:video_compressor/core/preview/preview_encoder.dart';
import 'package:video_compressor/core/preview/preview_file_store.dart';
import 'package:video_compressor/core/preview/preview_plan.dart';

/// Preview encoder that completes immediately and can fail one chosen call.
class FakePreviewClipEncoder implements PreviewClipEncoder {
  bool zeroCopy = false;
  bool failNext = false;
  int calls = 0;
  final List<PreviewClipJob> jobs = [];
  final List<String> canceled = [];

  @override
  Future<bool> probeZeroCopy() async => zeroCopy;

  @override
  Future<PreviewClipResult> encode(
    PreviewClipJob job, {
    required bool software,
    required bool zeroCopy,
    required void Function(double progress) onProgress,
    required bool Function() isCancelled,
  }) async {
    calls++;
    jobs.add(job);
    onProgress(0.4);
    if (failNext) {
      failNext = false;
      return const PreviewClipResult(
        success: false,
        canceled: false,
        error: '模拟编码失败',
      );
    }
    onProgress(1);
    return const PreviewClipResult(success: true, canceled: false);
  }

  @override
  Future<void> cancel() async {
    canceled.add('cancel');
  }
}

/// Preview file store that never touches the filesystem.
class FakePreviewFileStore extends PreviewFileStore {
  FakePreviewFileStore()
    : super(tempDirectoryProvider: () async => Directory('/fake-preview'));

  int sessions = 0;
  final List<String> deleted = [];
  final Set<String> active = {};

  @override
  Future<Directory> createSession() async {
    sessions++;
    final session = Directory('/fake-preview/session_$sessions');
    active.add(session.path);
    return session;
  }

  @override
  String clipPath(Directory session, PreviewQualityFraction fraction) {
    return '${session.path}/${fraction.name}.mp4';
  }

  @override
  Future<void> deleteSession(Directory? session) async {
    if (session == null) return;
    active.remove(session.path);
    deleted.add(session.path);
  }
}
