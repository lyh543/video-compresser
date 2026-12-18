import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/app.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/models/video_codec_support.dart';

import 'support/fake_bridge.dart';
import 'support/fakes.dart';

Widget _app({
  required AppDatabase db,
  required FakeNativeBridge bridge,
  required FakeQueueEngine engine,
}) {
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      nativeBridgeProvider.overrideWithValue(bridge),
      appPermissionsProvider.overrideWithValue(FakePermissions(bridge: bridge)),
      queueEngineProvider.overrideWithValue(engine),
    ],
    child: const VideoCompressorApp(),
  );
}

void main() {
  testWidgets('status page shows a persistent warning in software mode', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final bridge = FakeNativeBridge()
      ..codecSupport = VideoCodecSupport.softwareOnly;
    final engine = FakeQueueEngine(db: db, bridge: bridge);
    await tester.pumpWidget(_app(db: db, bridge: bridge, engine: engine));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('状态').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('正在使用软件编解码'), findsOneWidget);
    expect(find.textContaining('当前设备没有可用的硬件 HEVC 编解码器'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });

  testWidgets('status page has no warning when hardware codecs are available', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final bridge = FakeNativeBridge();
    final engine = FakeQueueEngine(db: db, bridge: bridge);
    await tester.pumpWidget(_app(db: db, bridge: bridge, engine: engine));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('状态').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('正在使用软件编解码'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  });
}
