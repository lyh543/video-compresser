import 'package:drift/native.dart';
import 'package:flutter/services.dart';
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
  testWidgets('back exits only after two presses', (tester) async {
    final platformCalls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call.method);
      return null;
    });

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

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('再按一次返回键退出应用'), findsOneWidget);
    expect(platformCalls.contains('SystemNavigator.pop'), isFalse);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(platformCalls.contains('SystemNavigator.pop'), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('back exits library selection before asking to quit', (
    tester,
  ) async {
    final platformCalls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call.method);
      return null;
    });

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

    await tester.tap(find.text('a.mp4'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已选 1 个'), findsOneWidget);

    // The first back only leaves selection mode.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('已选 1 个'), findsNothing);
    expect(find.text('再按一次返回键退出应用'), findsNothing);
    expect(platformCalls.contains('SystemNavigator.pop'), isFalse);

    // The next back starts the double-press-to-exit flow.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('再按一次返回键退出应用'), findsOneWidget);
    expect(platformCalls.contains('SystemNavigator.pop'), isFalse);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(platformCalls.contains('SystemNavigator.pop'), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
}
