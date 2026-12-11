import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min/statistics.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../db/database.dart';
import '../models/video_item.dart';
import '../models/video_meta.dart';
import '../platform/native_bridge.dart';
import '../utils/format.dart';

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

/// Runs the conversion queue sequentially and persists every state change.
///
/// FFmpeg cannot resume a partially encoded file, so an interrupted task is
/// restarted from the beginning after the app process is recreated.
class QueueEngine {
  QueueEngine({required this.db, required this.bridge});

  final AppDatabase db;
  final NativeBridge bridge;
  final Uuid _uuid = const Uuid();

  bool _busy = false;
  String? _currentTaskId;
  int? _sessionId;
  bool _cancelRequested = false;

  Directory? _tmpDir;
  Directory? _trashDir;
  Directory? _thumbDir;
  bool _useHwAccel = false;

  DateTime _lastDbWrite = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastNotification = DateTime.fromMillisecondsSinceEpoch(0);

  String? get currentTaskId => _currentTaskId;

  // ------------------------------------------------------------- lifecycle

  Future<void> init() async {
    await _ensureDirectories();
    await _recoverInterruptedTasks();
    await _probeHwAccel();
  }

  /// `-hwaccel mediacodec` is only supported by some FFmpeg builds. Probe once
  /// and fall back to the explicit MediaCodec decoder wrappers otherwise.
  Future<void> _probeHwAccel() async {
    try {
      final session = await FFmpegKit.execute('-hide_banner -hwaccels');
      final output = await session.getOutput() ?? '';
      _useHwAccel = output.toLowerCase().contains('mediacodec');
    } catch (_) {
      _useHwAccel = false;
    }
  }

