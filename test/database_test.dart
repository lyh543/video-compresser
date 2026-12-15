import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/settings/settings_repository.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  ConversionTasksCompanion task(
    String id,
    int sortIndex, {
    String status = TaskStatus.queued,
  }) {
    return ConversionTasksCompanion.insert(
      id: id,
      sourcePath: '/tmp/$id.mp4',
      displayName: '$id.mp4',
      durationMs: 10000,
      sizeBytes: 1000000,
      width: 1920,
      height: 1080,
      targetBitrate: 5000000,
      status: status,
      sortIndex: sortIndex,
      createdAt: DateTime(2026, 1, 1),
    );
  }

  test('queue order and pinning', () async {
    await db.insertTask(task('a', 1));
    await db.insertTask(task('b', 2));

    expect((await db.nextQueuedTask())!.id, 'a');
    await db.pinTask('b');
    expect((await db.nextQueuedTask())!.id, 'b');
    expect(await db.nextSortIndex(), 2);
  });

  test('active count excludes history', () async {
    await db.insertTask(task('a', 1));
    await db.insertTask(task('b', 2));
    await db.insertTask(task('c', 3, status: TaskStatus.completed));

    expect(await db.activeCount(), 2);
  });

  test('progress and status updates', () async {
    await db.insertTask(task('a', 1));
    await db.updateProgress('a', 0.5, 1.8);
    var stored = await db.taskById('a');
    expect(stored!.progress, 0.5);
    expect(stored.speed, 1.8);

    await db.markCompleted('a', DateTime(2026, 1, 2));
    stored = await db.taskById('a');
    expect(stored!.status, TaskStatus.completed);
    expect(await db.activeCount(), 0);
  });

  test('settings round trip', () async {
    await db.setIntSetting('preset_p1080', 7);
    await db.setBoolSetting('link_sliders', false);
    expect(await db.getIntSetting('preset_p1080'), 7);
    expect(await db.getBoolSetting('link_sliders'), false);
  });

  test('keep-original setting defaults to overwrite', () async {
    final settings = SettingsRepository(db);
    expect(await settings.loadKeepOriginal(), false);
    await settings.saveKeepOriginal(true);
    expect(await settings.loadKeepOriginal(), true);
    await settings.saveKeepOriginal(false);
    expect(await settings.loadKeepOriginal(), false);
  });

  test('trash records', () async {
    await db.insertTrashItem(
      TrashItemsCompanion.insert(
        id: 't1',
        originalPath: '/tmp/a.mp4',
        trashPath: '/tmp/trash/a.mp4',
        displayName: 'a.mp4',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    expect((await db.allTrashItems()).length, 1);
    await db.deleteTrashItem('t1');
    expect((await db.allTrashItems()).isEmpty, true);
  });
}
