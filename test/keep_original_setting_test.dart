import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/app.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/settings/settings_repository.dart';

import 'support/fake_bridge.dart';
import 'support/fakes.dart';

Widget _app({
  required AppDatabase db,
  required FakeNativeBridge bridge,
  required FakeQueueEngine engine,
  required FakeMediaRepository media,
}) {
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      nativeBridgeProvider.overrideWithValue(bridge),
      mediaRepositoryProvider.overrideWithValue(media),
      appPermissionsProvider.overrideWithValue(FakePermissions(bridge: bridge)),
      queueEngineProvider.overrideWithValue(engine),
    ],
    child: const VideoCompressorApp(),
  );
}

void main() {
  testWidgets('keep-original option is not shown on the settings page', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final bridge = FakeNativeBridge();
    final engine = FakeQueueEngine(db: db, bridge: bridge);
    final media = FakeMediaRepository([]);
    await tester.pumpWidget(
      _app(db: db, bridge: bridge, engine: engine, media: media),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('设置').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('转换完成后'), findsNothing);
    expect(find.text('保留原视频'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });

  testWidgets('convert sheet loads and persists keep-original', (tester) async {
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
    await tester.pumpWidget(
      _app(db: db, bridge: bridge, engine: engine, media: media),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('holiday.mp4'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('转换 (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final tileFinder = find.byKey(const ValueKey('keep-original-checkbox'));
    expect(tileFinder, findsOneWidget);
    expect(tester.widget<CheckboxListTile>(tileFinder).value, isFalse);

    await tester.tap(tileFinder);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<CheckboxListTile>(tileFinder).value, isTrue);
    expect(
      await tester.runAsync(() => SettingsRepository(db).loadKeepOriginal()),
      isTrue,
    );

    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('转换 (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('keep-original-checkbox')),
          )
          .value,
      isTrue,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });

  testWidgets('convert sheet defaults to the value in settings', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() => SettingsRepository(db).saveKeepOriginal(true));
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
    await tester.pumpWidget(
      _app(db: db, bridge: bridge, engine: engine, media: media),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('holiday.mp4'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('转换 (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('keep-original-checkbox')),
          )
          .value,
      isTrue,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });
}
