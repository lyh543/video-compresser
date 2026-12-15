import 'dart:io';

import 'package:path/path.dart' as p;

import '../db/database.dart';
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

/// Moves original videos out of the app trash and back into the media library.
class TrashService {
  TrashService({required this.db, required this.bridge});

  final AppDatabase db;
  final NativeBridge bridge;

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
}
