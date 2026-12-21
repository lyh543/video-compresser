import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/app.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/features/preview/preview_video_picker_page.dart';

import 'support/fake_bridge.dart';
import 'support/fake_preview.dart';
import 'support/fakes.dart';

void main() {
  testWidgets('settings entry opens the preview page and its video picker', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final bridge = FakeNativeBridge();
    final engine = FakeQueueEngine(db: db, bridge: bridge);
    final media = FakeMediaRepository([]);
    final files = FakePreviewFileStore();

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
      await tester.runAsync(db.close);
    });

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
          previewClipEncoderProvider.overrideWithValue(
            FakePreviewClipEncoder(),
          ),
          previewFileStoreProvider.overrideWithValue(files),
        ],
        child: const VideoCompressorApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('设置').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.scrollUntilVisible(
      find.text('效果预览'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('效果预览'));
    await tester.pumpAndSettle();

    expect(find.byType(PreviewVideoPickerPage), findsOneWidget);
    expect(find.text('选择视频'), findsWidgets);
  });
}
