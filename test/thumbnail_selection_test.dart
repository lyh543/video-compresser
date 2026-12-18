import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/app.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/features/player/player_page.dart';
import 'package:video_compressor/widgets/video_thumbnail.dart';

import 'support/fake_bridge.dart';
import 'support/fakes.dart';

void main() {
  testWidgets('selecting a video preserves the thumbnail state', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final bridge = FakeNativeBridge();
    final engine = FakeQueueEngine(db: db, bridge: bridge);
    final media = FakeMediaRepository([
      VideoItem(
        id: 'v1',
        path: '/fake/a.mp4',
        title: 'a.mp4',
        durationMs: 1000,
        width: 1920,
        height: 1080,
        sizeBytes: 3,
        createdAt: DateTime(2026),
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

    final before = tester.element(find.byType(VideoThumbnail));
    final checkboxRect = tester.getRect(
      find.byKey(const ValueKey('select-v1')),
    );
    final previewRect = tester.getRect(
      find.byKey(const ValueKey('preview-v1')),
    );
    expect(checkboxRect.overlaps(previewRect), isFalse);
    expect(checkboxRect.right, lessThan(previewRect.left));

    // Long press no longer selects the video.
    await tester.longPress(find.text('a.mp4'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已选 1 个'), findsNothing);
    final thumbStateBefore = tester.state(find.byType(VideoThumbnail));

    // Tapping the text area toggles selection.
    await tester.tap(find.text('a.mp4'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已选 1 个'), findsOneWidget);
    expect(
      identical(before, tester.element(find.byType(VideoThumbnail))),
      isTrue,
    );
    expect(
      identical(thumbStateBefore, tester.state(find.byType(VideoThumbnail))),
      isTrue,
    );

    // Tapping the thumbnail checkbox toggles it back.
    await tester.tap(find.byKey(const ValueKey('select-v1')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已选 1 个'), findsNothing);
    expect(
      identical(before, tester.element(find.byType(VideoThumbnail))),
      isTrue,
    );

    // Tapping the preview image (not the checkbox) opens the player instead
    // of toggling selection.
    await tester.tap(find.byKey(const ValueKey('preview-v1')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(find.text('已选 1 个'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });
}
