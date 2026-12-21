import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'preview_plan.dart';

/// Creates and cleans the temporary folders holding generated preview clips.
class PreviewFileStore {
  PreviewFileStore({Future<Directory> Function()? tempDirectoryProvider})
    : _tempDirectoryProvider = tempDirectoryProvider ?? getTemporaryDirectory;

  final Future<Directory> Function() _tempDirectoryProvider;
  final Set<String> _activeSessions = {};

  Future<Directory> _root() async {
    final temp = await _tempDirectoryProvider();
    final root = Directory(p.join(temp.path, 'preview_clips'));
    if (!await root.exists()) await root.create(recursive: true);
    return root;
  }

  /// Creates a new session folder, removing stale sessions left behind by a
  /// previous process while keeping any session that is still in use.
  Future<Directory> createSession() async {
    final root = await _root();
    await for (final entity in root.list()) {
      if (entity is! Directory) continue;
      if (_activeSessions.contains(entity.path)) continue;
      try {
        await entity.delete(recursive: true);
      } catch (_) {
        // A temporary folder that cannot be removed must not block previews.
      }
    }
    final session = await root.createTemp('session_');
    _activeSessions.add(session.path);
    return session;
  }

  /// Path of one generated clip inside [session].
  String clipPath(Directory session, PreviewQualityFraction fraction) {
    return p.join(session.path, '${fraction.name}.mp4');
  }

  Future<void> deleteSession(Directory? session) async {
    if (session == null) return;
    _activeSessions.remove(session.path);
    try {
      if (await session.exists()) await session.delete(recursive: true);
    } catch (_) {
      // Best effort; the OS can reclaim cache files on its own.
    }
  }
}
