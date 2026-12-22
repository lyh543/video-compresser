import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/app.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_item.dart';

import 'support/fake_bridge.dart';
import 'support/fakes.dart';

void main() {
  testWidgets('selection bar shares and keeps extra actions in the menu', (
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
      VideoItem(
        id: 'video-2',
        path: '/fake/other/clip.mp4',
        title: 'clip.mp4',
        durationMs: 8000,
        width: 1920,
        height: 1080,
        sizeBytes: 3,
        createdAt: DateTime(2026, 1, 2),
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
        ],
        child: const VideoCompressorApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('holiday.mp4'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已选 1 个'), findsOneWidget);

    // Share stays on the action bar; select-all moved into the overflow menu.
    expect(find.byTooltip('分享'), findsOneWidget);
    expect(find.byTooltip('全选'), findsNothing);
    expect(find.byTooltip('更多'), findsOneWidget);

    await tester.tap(find.byTooltip('分享'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(bridge.shared, [
      ['/fake/holiday.mp4'],
    ]);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.text('打开方式'), findsOneWidget);
    expect(find.text('打开目录'), findsOneWidget);
    expect(find.text('全选'), findsOneWidget);

    await tester.tap(find.text('打开方式'));
    await tester.pumpAndSettle();
    expect(bridge.openedWith, ['/fake/holiday.mp4']);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开目录'));
    await tester.pumpAndSettle();
    expect(bridge.openedDirectories, ['/fake/holiday.mp4']);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 个'), findsOneWidget);

    // Sharing multiple selected videos passes every path to the bridge.
    await tester.tap(find.byTooltip('分享'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(bridge.shared, hasLength(2));
    expect(bridge.shared.last, ['/fake/holiday.mp4', '/fake/other/clip.mp4']);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });
}
