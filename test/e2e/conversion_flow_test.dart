import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_codec_support.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/models/video_meta.dart';
import 'package:video_compressor/core/queue/queue_engine.dart';
import 'package:video_compressor/core/settings/settings_repository.dart';
import 'package:video_compressor/core/trash/trash_service.dart';

import '../support/fake_bridge.dart';
import '../support/fake_encoder.dart';

void main() {
  late AppDatabase db;
  late Directory dir;
  late Directory tmpDir;
  late Directory trashDir;
  late Directory thumbDir;
  late FakeNativeBridge bridge;
  late FakeEncoder encoder;
  late QueueEngine engine;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('vc_engine_test');
    tmpDir = Directory(p.join(dir.path, 'conversion_tmp'));
    trashDir = Directory(p.join(dir.path, 'trash'));
    thumbDir = Directory(p.join(dir.path, 'trash_thumbs'));
    bridge = FakeNativeBridge();
    encoder = FakeEncoder();
    engine = QueueEngine(
      db: db,
      bridge: bridge,
      encoder: encoder,
      directories: QueueDirectories(
        tmp: tmpDir,
        trash: trashDir,
        thumbs: thumbDir,
      ),
    );
    await engine.init();
  });

  tearDown(() async {
    await db.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<EnqueueRequest> makeRequest(String name) async {
    final path = p.join(dir.path, '$name.mp4');
    await File(path).writeAsBytes([1, 1, 1]);
    return EnqueueRequest(
      video: VideoItem(
        id: name,
        path: path,
        title: '$name.mp4',
        durationMs: 10000,
        width: 1920,
        height: 1080,
        sizeBytes: 3,
      ),
      meta: const VideoMeta(
        durationMs: 10000,
        width: 1920,
        height: 1080,
        bitrate: 12000000,
        codec: 'video/avc',
      ),
      targetBitrate: 3000000,
    );
  }

  Future<ConversionTask> seedTask(
    String name, {
    String status = TaskStatus.queued,
    String? tempPath,
    String? sourcePath,
    int attempt = 0,
    int sortIndex = 1,
  }) async {
    final id = 'task-$name';
    final path = sourcePath ?? p.join(dir.path, '$name.mp4');
    if (!File(path).existsSync()) File(path).writeAsBytesSync([1, 1, 1]);
    await db.insertTask(
      ConversionTasksCompanion.insert(
        id: id,
        sourcePath: path,
        displayName: '$name.mp4',
        durationMs: 10000,
        sizeBytes: 3,
        width: 1920,
        height: 1080,
        targetBitrate: 3000000,
        status: status,
        tempPath: Value(tempPath),
        sortIndex: sortIndex,
        attempt: Value(attempt),
        sourceBitrate: const Value(12000000),
        sourceCodec: const Value('video/avc'),
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    return (await db.taskById(id))!;
  }

  Future<void> waitFor(
    Future<bool> Function() condition, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('condition was not met within $timeout');
  }

  test('enqueue -> encode -> commit -> trash row', () async {
    final request = await makeRequest('success');
    await engine.enqueue([request]);
    await engine.waitForIdle();

    final tasks = await db.select(db.conversionTasks).get();
    expect(tasks, hasLength(1));
    expect(tasks.single.status, TaskStatus.completed);
    expect(tasks.single.progress, 1);

    expect(File(request.video.path).readAsBytesSync(), [9, 9, 9, 9]);
    final trash = await db.allTrashItems();
    expect(trash, hasLength(1));
    expect(trash.single.originalPath, request.video.path);
    expect(File(trash.single.trashPath).readAsBytesSync(), [1, 1, 1]);
    expect(bridge.refreshed, contains(request.video.path));
    expect(bridge.started, isNotEmpty);
    expect(bridge.stopped, isNotEmpty);
    expect(encoder.requests, hasLength(1));
  });

  test('source frame rate is forwarded to the encoder', () async {
    bridge.metadata = const VideoMeta(
      durationMs: 10000,
      width: 1920,
      height: 1080,
      bitrate: 12000000,
      frameRate: 29.97,
      codec: 'video/avc',
    );
    final request = await makeRequest('frame-rate');
    await engine.enqueue([request]);
    await engine.waitForIdle();

    expect(encoder.requests, hasLength(1));
    expect(encoder.requests.single.frameRate, closeTo(29.97, 0.001));
  });

  test(
    'software path is used when hardware HEVC codecs are unavailable',
    () async {
      bridge.codecSupport = VideoCodecSupport.softwareOnly;
      await engine.init();

      final request = await makeRequest('software');
      await engine.enqueue([request]);
      await engine.waitForIdle();

      expect(encoder.requests, hasLength(1));
      expect(encoder.requests.single.software, isTrue);
      expect(encoder.requests.single.zeroCopy, isFalse);
      final task = (await db.select(db.conversionTasks).get()).single;
      expect(task.status, TaskStatus.completed);
      expect(File(request.video.path).readAsBytesSync(), [9, 9, 9, 9]);
    },
  );

  test('progress and speed are persisted while encoding', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    encoder.onEncode = (request) async {
      request.onStatistics(5000, 1.5);
      started.complete();
      await release.future;
    };

    await engine.enqueue([await makeRequest('progress')]);
    await started.future;
    await waitFor(() async {
      final task = (await db.select(db.conversionTasks).get()).single;
      return task.progress > 0.4;
    });

    var task = (await db.select(db.conversionTasks).get()).single;
    expect(task.status, TaskStatus.running);
    expect(task.progress, closeTo(0.5, 0.02));
    expect(task.speed, 1.5);

    await waitFor(() async => bridge.updates.isNotEmpty);
    final update = bridge.updates.last;
    expect(update['title'], '正在转换 50% · 速度 1.5x');
    expect(update['text'], contains('剩余 3 秒'));
    expect(update['text'], contains('队列 1 个'));

    release.complete();
    await engine.waitForIdle();
    task = (await db.select(db.conversionTasks).get()).single;
    expect(task.status, TaskStatus.completed);
  });

  test('retries without zero-copy when the hwaccel pipeline fails', () async {
    encoder.failZeroCopy = true;
    await engine.enqueue([await makeRequest('fallback')]);
    await engine.waitForIdle();

    expect(encoder.requests, hasLength(2));
    expect(encoder.requests.first.zeroCopy, isTrue);
    expect(encoder.requests.last.zeroCopy, isFalse);
    final task = (await db.select(db.conversionTasks).get()).single;
    expect(task.status, TaskStatus.completed);
  });

  test(
    'encoder failure marks failed and leaves the source untouched',
    () async {
      encoder.failAll = true;
      final request = await makeRequest('failure');
      await engine.enqueue([request]);
      await engine.waitForIdle();

      final task = (await db.select(db.conversionTasks).get()).single;
      expect(task.status, TaskStatus.failed);
      expect(task.errorMessage, contains('mock encode failure'));
      expect(File(request.video.path).readAsBytesSync(), [1, 1, 1]);
      expect(await db.allTrashItems(), isEmpty);
      expect(tmpDir.listSync(), isEmpty);
    },
  );

  test('cancelling a running task deletes the task and temp file', () async {
    encoder.heldCompleter = Completer<void>();
    encoder.onEncode = (request) async {
      request.onStatistics(2000, 1.0);
      await encoder.heldCompleter!.future;
    };

    final request = await makeRequest('cancel-running');
    await engine.enqueue([request]);
    await waitFor(() async {
      return (await db.tasksWithStatuses([TaskStatus.running])).isNotEmpty;
    });

    final task = (await db.tasksWithStatuses([TaskStatus.running])).single;
    await engine.cancelTask(task.id);
    await engine.waitForIdle();

    expect(await db.taskById(task.id), isNull);
    expect(File(request.video.path).readAsBytesSync(), [1, 1, 1]);
    expect(await db.allTrashItems(), isEmpty);
    expect(tmpDir.listSync(), isEmpty);
    expect(encoder.cancelCalls, 1);
  });

  test(
    'pin moves a queued task to the front and queued cancel removes it',
    () async {
      encoder.heldCompleter = Completer<void>();
      encoder.onEncode = (request) async {
        await encoder.heldCompleter!.future;
      };

      await engine.enqueue([
        await makeRequest('first'),
        await makeRequest('second'),
      ]);
      await waitFor(() async {
        return (await db.tasksWithStatuses([TaskStatus.running])).isNotEmpty;
      });

      final running = (await db.tasksWithStatuses([TaskStatus.running])).single;
      final queued = (await db.tasksWithStatuses([TaskStatus.queued])).single;
      await engine.pinTask(queued.id);
      expect((await db.nextQueuedTask())!.id, queued.id);

      await engine.cancelTask(queued.id);
      expect(await db.taskById(queued.id), isNull);

      await engine.cancelTask(running.id);
      await engine.waitForIdle();
    },
  );

  test('recovers a task interrupted while running', () async {
    final task = await seedTask(
      'recover-running',
      status: TaskStatus.running,
      tempPath: p.join(tmpDir.path, 'task-recover-running.mp4'),
      attempt: 0,
    );
    await File(task.tempPath!).writeAsBytes([7, 7, 7]);

    await engine.init();
    var recovered = await db.taskById(task.id);
    expect(recovered!.status, TaskStatus.queued);
    expect(recovered.attempt, 1);
    expect(File(task.tempPath!).existsSync(), isFalse);

    await engine.kick();
    await engine.waitForIdle();
    recovered = await db.taskById(task.id);
    expect(recovered!.status, TaskStatus.completed);
    expect((await db.allTrashItems()).single.id, task.id);
  });

  test('recovers a task interrupted during commit', () async {
    const id = 'task-recover-commit';
    final source = p.join(dir.path, 'commit.mp4');
    final temp = p.join(dir.path, 'commit-temp.mp4');
    final trash = p.join(trashDir.path, '${id}_commit.mp4');
    await File(temp).writeAsBytes([9, 9, 9]);
    await File(trash).writeAsBytes([1, 1, 1]);

    await db.insertTask(
      ConversionTasksCompanion.insert(
        id: id,
        sourcePath: source,
        displayName: 'commit.mp4',
        durationMs: 10000,
        sizeBytes: 3,
        width: 1920,
        height: 1080,
        targetBitrate: 3000000,
        status: TaskStatus.committing,
        tempPath: Value(temp),
        sortIndex: 1,
        createdAt: DateTime(2026, 1, 1),
      ),
    );

    await engine.init();
    final task = await db.taskById(id);
    expect(task!.status, TaskStatus.completed);
    expect(File(source).readAsBytesSync(), [9, 9, 9]);
    expect(File(trash).readAsBytesSync(), [1, 1, 1]);
    expect((await db.allTrashItems()).single.id, id);
    expect(bridge.refreshed, contains(source));
  });

  test('overwrite conversion preserves the source modification time', () async {
    final request = await makeRequest('date-overwrite');
    final oldDate = DateTime(2020, 1, 2, 3, 4, 5);
    await File(request.video.path).setLastModified(oldDate);
    await engine.enqueue([request]);
    await engine.waitForIdle();

    final converted = File(request.video.path);
    expect(converted.readAsBytesSync(), [9, 9, 9, 9]);
    expect(
      converted.lastModifiedSync().millisecondsSinceEpoch ~/ 1000,
      oldDate.millisecondsSinceEpoch ~/ 1000,
    );
  });

  test('keep-original output keeps the source modification time', () async {
    await db.setBoolSetting(SettingsRepository.keepOriginalKey, true);
    final request = await makeRequest('date-keep');
    final oldDate = DateTime(2019, 6, 7, 8, 9, 10);
    await File(request.video.path).setLastModified(oldDate);
    await engine.enqueue([request]);
    await engine.waitForIdle();

    final output = File(p.join(dir.path, 'date-keep_h265.mp4'));
    expect(output.readAsBytesSync(), [9, 9, 9, 9]);
    expect(
      output.lastModifiedSync().millisecondsSinceEpoch ~/ 1000,
      oldDate.millisecondsSinceEpoch ~/ 1000,
    );
  });

  test('keep-original mode writes a new file and keeps the source', () async {
    await db.setBoolSetting(SettingsRepository.keepOriginalKey, true);
    final request = await makeRequest('keep');
    await engine.enqueue([request]);
    await engine.waitForIdle();

    final task = (await db.select(db.conversionTasks).get()).single;
    final outputPath = p.join(dir.path, 'keep_h265.mp4');
    expect(task.status, TaskStatus.completed);
    expect(task.outputPath, outputPath);
    expect(File(request.video.path).readAsBytesSync(), [1, 1, 1]);
    expect(File(outputPath).readAsBytesSync(), [9, 9, 9, 9]);
    expect(await db.allTrashItems(), isEmpty);
    expect(bridge.refreshed, contains(outputPath));
  });

  test('keep-original mode avoids overwriting an existing output', () async {
    await db.setBoolSetting(SettingsRepository.keepOriginalKey, true);
    final existing = File(p.join(dir.path, 'keep_h265.mp4'));
    await existing.writeAsBytes([5, 5, 5]);
    final request = await makeRequest('keep');
    await engine.enqueue([request]);
    await engine.waitForIdle();

    expect(existing.readAsBytesSync(), [5, 5, 5]);
    expect(File(p.join(dir.path, 'keep_h265(2).mp4')).readAsBytesSync(), [
      9,
      9,
      9,
      9,
    ]);
    expect(File(request.video.path).readAsBytesSync(), [1, 1, 1]);
  });

  test('recovers a keep-original task interrupted during commit', () async {
    const id = 'task-recover-keep';
    final source = p.join(dir.path, 'keep-recover.mp4');
    final output = p.join(dir.path, 'keep-recover_h265.mp4');
    final temp = p.join(dir.path, 'keep-recover-temp.mp4');
    await File(source).writeAsBytes([1, 1, 1]);
    await File(temp).writeAsBytes([9, 9, 9]);

    await db.insertTask(
      ConversionTasksCompanion.insert(
        id: id,
        sourcePath: source,
        displayName: 'keep-recover.mp4',
        durationMs: 10000,
        sizeBytes: 3,
        width: 1920,
        height: 1080,
        targetBitrate: 3000000,
        status: TaskStatus.committing,
        tempPath: Value(temp),
        outputPath: Value(output),
        sortIndex: 1,
        createdAt: DateTime(2026, 1, 1),
      ),
    );

    await engine.init();
    final task = await db.taskById(id);
    expect(task!.status, TaskStatus.completed);
    expect(File(source).readAsBytesSync(), [1, 1, 1]);
    expect(File(output).readAsBytesSync(), [9, 9, 9]);
    expect(await db.allTrashItems(), isEmpty);
    expect(bridge.refreshed, contains(output));
  });

  test('converted video can be restored from the trash', () async {
    final request = await makeRequest('restore');
    await engine.enqueue([request]);
    await engine.waitForIdle();

    final item = (await db.allTrashItems()).single;
    final service = TrashService(db: db, bridge: bridge);
    final report = await service.restoreAll([item], RestoreMode.overwrite);

    expect(report.failed, 0);
    expect(File(request.video.path).readAsBytesSync(), [1, 1, 1]);
    expect(await db.allTrashItems(), isEmpty);
  });
}
