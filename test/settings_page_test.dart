import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/app.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/settings/settings_repository.dart';

import 'support/fake_bridge.dart';
import 'support/fakes.dart';

void main() {
  testWidgets('keep-original option defaults to overwrite and persists', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final bridge = FakeNativeBridge();
    final engine = FakeQueueEngine(db: db, bridge: bridge);
    final media = FakeMediaRepository([]);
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

    await tester.tap(find.text('设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('转换完成后'), findsOneWidget);
    expect(find.text('覆盖掉原视频'), findsOneWidget);
    expect(find.text('保留原视频'), findsOneWidget);
    var segmented = tester.widget<SegmentedButton<bool>>(
      find.byType(SegmentedButton<bool>),
    );
    expect(segmented.selected, {false});
    expect(
      await tester.runAsync(() => SettingsRepository(db).loadKeepOriginal()),
      false,
    );

    await tester.scrollUntilVisible(
      find.text('保留原视频'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.text('保留原视频'));
    await tester.pump(const Duration(milliseconds: 200));
    segmented = tester.widget<SegmentedButton<bool>>(
      find.byType(SegmentedButton<bool>),
    );
    expect(segmented.selected, {true});
    expect(
      await tester.runAsync(() => SettingsRepository(db).loadKeepOriginal()),
      true,
    );

    await tester.tap(find.text('覆盖掉原视频'));
    await tester.pump(const Duration(milliseconds: 200));
    segmented = tester.widget<SegmentedButton<bool>>(
      find.byType(SegmentedButton<bool>),
    );
    expect(segmented.selected, {false});
    expect(
      await tester.runAsync(() => SettingsRepository(db).loadKeepOriginal()),
      false,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });
}
