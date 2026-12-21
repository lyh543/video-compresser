import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/models/video_meta.dart';
import 'package:video_compressor/core/queue/queue_engine.dart';
import 'package:video_compressor/core/platform/native_bridge.dart';

/// Uses the real FFmpegKit codecs, but stubs out Android services and media
/// store bookkeeping so the test can keep every file inside a temp directory.
class _CodecTestBridge extends NativeBridge {
  @override
  Future<void> startConversionService({
    required String title,
    required String text,
    required int progress,
  }) async {}

  @override
  Future<void> updateConversionService({
    required String title,
    required String text,
    required int progress,
  }) async {}

  @override
  Future<void> stopConversionService() async {}

  @override
  Future<void> refreshMedia(String path) async {}

  @override
  Future<Uint8List?> extractThumbnail(String path, {int width = 480}) async {
    return null;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real codec conversion preserves rotation in sequential tasks', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final temp = await getTemporaryDirectory();
      final work = await Directory(
        p.join(
          temp.path,
          'vc_codec_flow_${DateTime.now().microsecondsSinceEpoch}',
        ),
      ).create(recursive: true);
      final bridge = _CodecTestBridge();
      final db = AppDatabase.forTesting(NativeDatabase.memory());

      try {
        final normalPath = await _generateSource(
          work,
          name: 'normal',
          rotation: 0,
        );
        final rotatedPath = await _generateSource(
          work,
          name: 'rotated',
          rotation: 90,
        );

        final normalMeta = await bridge.videoMetadata(normalPath);
        final rotatedMeta = await bridge.videoMetadata(rotatedPath);
        expect(rotatedMeta.rotation, isNot(0));
        expect(normalMeta.rotation, 0);

        final directories = QueueDirectories(
          tmp: await Directory(p.join(work.path, 'tmp')).create(),
          trash: await Directory(p.join(work.path, 'trash')).create(),
          thumbs: await Directory(p.join(work.path, 'thumbs')).create(),
        );
        final engine = QueueEngine(
          db: db,
          bridge: bridge,
          directories: directories,
        );
        await engine.init();

        await engine.enqueue([
          EnqueueRequest(
            video: _item('normal', normalPath, normalMeta),
            meta: normalMeta,
            targetBitrate: 300000,
          ),
          EnqueueRequest(
            video: _item('rotated', rotatedPath, rotatedMeta),
            meta: rotatedMeta,
            targetBitrate: 300000,
          ),
        ]);
        await engine.waitForIdle(timeout: const Duration(seconds: 120));

        final tasks = await db.select(db.conversionTasks).get();
        expect(tasks, hasLength(2));
        for (final task in tasks) {
          expect(
            task.status,
            TaskStatus.completed,
            reason: '${task.displayName}: ${task.errorMessage ?? task.status}',
          );
        }

        final normalOutput = await bridge.videoMetadata(normalPath);
        expect(normalOutput.codec, 'video/hevc');
        expect(normalOutput.rotation, normalMeta.rotation);
        expect(normalOutput.width, normalMeta.width);
        expect(normalOutput.height, normalMeta.height);

        final rotatedOutput = await bridge.videoMetadata(rotatedPath);
        expect(rotatedOutput.codec, 'video/hevc');
        expect(rotatedOutput.rotation, rotatedMeta.rotation);
        expect(rotatedOutput.width, rotatedMeta.width);
        expect(rotatedOutput.height, rotatedMeta.height);

        // A 91-frame source at 30 fps leaves margin beyond the 2-second GOP
        // boundary. FFmpeg's MP4/global-header hardware path used to mark
        // those samples as keyframes while still writing them as TRAIL_R NAL
        // units.
        for (final (name, path) in [
          ('normal', normalPath),
          ('rotated', rotatedPath),
        ]) {
          final nals = await _extractHevc(work, path, name);
          expect(
            _countIrapNals(nals),
            greaterThanOrEqualTo(2),
            reason: '$name output has no periodic IRAP frame',
          );
        }
      } finally {
        await db.close();
        if (await work.exists()) await work.delete(recursive: true);
      }
    });
  });
}

