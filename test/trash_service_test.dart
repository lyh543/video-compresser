import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/platform/native_bridge.dart';
import 'package:video_compressor/core/trash/trash_service.dart';

class _FakeBridge extends NativeBridge {
  final List<String> refreshed = [];

  @override
  Future<void> refreshMedia(String path) async {
    refreshed.add(path);
  }

  @override
  Future<Uint8List?> extractThumbnail(String path, {int width = 480}) async {
    return Uint8List.fromList([1, 2, 3]);
  }
}

void main() {
  late AppDatabase db;
  late TrashService service;
  late Directory dir;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = TrashService(db: db, bridge: _FakeBridge());
    dir = await Directory.systemTemp.createTemp('vc_trash_test');
  });

  tearDown(() async {
    await db.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<TrashItem> seed() async {
    final original = File('${dir.path}/video.mp4')
      ..writeAsStringSync('converted');
    final trashFile = File('${dir.path}/video.mp4.trashed')
      ..writeAsStringSync('original');
    final thumb = File('${dir.path}/thumb.jpg')..writeAsBytesSync([1, 2, 3]);
    await db.insertTrashItem(
      TrashItemsCompanion.insert(
        id: 't1',
        originalPath: original.path,
        trashPath: trashFile.path,
        convertedPath: Value(original.path),
        thumbPath: Value(thumb.path),
        displayName: 'video.mp4',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    return (await db.allTrashItems()).single;
  }

  test('overwrite replaces the compressed file with the original', () async {
    final item = await seed();
    final report = await service.restoreAll([item], RestoreMode.overwrite);

    expect(report.restored, 1);
    expect(File(item.originalPath).readAsStringSync(), 'original');
    expect(File(item.trashPath).existsSync(), false);
    expect(File(item.thumbPath!).existsSync(), false);
    expect(await db.allTrashItems(), isEmpty);
  });

  test('restore preserves the original modification time', () async {
    final item = await seed();
    final oldDate = DateTime(2020, 1, 2, 3, 4, 5);
    File(item.trashPath).setLastModifiedSync(oldDate);

    final report = await service.restoreAll([item], RestoreMode.overwrite);

    expect(report.restored, 1);
    final restored = File(item.originalPath);
    expect(restored.readAsStringSync(), 'original');
    expect(
      restored.lastModifiedSync().millisecondsSinceEpoch ~/ 1000,
      oldDate.millisecondsSinceEpoch ~/ 1000,
    );
  });

  test(
    'keepBoth restores the original and renames the compressed file',
    () async {
      final item = await seed();
      final report = await service.restoreAll([item], RestoreMode.keepBoth);

      expect(report.restored, 1);
      expect(File(item.originalPath).readAsStringSync(), 'original');
      final renamed = File('${dir.path}/video_h265.mp4');
      expect(renamed.existsSync(), true);
      expect(renamed.readAsStringSync(), 'converted');
      expect(await db.allTrashItems(), isEmpty);
    },
  );

  test(
    'moveToTrash moves a video into the recycle bin and restores it',
    () async {
      final bridge = _FakeBridge();
      final trashDir = Directory('${dir.path}/trash');
      final thumbDir = Directory('${dir.path}/thumbs');
      final trashService = TrashService(
        db: db,
        bridge: bridge,
        trashDir: trashDir,
        thumbDir: thumbDir,
      );
      final path = '${dir.path}/deleted.mp4';
      final file = File(path)..writeAsBytesSync([1, 2, 3]);
      final oldDate = DateTime(2020, 1, 2, 3, 4, 5);
      file.setLastModifiedSync(oldDate);
      final video = VideoItem(
        id: 'deleted',
        path: path,
        title: 'deleted.mp4',
        durationMs: 10000,
        width: 1920,
        height: 1080,
        sizeBytes: 3,
      );

      final report = await trashService.moveToTrash([video]);

      expect(report.moved, 1);
      expect(report.failed, 0);
      expect(file.existsSync(), false);
      final item = (await db.allTrashItems()).single;
      expect(item.originalPath, path);
      expect(item.convertedPath, isNull);
      expect(File(item.trashPath).existsSync(), true);
      expect(item.thumbPath, isNotNull);
      expect(File(item.thumbPath!).existsSync(), true);
      expect(bridge.refreshed, contains(path));

      final restore = await trashService.restoreAll([
        item,
      ], RestoreMode.overwrite);
      expect(restore.restored, 1);
      expect(File(path).readAsBytesSync(), [1, 2, 3]);
      expect(File(item.trashPath).existsSync(), false);
      expect(
        File(path).lastModifiedSync().millisecondsSinceEpoch ~/ 1000,
        oldDate.millisecondsSinceEpoch ~/ 1000,
      );
      expect(await db.allTrashItems(), isEmpty);
    },
  );

  test(
    'moveToTrash reports missing files without creating a trash item',
    () async {
      final trashService = TrashService(
        db: db,
        bridge: _FakeBridge(),
        trashDir: Directory('${dir.path}/trash'),
        thumbDir: Directory('${dir.path}/thumbs'),
      );
      final video = VideoItem(
        id: 'missing',
        path: '${dir.path}/missing.mp4',
        title: 'missing.mp4',
        durationMs: 10000,
        width: 1920,
        height: 1080,
        sizeBytes: 0,
      );

      final report = await trashService.moveToTrash([video]);

      expect(report.moved, 0);
      expect(report.failed, 1);
      expect(await db.allTrashItems(), isEmpty);
    },
  );

  test('missing trash file is reported as a failure', () async {
    final item = await seed();
    File(item.trashPath).deleteSync();

    final report = await service.restoreAll([item], RestoreMode.overwrite);
    expect(report.restored, 0);
    expect(report.failed, 1);
    expect(await db.allTrashItems(), hasLength(1));
  });
}
