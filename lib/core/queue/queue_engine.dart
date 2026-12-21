import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../db/database.dart';
import '../models/video_codec_support.dart';
import '../models/video_item.dart';
import '../models/video_meta.dart';
import '../platform/native_bridge.dart';
import '../settings/settings_repository.dart';
import '../utils/format.dart';
import 'encoder.dart';

/// One video selected for conversion.
class EnqueueRequest {
  const EnqueueRequest({
    required this.video,
    required this.meta,
    required this.targetBitrate,
  });

  final VideoItem video;
  final VideoMeta meta;

  /// Target bits per second.
  final int targetBitrate;
}

/// Filesystem folders used by the queue. Injected in tests.
class QueueDirectories {
  const QueueDirectories({
    required this.tmp,
    required this.trash,
    required this.thumbs,
  });

  final Directory tmp;
  final Directory trash;
  final Directory thumbs;
}

/// Runs the conversion queue sequentially and persists every state change.
///
/// FFmpeg cannot resume a partially encoded file, so an interrupted task is
/// restarted from the beginning after the app process is recreated.
class QueueEngine {
  QueueEngine({
    required this.db,
    required this.bridge,
    EncoderGateway? encoder,
    QueueDirectories? directories,
  }) : _encoder = encoder ?? FfmpegEncoder(),
       _providedDirectories = directories;

  final AppDatabase db;
  final NativeBridge bridge;
  final EncoderGateway _encoder;
  final QueueDirectories? _providedDirectories;
  final Uuid _uuid = const Uuid();

  bool _busy = false;
  String? _currentTaskId;
  bool _cancelRequested = false;

  Directory? _tmpDir;
  Directory? _trashDir;
  Directory? _thumbDir;
  bool _useHwAccel = false;
  VideoCodecSupport _codecSupport = VideoCodecSupport.softwareOnly;

  DateTime _lastDbWrite = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastNotification = DateTime.fromMillisecondsSinceEpoch(0);

  String? get currentTaskId => _currentTaskId;

  // ------------------------------------------------------------- lifecycle

  Future<void> init() async {
    await _ensureDirectories();
    await _recoverInterruptedTasks();
    _codecSupport = await bridge.videoCodecSupport();
    _useHwAccel =
        _codecSupport.hasHardwareHevc && await _encoder.probeZeroCopy();
  }

  Future<void> _ensureDirectories() async {
    final provided = _providedDirectories;
    if (provided != null) {
      _tmpDir = provided.tmp;
      _trashDir = provided.trash;
      _thumbDir = provided.thumbs;
    } else {
      final external = await getExternalStorageDirectory();
      final base = external ?? await getApplicationDocumentsDirectory();
      _tmpDir = Directory(p.join(base.path, 'conversion_tmp'));
      _trashDir = Directory(p.join(base.path, 'trash'));
      final support = await getApplicationSupportDirectory();
      _thumbDir = Directory(p.join(support.path, 'trash_thumbs'));
    }
    for (final dir in [_tmpDir!, _trashDir!, _thumbDir!]) {
      if (!await dir.exists()) await dir.create(recursive: true);
    }
  }

  Future<Directory> _tmpDirectory() async {
    if (_tmpDir == null) await _ensureDirectories();
    return _tmpDir!;
  }

  Future<Directory> _trashDirectory() async {
    if (_trashDir == null) await _ensureDirectories();
    return _trashDir!;
  }

  Future<Directory> _thumbDirectory() async {
    if (_thumbDir == null) await _ensureDirectories();
    return _thumbDir!;
  }

  Future<void> _recoverInterruptedTasks() async {
    final interrupted = await db.tasksWithStatuses([
      TaskStatus.running,
      TaskStatus.committing,
    ]);
    for (final task in interrupted) {
      if (task.status == TaskStatus.running) {
        await _deleteIfExists(task.tempPath);
        await db.markQueued(task.id, attempt: task.attempt + 1);
      } else {
        await _recoverCommit(task);
      }
    }
    await _cleanOrphanTemps();
  }

