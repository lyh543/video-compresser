import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/app.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_item.dart';

import '../support/fake_bridge.dart';
import '../support/fakes.dart';

void main() {
  testWidgets('select -> configure -> convert -> open status queue', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final bridge = FakeNativeBridge();
    final engine = FakeQueueEngine(db: db, bridge: bridge);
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
    final permissions = FakePermissions(bridge: bridge);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          nativeBridgeProvider.overrideWithValue(bridge),
          mediaRepositoryProvider.overrideWithValue(media),
          appPermissionsProvider.overrideWithValue(permissions),
          queueEngineProvider.overrideWithValue(engine),
        ],
        child: const VideoCompressorApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('holiday.mp4'), findsOneWidget);

    // Tapping the text area enters selection; the sheet opens from the FAB.
    await tester.tap(find.text('holiday.mp4'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已选 1 个'), findsOneWidget);

    await tester.tap(find.text('转换 (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('转换设置'), findsOneWidget);
    expect(find.text('开始转换 (1)'), findsOneWidget);
    expect(find.text('保留原视频'), findsOneWidget);
    // The batch quality control shows a target bitrate in Mbps, not a ratio.
    expect(find.text('整体目标码率'), findsOneWidget);
    expect(find.text('5 Mbps'), findsOneWidget);
    expect(find.text('50%'), findsNothing);

    // Enqueue; the fake engine records the request and inserts a completed row.
    await tester.tap(find.text('开始转换 (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已加入队列，开始转换'), findsOneWidget);
    expect(engine.enqueued, hasLength(1));
    expect(engine.enqueued.single.targetBitrate, 5000000);

    // The snackbar action jumps to the status page.
    await tester.tap(find.text('查看'));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('最近完成 (1)'), findsOneWidget);

    // Dismiss the widget tree before the snackbar timer ends.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));

    await tester.runAsync(db.close);
  });
}
