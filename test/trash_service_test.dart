import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/platform/native_bridge.dart';
import 'package:video_compressor/core/trash/trash_service.dart';

class _FakeBridge extends NativeBridge {
  @override
  Future<void> refreshMedia(String path) async {}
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

  test('missing trash file is reported as a failure', () async {
    final item = await seed();
    File(item.trashPath).deleteSync();

    final report = await service.restoreAll([item], RestoreMode.overwrite);
    expect(report.restored, 0);
    expect(report.failed, 1);
    expect(await db.allTrashItems(), hasLength(1));
  });
}
