import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/app.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/trash/trash_service.dart';

import 'support/fake_bridge.dart';
import 'support/fakes.dart';

class _RecordingTrashService extends TrashService {
  _RecordingTrashService({required super.db, required super.bridge});

  final List<VideoItem> moved = [];

  @override
  Future<MoveToTrashReport> moveToTrash(List<VideoItem> videos) async {
    moved.addAll(videos);
    return MoveToTrashReport(moved: videos.length, failed: 0);
  }
}

void main() {
  testWidgets('deleting asks to move videos to the recycle bin', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final bridge = FakeNativeBridge();
    final engine = FakeQueueEngine(db: db, bridge: bridge);
    final trash = _RecordingTrashService(db: db, bridge: bridge);
    final media = FakeMediaRepository([
      VideoItem(
        id: 'video-1',
        path: '/fake/holiday.mp4',
        title: 'holiday.mp4',
        durationMs: 12000,
        width: 1920,
        height: 1080,
        sizeBytes: 3,
        createdAt: DateTime(2026, 1, 1),
      ),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          nativeBridgeProvider.overrideWithValue(bridge),
          mediaRepositoryProvider.overrideWithValue(media),
          appPermissionsProvider.overrideWithValue(
            FakePermissions(bridge: bridge),
          ),
          queueEngineProvider.overrideWithValue(engine),
          trashServiceProvider.overrideWithValue(trash),
        ],
        child: const VideoCompressorApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('holiday.mp4'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已选 1 个'), findsOneWidget);

    await tester.tap(find.byTooltip('删除'));
    await tester.pump();
    expect(find.text('将视频移动到回收站？'), findsOneWidget);
    expect(find.text('1 个视频将移入回收站，之后可以还原。'), findsOneWidget);
    expect(find.text('移动'), findsOneWidget);

    await tester.tap(find.text('移动'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(trash.moved, hasLength(1));
    expect(trash.moved.single.title, 'holiday.mp4');
    expect(find.text('已移动到回收站'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });
}