  Future<void> _ensureDirectories() async {
    final external = await getExternalStorageDirectory();
    final base = external ?? await getApplicationDocumentsDirectory();
    _tmpDir = Directory(p.join(base.path, 'conversion_tmp'));
    _trashDir = Directory(p.join(base.path, 'trash'));
    final support = await getApplicationSupportDirectory();
    _thumbDir = Directory(p.join(support.path, 'trash_thumbs'));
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
      _sessionId = null;
      await bridge.stopConversionService();
      _busy = false;
    }
    if (await db.nextQueuedTask() != null) {
      unawaited(Future<void>.delayed(const Duration(milliseconds: 50), kick));
    }
  }

  Future<void> cancelTask(String id) async {
    final task = await db.taskById(id);
    if (task == null) return;
    if (task.status == TaskStatus.running) {
      _cancelRequested = true;
      final sessionId = _sessionId;
      if (sessionId != null) {
        await FFmpegKit.cancel(sessionId);
      }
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
    _sessionId = null;
    _lastDbWrite = DateTime.fromMillisecondsSinceEpoch(0);
    _lastNotification = DateTime.fromMillisecondsSinceEpoch(0);

    if (task.sourcePath.isEmpty || !await File(task.sourcePath).exists()) {
      await db.markFailed(task.id, '原视频文件不存在', DateTime.now());
      return;
    }

    final tmpPath = p.join((await _tmpDirectory()).path, '${task.id}.mp4');
    await _deleteIfExists(tmpPath);
    final claimed = await db.markRunning(task.id, tmpPath, DateTime.now());
    if (!claimed) return;

    final total = await db.activeCount();
    await bridge.startConversionService(
      title: '正在转换 0%',
      text: '${shortenFileName(task.displayName)} · 队列 $total 个',
      progress: 0,
    );

    try {
      var zeroCopy = _useHwAccel;
      var result = await _executeFfmpeg(task, tmpPath, zeroCopy: zeroCopy);

      // A few devices reject the zero-copy pipeline at runtime even when the
      // hwaccel is advertised. Retry with the explicit MediaCodec decoder.
      if (!result.success && !result.canceled && zeroCopy) {
        await _deleteIfExists(tmpPath);
        await db.updateProgress(task.id, 0, null);
        await bridge.updateConversionService(
          title: '正在转换 0%',
          text: '${shortenFileName(task.displayName)} · 兼容模式',
          progress: 0,
        );
        zeroCopy = false;
        result = await _executeFfmpeg(task, tmpPath, zeroCopy: false);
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
      _sessionId = null;
      _currentTaskId = null;
      _cancelRequested = false;
    }
  }

  Future<_RunResult> _executeFfmpeg(
    ConversionTask task,
    String tmpPath, {
    required bool zeroCopy,
  }) async {
    final arguments = _buildArguments(task, tmpPath, zeroCopy: zeroCopy);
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
        }
      },
      (statistics) => _onStatistics(task, statistics),
    );

    _sessionId = session.getSessionId();
    if (_cancelRequested && _sessionId != null) {
      await FFmpegKit.cancel(_sessionId);
    }

    final finished = await completer.future;
    _sessionId = null;
    final returnCode = await finished.getReturnCode();
    final output = await finished.getOutput();

    var outputSize = 0;
    try {
      outputSize = await File(tmpPath).length();
    } catch (_) {
      outputSize = 0;
    }

    return _RunResult(
      success: ReturnCode.isSuccess(returnCode) && outputSize > 0,
      canceled: _cancelRequested,
      returnCode: returnCode?.getValue(),
      output: output,
      logs: logs,
    );
  }

  List<String> _buildArguments(
    ConversionTask task,
    String tmpPath, {
    required bool zeroCopy,
  }) {
    final decoder = zeroCopy ? null : _decoderFor(task.sourceCodec);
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

  String? _decoderFor(String? codec) {
    return switch (codec) {
      'video/avc' || 'video/h264' => 'h264_mediacodec',
      'video/hevc' || 'video/h265' => 'hevc_mediacodec',
      'video/av01' => 'av1_mediacodec',
      'video/x-vnd.on2.vp9' => 'vp9_mediacodec',
      'video/mp4v-es' => 'mpeg4_mediacodec',
      _ => null,
    };
  }

  void _onStatistics(ConversionTask task, Statistics statistics) {
    final duration = task.durationMs;
    if (duration <= 0) return;
    final progress = (statistics.getTime() / duration).clamp(0.0, 0.985);
    final now = DateTime.now();

    if (now.difference(_lastDbWrite).inMilliseconds >= 700) {
      _lastDbWrite = now;
      unawaited(db.updateProgress(task.id, progress, statistics.getSpeed()));
    }

    if (now.difference(_lastNotification).inMilliseconds >= 1000) {
      _lastNotification = now;
      unawaited(_updateNotification(task, progress));
    }
  }

  Future<void> _updateNotification(ConversionTask task, double progress) async {
    final total = await db.activeCount();
    final percent = (progress * 100).floor().clamp(0, 100);
    await bridge.updateConversionService(
      title: '正在转换 $percent%',
      text: '${shortenFileName(task.displayName)} · 队列 $total 个',
      progress: percent,
    );
  }

  // --------------------------------------------------------------- commit

  Future<void> _commit(ConversionTask task, String tmpPath) async {
    final temp = File(tmpPath);
    if (!await temp.exists() || await temp.length() == 0) {
      throw const FileSystemException('转码输出为空');
    }

    final source = File(task.sourcePath);
    final trashDir = await _trashDirectory();
    final trashPath = p.join(
      trashDir.path,
      '${task.id}_${p.basename(task.sourcePath)}',
    );
    final trash = File(trashPath);

    await db.markCommitting(task.id);

    try {
      if (await source.exists()) {
        if (await trash.exists()) await trash.delete();
        await _moveFile(source, trash);
      }
      if (!await source.exists()) {
        await _moveFile(temp, source);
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

  Future<void> _recoverCommit(ConversionTask task) async {
    final source = File(task.sourcePath);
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

  Future<void> _moveFile(File from, File to) async {
    await to.parent.create(recursive: true);
    try {
      await from.rename(to.path);
    } on FileSystemException {
      await from.copy(to.path);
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

class _RunResult {
  const _RunResult({
    required this.success,
    required this.canceled,
    required this.returnCode,
    required this.output,
    required this.logs,
  });

  final bool success;
  final bool canceled;
  final int? returnCode;
  final String? output;
  final List<String> logs;
}