VideoItem _item(String id, String path, VideoMeta meta) {
  return VideoItem(
    id: id,
    path: path,
    title: '$id.mp4',
    durationMs: meta.durationMs,
    width: meta.width,
    height: meta.height,
    sizeBytes: File(path).lengthSync(),
  );
}

Future<String> _generateSource(
  Directory work, {
  required String name,
  required int rotation,
}) async {
  const width = 160;
  const height = 96;
  const fps = 30;
  const frames = 91;

  final rawPath = p.join(work.path, '$name.yuv');
  final basePath = p.join(work.path, '${name}_base.mp4');
  final sourcePath = p.join(work.path, '$name.mp4');

  final ySize = width * height;
  final uvSize = (width ~/ 2) * (height ~/ 2);
  final frameSize = ySize + uvSize * 2;
  final bytes = Uint8List(frameSize * frames);
  for (var frame = 0; frame < frames; frame++) {
    final base = frame * frameSize;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        bytes[base + y * width + x] = (x + y + frame * 5) & 0xff;
      }
    }
    final uvStart = base + ySize;
    for (var i = 0; i < uvSize; i++) {
      bytes[uvStart + i] = 128 + ((i + frame * 3) % 32);
      bytes[uvStart + uvSize + i] = 128 - ((i + frame * 2) % 32);
    }
  }
  await File(rawPath).writeAsBytes(bytes, flush: true);

  await _runFfmpeg([
    '-hide_banner',
    '-y',
    '-f',
    'rawvideo',
    '-pix_fmt',
    'yuv420p',
    '-s',
    '${width}x$height',
    '-r',
    '$fps',
    '-i',
    rawPath,
    '-frames:v',
    '$frames',
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-b:v',
    '600k',
    '-pix_fmt',
    'yuv420p',
    '-movflags',
    '+faststart',
    basePath,
  ], 'generate $name');

  if (rotation == 0) {
    await File(basePath).rename(sourcePath);
    return sourcePath;
  }

  await _runFfmpeg([
    '-hide_banner',
    '-y',
    '-display_rotation',
    '$rotation',
    '-i',
    basePath,
    '-map',
    '0',
    '-c',
    'copy',
    '-movflags',
    '+faststart',
    sourcePath,
  ], 'rotate $name');
  return sourcePath;
}

Future<Uint8List> _extractHevc(
  Directory work,
  String videoPath,
  String name,
) async {
  final rawPath = p.join(work.path, '${name}_output.hevc');
  await _runFfmpeg([
    '-hide_banner',
    '-y',
    '-i',
    videoPath,
    '-map',
    '0:v:0',
    '-c',
    'copy',
    '-f',
    'hevc',
    rawPath,
  ], 'extract $name HEVC');
  return File(rawPath).readAsBytes();
}

int _countIrapNals(Uint8List bytes) {
  var count = 0;
  for (var i = 0; i + 3 < bytes.length; i++) {
    if (bytes[i] != 0 || bytes[i + 1] != 0 || bytes[i + 2] != 1) continue;
    final header = i + 3;
    final type = (bytes[header] >> 1) & 0x3f;
    if (type >= 16 && type <= 23) count++;
    i = header;
  }
  return count;
}

Future<void> _runFfmpeg(List<String> arguments, String label) async {
  final completer = Completer<FFmpegSession>();
  final logs = <String>[];
  final session = await FFmpegKit.executeWithArgumentsAsync(
    arguments,
    (session) {
      if (!completer.isCompleted) completer.complete(session);
    },
    (log) {
      final message = log.getMessage().trim();
      if (message.isNotEmpty) {
        logs.add(message);
        if (logs.length > 40) logs.removeAt(0);
      }
    },
    (_) {},
  );
  final FFmpegSession finished;
  try {
    finished = await completer.future.timeout(const Duration(seconds: 120));
  } on TimeoutException {
    await FFmpegKit.cancel(session.getSessionId());
    throw StateError('$label timed out');
  }
  final returnCode = await finished.getReturnCode();
  if (!ReturnCode.isSuccess(returnCode)) {
    throw StateError(
      '$label failed (${returnCode?.getValue()}): ${logs.join(' | ')}',
    );
  }
}