  Future<void> _cleanOrphanTemps() async {
    final dir = await _tmpDirectory();
    if (!await dir.exists()) return;
    final active = await db.tasksWithStatuses(TaskStatus.active);
    final activeIds = active.map((t) => t.id).toSet();
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = p.basenameWithoutExtension(entity.path);
      if (!activeIds.contains(name)) {
        await _deleteIfExists(entity.path);
      }
    }
  }

  // --------------------------------------------------------------- enqueue

  Future<void> enqueue(List<EnqueueRequest> requests) async {
    if (requests.isEmpty) return;
    var sortIndex = await db.nextSortIndex();
    for (final request in requests) {
      final video = request.video;
      await db.insertTask(
        ConversionTasksCompanion.insert(
          id: _uuid.v4(),
          mediaId: Value(video.id),
          sourcePath: video.path,
          displayName: video.title,
          durationMs: video.durationMs > 0
              ? video.durationMs
              : request.meta.durationMs,
          sizeBytes: video.sizeBytes,
          width: video.width > 0 ? video.width : request.meta.width,
          height: video.height > 0 ? video.height : request.meta.height,
          rotation: Value(request.meta.rotation),
          sourceBitrate: Value(request.meta.bitrate),
          sourceCodec: Value(request.meta.codec),
          targetBitrate: request.targetBitrate,
          status: TaskStatus.queued,
          sortIndex: sortIndex++,
          createdAt: DateTime.now(),
        ),
      );
    }
    unawaited(kick());
  }

  // ----------------------------------------------------------------- queue

  Future<void> kick() async {
    if (_busy) return;
    _busy = true;
    try {
      while (true) {
        final task = await db.nextQueuedTask();
        if (task == null) break;
        try {
          await _runTask(task);
        } catch (error) {
          await db.markFailed(task.id, '转换异常：$error', DateTime.now());
          await _deleteIfExists(task.tempPath);
        }
      }
    } finally {
      _currentTaskId = null;
      await bridge.stopConversionService();
      _busy = false;
    }
    if (await db.nextQueuedTask() != null) {
      unawaited(Future<void>.delayed(const Duration(milliseconds: 50), kick));
    }
  }

  /// Waits until the queue is empty, for tests and shutdown paths.
  Future<void> waitForIdle({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!_busy && await db.nextQueuedTask() == null) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    throw TimeoutException('Queue did not become idle within $timeout');
  }

  Future<void> cancelTask(String id) async {
    final task = await db.taskById(id);
    if (task == null) return;
    if (task.status == TaskStatus.running) {
      _cancelRequested = true;
      await _encoder.cancel();
      return;
    }
    if (task.status == TaskStatus.queued) {
      await db.deleteTask(id);
      await _deleteIfExists(task.tempPath);
    }
  }

  Future<void> pinTask(String id) async {
    final task = await db.taskById(id);
    if (task == null || task.status != TaskStatus.queued) return;
    await db.pinTask(id);
  }

  // --------------------------------------------------------------- running

  Future<void> _runTask(ConversionTask task) async {
    _currentTaskId = task.id;
    _cancelRequested = false;
    _lastDbWrite = DateTime.fromMillisecondsSinceEpoch(0);
    _lastNotification = DateTime.fromMillisecondsSinceEpoch(0);

    if (task.sourcePath.isEmpty || !await File(task.sourcePath).exists()) {
      await db.markFailed(task.id, '原视频文件不存在', DateTime.now());
      return;
    }

    double? sourceFrameRate;
    try {
      sourceFrameRate = (await bridge.videoMetadata(task.sourcePath)).frameRate;
    } catch (_) {
      // Frame rate metadata is best effort; encoding still works without it.
    }

    final tmpPath = p.join((await _tmpDirectory()).path, '${task.id}.mp4');
    await _deleteIfExists(tmpPath);
    final claimed = await db.markRunning(task.id, tmpPath, DateTime.now());
    if (!claimed) return;

    final total = await db.activeCount();
    await bridge.startConversionService(
      title: '正在转换 0% · 速度 ${formatSpeed(null)}',
      text:
          '${shortenFileName(task.displayName)} · 剩余 ${formatEta(null)} · 队列 $total 个',
      progress: 0,
    );

    try {
      final software = !_codecSupport.hasHardwareHevc;
      var zeroCopy = !software && _useHwAccel;
      var result = await _executeEncoder(
        task,
        tmpPath,
        zeroCopy: zeroCopy,
        software: software,
        frameRate: sourceFrameRate,
      );

      // A few devices reject the zero-copy pipeline at runtime even when the
      // hwaccel is advertised. Retry with the explicit MediaCodec decoder.
      if (!software && !result.success && !result.canceled && zeroCopy) {
        await _deleteIfExists(tmpPath);
        await db.updateProgress(task.id, 0, null);
        await bridge.updateConversionService(
          title: '正在转换 0% · 速度 ${formatSpeed(null)}',
          text:
              '${shortenFileName(task.displayName)} · 剩余 ${formatEta(null)} · 兼容模式',
          progress: 0,
        );
        zeroCopy = false;
        result = await _executeEncoder(
          task,
          tmpPath,
          zeroCopy: false,
          software: false,
          frameRate: sourceFrameRate,
        );
      }

      if (result.canceled) {
        await _deleteIfExists(tmpPath);
        await db.deleteTask(task.id);
        return;
      }

      if (result.success) {
        await _commit(task, tmpPath);
      } else {
        await _deleteIfExists(tmpPath);
        await db.markFailed(
          task.id,
          _failureMessage(result.returnCode, result.output, result.logs),
          DateTime.now(),
        );
      }
    } catch (error) {
      await _deleteIfExists(tmpPath);
      await db.markFailed(task.id, '转换失败：$error', DateTime.now());
    } finally {
      _currentTaskId = null;
      _cancelRequested = false;
    }
  }

  Future<EncoderResult> _executeEncoder(
    ConversionTask task,
    String tmpPath, {
    required bool zeroCopy,
    required bool software,
    double? frameRate,
  }) {
    return _encoder.encode(
      EncodeRequest(
        task: task,
        tmpPath: tmpPath,
        zeroCopy: zeroCopy,
        software: software,
        frameRate: frameRate,
        onStatistics: (timeMs, speed) => _onStatistics(task, timeMs, speed),
        onLog: (_) {},
        isCancelled: () => _cancelRequested,
      ),
    );
  }

  void _onStatistics(ConversionTask task, int timeMs, double speed) {
    final duration = task.durationMs;
    if (duration <= 0) return;
    final progress = (timeMs / duration).clamp(0.0, 0.985);
    final now = DateTime.now();

    if (now.difference(_lastDbWrite).inMilliseconds >= 700) {
      _lastDbWrite = now;
      unawaited(db.updateProgress(task.id, progress, speed));
    }

    if (now.difference(_lastNotification).inMilliseconds >= 1000) {
      _lastNotification = now;
      unawaited(_updateNotification(task, progress, timeMs, speed));
    }
  }

  Future<void> _updateNotification(
    ConversionTask task,
    double progress,
    int timeMs,
    double speed,
  ) async {
    final total = await db.activeCount();
    final percent = (progress * 100).floor().clamp(0, 100);
    final remainingMs = speed > 0
        ? ((task.durationMs - timeMs).clamp(0, task.durationMs) / speed).round()
        : null;
    await bridge.updateConversionService(
      title: '正在转换 $percent% · 速度 ${formatSpeed(speed)}',
      text:
          '${shortenFileName(task.displayName)} · 剩余 ${formatEta(remainingMs)} · 队列 $total 个',
      progress: percent,
    );
  }

  // --------------------------------------------------------------- commit

  Future<void> _commit(ConversionTask task, String tmpPath) async {
    final temp = File(tmpPath);
    if (!await temp.exists() || await temp.length() == 0) {
      throw const FileSystemException('转码输出为空');
    }

    final keepOriginal =
        await db.getBoolSetting(SettingsRepository.keepOriginalKey) ?? false;
    if (keepOriginal) {
      await _commitKeepingOriginal(task, tmpPath);
      return;
    }

    final source = File(task.sourcePath);
    final trashDir = await _trashDirectory();
    final trashPath = p.join(
      trashDir.path,
      '${task.id}_${p.basename(task.sourcePath)}',
    );
    final trash = File(trashPath);
    DateTime? sourceModified;
    try {
      if (await source.exists()) sourceModified = await source.lastModified();
    } catch (_) {}

    await db.markCommitting(task.id, outputPath: task.sourcePath);

    try {
      if (await source.exists()) {
        if (await trash.exists()) await trash.delete();
        await _moveFile(source, trash);
      }
      if (!await source.exists()) {
        await _moveFile(temp, source);
        if (sourceModified != null) {
          try {
            await source.setLastModified(sourceModified);
          } catch (_) {}
        }
      } else {
        throw const FileSystemException('无法写入原视频位置');
      }
      if (!await trash.exists() || await trash.length() == 0) {
        throw const FileSystemException('原视频未能移入回收站');
      }
      if (!await source.exists() || await source.length() == 0) {
        throw const FileSystemException('转码文件写入后为空');
      }
    } catch (error) {
      // Roll the original back if it is still in the trash folder.
      if (await trash.exists() && !await source.exists()) {
        await _moveFile(trash, source);
      }
      await _deleteIfExists(tmpPath);
      await db.markFailed(task.id, '写回原位置失败：$error', DateTime.now());
      return;
    }

    final thumbPath = await _createThumbnail(task, trashPath);
    await db.insertTrashItem(
      TrashItemsCompanion.insert(
        id: task.id,
        originalPath: task.sourcePath,
        trashPath: trashPath,
        convertedPath: Value(task.sourcePath),
        thumbPath: Value(thumbPath),
        displayName: task.displayName,
        durationMs: Value(task.durationMs),
        sizeBytes: Value(task.sizeBytes),
        createdAt: DateTime.now(),
      ),
    );
    await db.markCompleted(task.id, DateTime.now());
    await bridge.refreshMedia(task.sourcePath);
  }

  Future<void> _commitKeepingOriginal(
    ConversionTask task,
    String tmpPath,
  ) async {
    final outputPath = await _uniqueOutputPath(task.sourcePath, '_h265');
    final output = File(outputPath);
    DateTime? sourceModified;
    try {
      final source = File(task.sourcePath);
      if (await source.exists()) sourceModified = await source.lastModified();
    } catch (_) {}
    await db.markCommitting(task.id, outputPath: outputPath);

    try {
      await _moveFile(File(tmpPath), output);
      if (sourceModified != null) {
        try {
          await output.setLastModified(sourceModified);
        } catch (_) {}
      }
      if (!await output.exists() || await output.length() == 0) {
        throw const FileSystemException('转码文件写入后为空');
      }
    } catch (error) {
      if (!await output.exists() || await output.length() == 0) {
        await _deleteIfExists(tmpPath);
        await db.markFailed(task.id, '写入转换结果失败：$error', DateTime.now());
        return;
      }
    }

    await db.markCompleted(task.id, DateTime.now());
    await bridge.refreshMedia(outputPath);
  }

  Future<void> _recoverCommit(ConversionTask task) async {
    final source = File(task.sourcePath);
    final outputPath = task.outputPath;
    if (outputPath != null && outputPath != task.sourcePath) {
      await _recoverKeepOriginalCommit(task, outputPath);
      return;
    }
    final trashDir = await _trashDirectory();
    final trashPath = p.join(
      trashDir.path,
      '${task.id}_${p.basename(task.sourcePath)}',
    );
    final trash = File(trashPath);
    final temp = task.tempPath == null ? null : File(task.tempPath!);
    final tempExists = temp != null && await temp.exists();

    try {
      if (tempExists) {
        if (!await trash.exists() && await source.exists()) {
          await _moveFile(source, trash);
        }
        if (!await source.exists()) {
          await _moveFile(temp, source);
        }
      } else if (!(await trash.exists() && await source.exists())) {
        await db.markFailed(task.id, '转换被中断，未能完成写入', DateTime.now());
        return;
      }
    } catch (error) {
      await db.markFailed(task.id, '恢复转换结果失败：$error', DateTime.now());
      return;
    }

    if (await trash.exists() && await source.exists()) {
      try {
        await source.setLastModified(await trash.lastModified());
      } catch (_) {}
    }

    final thumbPath = await _createThumbnail(task, trashPath);
    await db.insertTrashItem(
      TrashItemsCompanion.insert(
        id: task.id,
        originalPath: task.sourcePath,
        trashPath: trashPath,
        convertedPath: Value(task.sourcePath),
        thumbPath: Value(thumbPath),
        displayName: task.displayName,
        durationMs: Value(task.durationMs),
        sizeBytes: Value(task.sizeBytes),
        createdAt: DateTime.now(),
      ),
    );
    await db.markCompleted(task.id, DateTime.now());
    await bridge.refreshMedia(task.sourcePath);
  }

  Future<void> _recoverKeepOriginalCommit(
    ConversionTask task,
    String outputPath,
  ) async {
    final output = File(outputPath);
    final temp = task.tempPath == null ? null : File(task.tempPath!);
    final tempExists = temp != null && await temp.exists();

    try {
      if (!await output.exists() || await output.length() == 0) {
        if (!tempExists) {
          await db.markFailed(task.id, '转换被中断，未能完成写入', DateTime.now());
          return;
        }
        await _moveFile(temp, output);
      }
      if (!await output.exists() || await output.length() == 0) {
        await db.markFailed(task.id, '转换被中断，未能完成写入', DateTime.now());
        return;
      }
    } catch (error) {
      await db.markFailed(task.id, '恢复转换结果失败：$error', DateTime.now());
      return;
    }

    try {
      final source = File(task.sourcePath);
      if (await source.exists()) {
        await output.setLastModified(await source.lastModified());
      }
    } catch (_) {}

    await _deleteIfExists(task.tempPath);
    await db.markCompleted(task.id, DateTime.now());
    await bridge.refreshMedia(outputPath);
  }

  Future<String?> _createThumbnail(
    ConversionTask task,
    String videoPath,
  ) async {
    final bytes = await bridge.extractThumbnail(videoPath, width: 480);
    if (bytes == null || bytes.isEmpty) return null;
    final dir = await _thumbDirectory();
    final file = File(p.join(dir.path, '${task.id}.jpg'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  // ---------------------------------------------------------------- helpers

  Future<String> _uniqueOutputPath(String sourcePath, String suffix) async {
    final dir = p.dirname(sourcePath);
    final ext = p.extension(sourcePath);
    final stem = p.basenameWithoutExtension(sourcePath);
    var candidate = p.join(dir, '$stem$suffix$ext');
    var counter = 2;
    while (await File(candidate).exists()) {
      candidate = p.join(dir, '$stem$suffix($counter)$ext');
      counter++;
    }
    return candidate;
  }

  Future<void> _moveFile(File from, File to) async {
    await to.parent.create(recursive: true);
    try {
      await from.rename(to.path);
    } on FileSystemException {
      final modified = await from.lastModified();
      await from.copy(to.path);
      try {
        await to.setLastModified(modified);
      } catch (_) {}
      await from.delete();
    }
  }

  Future<void> _deleteIfExists(String? path) async {
    if (path == null || path.isEmpty) return;
    final file = File(path);
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  String _failureMessage(int? returnCode, String? output, List<String> logs) {
    final code = returnCode ?? -1;
    final lines = <String>[];
    if (output != null && output.trim().isNotEmpty) {
      lines.addAll(output.trim().split('\n').where((l) => l.trim().isNotEmpty));
    } else {
      lines.addAll(logs);
    }
    final tail = lines.length > 8 ? lines.sublist(lines.length - 8) : lines;
    return 'FFmpeg 退出码 $code\n${tail.join('\n')}'.trim();
  }
}
