import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../db/database.dart';
import '../models/video_item.dart';
import '../platform/native_bridge.dart';

enum RestoreMode {
  /// Replace the compressed video with the original.
  overwrite,

  /// Restore the original and rename the compressed video next to it.
  keepBoth,
}

class RestoreReport {
  const RestoreReport({
    required this.restored,
    required this.failed,
    this.firstError,
  });

  final int restored;
  final int failed;
  final String? firstError;

  bool get hasFailure => failed > 0;
}

class MoveToTrashReport {
  const MoveToTrashReport({
    required this.moved,
    required this.failed,
    this.firstError,
  });

  final int moved;
  final int failed;
  final String? firstError;

  bool get hasFailure => failed > 0;
}

/// Moves original videos out of the app trash and back into the media library.
class TrashService {
  TrashService({
    required this.db,
    required this.bridge,
    Directory? trashDir,
    Directory? thumbDir,
  }) : _providedTrashDir = trashDir,
       _providedThumbDir = thumbDir;

  final AppDatabase db;
  final NativeBridge bridge;
  final Directory? _providedTrashDir;
  final Directory? _providedThumbDir;
  final Uuid _uuid = const Uuid();
  Directory? _trashDir;
  Directory? _thumbDir;

  /// Moves videos from the media library into the app trash.
  Future<MoveToTrashReport> moveToTrash(List<VideoItem> videos) async {
    var moved = 0;
    var failed = 0;
    String? firstError;
    for (final video in videos) {
      try {
        await _moveOneToTrash(video);
        moved++;
      } catch (error) {
        failed++;
        firstError ??= error.toString();
      }
    }
    return MoveToTrashReport(
      moved: moved,
      failed: failed,
      firstError: firstError,
    );
  }

  Future<void> _moveOneToTrash(VideoItem video) async {
    if (video.path.isEmpty) {
      throw const FileSystemException('无法读取文件路径');
    }
    final source = File(video.path);
    if (!await source.exists()) {
      throw const FileSystemException('视频文件不存在');
    }

    final id = _uuid.v4();
    final trashDir = await _trashDirectory();
    final trashPath = p.join(trashDir.path, '${id}_${p.basename(video.path)}');
    final trash = File(trashPath);
    await _moveFile(source, trash);

    String? thumbPath;
    try {
      final bytes = await bridge.extractThumbnail(trashPath, width: 480);
      if (bytes != null && bytes.isNotEmpty) {
        final dir = await _thumbDirectory();
        final thumb = File(p.join(dir.path, '$id.jpg'));
        await thumb.writeAsBytes(bytes, flush: true);
        thumbPath = thumb.path;
      }
    } catch (_) {}

    try {
      await db.insertTrashItem(
        TrashItemsCompanion.insert(
          id: id,
          originalPath: video.path,
          trashPath: trashPath,
          thumbPath: Value(thumbPath),
          displayName: video.title,
          durationMs: Value(video.durationMs),
          sizeBytes: Value(video.sizeBytes),
          createdAt: DateTime.now(),
        ),
      );
    } catch (error) {
      // Put the file back rather than leaving it orphaned in the trash.
      try {
        await _moveFile(trash, source);
      } catch (_) {}
      await _deleteIfExists(thumbPath);
      rethrow;
    }
    await bridge.refreshMedia(video.path);
  }

  Future<Directory> _trashDirectory() async {
    final resolved = _trashDir;
    if (resolved != null) return resolved;
    Directory dir;
    if (_providedTrashDir != null) {
      dir = _providedTrashDir;
    } else {
      final external = await getExternalStorageDirectory();
      final base = external ?? await getApplicationDocumentsDirectory();
      dir = Directory(p.join(base.path, 'trash'));
    }
    if (!await dir.exists()) await dir.create(recursive: true);
    _trashDir = dir;
    return dir;
  }

  Future<Directory> _thumbDirectory() async {
    final resolved = _thumbDir;
    if (resolved != null) return resolved;
    Directory dir;
    if (_providedThumbDir != null) {
      dir = _providedThumbDir;
    } else {
      final support = await getApplicationSupportDirectory();
      dir = Directory(p.join(support.path, 'trash_thumbs'));
    }
    if (!await dir.exists()) await dir.create(recursive: true);
    _thumbDir = dir;
    return dir;
  }

  Future<RestoreReport> restoreAll(
    List<TrashItem> items,
    RestoreMode mode,
  ) async {
    var restored = 0;
    var failed = 0;
    String? firstError;

    for (final item in items) {
      try {
        await _restoreOne(item, mode);
        restored++;
      } catch (error) {
        failed++;
        firstError ??= error.toString();
      }
    }
    return RestoreReport(
      restored: restored,
      failed: failed,
      firstError: firstError,
    );
  }

  Future<void> _restoreOne(TrashItem item, RestoreMode mode) async {
    final trash = File(item.trashPath);
    if (!await trash.exists() || await trash.length() == 0) {
      throw const FileSystemException('回收站中的原视频已丢失');
    }

    final target = File(item.originalPath);
    final converted = item.convertedPath == null
        ? null
        : File(item.convertedPath!);

    // For overwrite mode the compressed file is parked next to its final
    // location instead of being deleted up-front. If anything goes wrong it
    // can be moved back, so a failed restore never loses both copies.
    File? backup;
    File? renamedCompressed;

    try {
      if (mode == RestoreMode.keepBoth) {
        if (converted != null && await converted.exists()) {
          final renamed = await _uniquePath(converted.path, suffix: '_h265');
          await _moveFile(converted, File(renamed));
          renamedCompressed = File(renamed);
          await bridge.refreshMedia(renamed);
        }
      } else if (converted != null && await converted.exists()) {
        backup = File('${converted.path}.vc_restore_bak');
        if (await backup.exists()) await backup.delete();
        await _moveFile(converted, backup);
      }

      final restored = await target.exists()
          ? File(await _uniquePath(target.path, suffix: '_restored'))
          : target;

      await _moveFile(trash, restored);
      if (!await restored.exists() || await restored.length() == 0) {
        throw const FileSystemException('还原后的文件为空');
      }
      await bridge.refreshMedia(restored.path);

      // Success: the parked compressed file is no longer needed.
      if (backup != null && await backup.exists()) {
        await backup.delete();
      }
    } catch (error) {
      // Best-effort rollback.
      if (backup != null && await backup.exists()) {
        if (!await target.exists()) {
          try {
            await _moveFile(backup, target);
            await bridge.refreshMedia(target.path);
          } catch (_) {}
        } else {
          // The original is back in place; the compressed copy can go.
          try {
            await backup.delete();
          } catch (_) {}
        }
      }
      if (renamedCompressed != null &&
          await renamedCompressed.exists() &&
          converted != null &&
          !await converted.exists()) {
        try {
          await _moveFile(renamedCompressed, converted);
        } catch (_) {}
      }
      rethrow;
    }

    if (item.thumbPath != null) {
      final thumb = File(item.thumbPath!);
      if (await thumb.exists()) {
        try {
          await thumb.delete();
        } catch (_) {}
      }
    }
    await db.deleteTrashItem(item.id);
  }

  Future<String> _uniquePath(String path, {required String suffix}) async {
    final dir = p.dirname(path);
    final ext = p.extension(path);
    final stem = p.basenameWithoutExtension(path);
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
}
