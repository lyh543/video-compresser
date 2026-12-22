import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/app/theme.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/models/video_meta.dart';
import 'package:video_compressor/features/preview/preview_effect_page.dart';
import 'package:video_compressor/features/preview/preview_segment_page.dart';
import 'package:video_compressor/features/preview/preview_video_picker_page.dart';
import 'package:video_compressor/features/preview/preview_segment_picker.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'support/fake_bridge.dart';
import 'support/fake_preview.dart';
import 'support/fake_video_player_platform.dart';
import 'support/fakes.dart';

const _clipLabels = [
  '1/4 码率 · 3.00 Mbps',
  '1/2 码率 · 6.00 Mbps',
  '3/4 码率 · 9.00 Mbps',
  '原始 · 12.0 Mbps',
];

Finder _tile(int index) => find.byKey(ValueKey('preview-tile-$index'));

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int attempts = 100,
}) async {
  for (var i = 0; i < attempts; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Timed out waiting for $finder');
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await _scrollTo(tester, finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _dragSegmentHandle(
  WidgetTester tester, {
  required String key,
  required double deltaSeconds,
  required double totalSeconds,
}) async {
  final timeline = find.byKey(const ValueKey('preview-segment-timeline'));
  final width = tester.getSize(timeline).width;
  final trackWidth = width - PreviewSegmentPicker.timelineInset * 2;
  final handle = tester.widget<GestureDetector>(find.byKey(ValueKey(key)));
  final dx = deltaSeconds / totalSeconds * trackWidth;
  handle.onHorizontalDragStart!(DragStartDetails());
  handle.onHorizontalDragUpdate!(
    DragUpdateDetails(globalPosition: Offset.zero, delta: Offset(dx, 0)),
  );
  handle.onHorizontalDragEnd!(DragEndDetails());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('pick video -> segment -> effect -> enlarge -> back chain', (
    tester,
  ) async {
    final platform = FakeVideoPlayerPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;

    final bridge = FakeNativeBridge()
      ..metadata = const VideoMeta(
        durationMs: 12000,
        width: 1920,
        height: 1080,
        bitrate: 12000000,
        frameRate: 30,
        codec: 'video/avc',
      );
    final media = FakeMediaRepository([
      VideoItem(
        id: 'video-1',
        path: '/fake/sample.mp4',
        title: 'sample.mp4',
        durationMs: 12000,
        width: 1920,
        height: 1080,
        sizeBytes: 18000000,
        createdAt: DateTime(2026, 1, 1),
      ),
    ]);
    final encoder = FakePreviewClipEncoder();
    final files = FakePreviewFileStore();

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await platform.close();
      VideoPlayerPlatform.instance = previous;
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeCountProvider.overrideWith((ref) => Stream<int>.value(0)),
          nativeBridgeProvider.overrideWithValue(bridge),
          mediaRepositoryProvider.overrideWithValue(media),
          appPermissionsProvider.overrideWithValue(
            FakePermissions(bridge: bridge),
          ),
          previewClipEncoderProvider.overrideWithValue(encoder),
          previewFileStoreProvider.overrideWithValue(files),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const PreviewVideoPickerPage(),
        ),
      ),
    );

    await tester.pump();
    await _pumpUntil(tester, find.text('sample.mp4'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('sample.mp4'));
    await tester.pump();
    await _pumpUntil(tester, find.text('选择片段'));
    await tester.pumpAndSettle();
    expect(find.byType(PreviewSegmentPage), findsOneWidget);
    expect(find.byType(PreviewVideoPickerPage), findsNothing);
    expect(find.widgetWithText(AppBar, '选择片段'), findsOneWidget);

    expect(find.text('5 秒'), findsOneWidget);
    expect(find.byKey(const ValueKey('preview-segment-play')), findsOneWidget);
    await _scrollTo(
      tester,
      find.byKey(const ValueKey('preview-segment-timeline')),
    );
    await _dragSegmentHandle(
      tester,
      key: 'preview-segment-start-handle',
      deltaSeconds: 2,
      totalSeconds: 12,
    );
    await _dragSegmentHandle(
      tester,
      key: 'preview-segment-end-handle',
      deltaSeconds: 7,
      totalSeconds: 12,
    );
    expect(find.text('10 秒'), findsOneWidget);
    expect(find.text('起点 00:02'), findsOneWidget);
    expect(find.text('结束 00:12'), findsOneWidget);

    await _scrollTo(tester, find.text('目标 3.00 Mbps'));
    expect(find.text('目标 3.00 Mbps'), findsOneWidget);
    expect(find.text('目标 6.00 Mbps'), findsOneWidget);
    expect(find.text('目标 9.00 Mbps'), findsOneWidget);

    await _tapVisible(tester, find.text('生成预览'));
    await _pumpUntil(tester, find.text(_clipLabels.last));

    await tester.pumpAndSettle();
    expect(find.byType(PreviewEffectPage), findsOneWidget);

    final sidePanel = find.byKey(const ValueKey('preview-side-panel'));
    final gridArea = find.byKey(const ValueKey('preview-grid-area'));
    expect(sidePanel, findsOneWidget);
    expect(gridArea, findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('更改片段'), findsNothing);
    expect(
      find.descendant(of: sidePanel, matching: find.text('效果预览')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sidePanel, matching: find.byType(Slider)),
      findsOneWidget,
    );
    for (var i = 0; i < 4; i++) {
      expect(find.descendant(of: gridArea, matching: _tile(i)), findsOneWidget);
    }
    final sideWidth = tester.getSize(sidePanel).width;
    final gridWidth = tester.getSize(gridArea).width;
    expect(sideWidth / (sideWidth + gridWidth), closeTo(0.25, 0.001));
    expect(gridWidth / (sideWidth + gridWidth), closeTo(0.75, 0.001));

    expect(encoder.jobs, hasLength(3));
    expect(encoder.jobs.map((job) => job.targetBitrate), [
      3000000,
      6000000,
      9000000,
    ]);
    expect(encoder.jobs.map((job) => job.startMs), everyElement(2000));
    expect(encoder.jobs.map((job) => job.durationMs), everyElement(10000));
    expect(encoder.jobs.map((job) => job.meta.frameRate), everyElement(30));
    expect(files.sessions, 1);

    for (final label in _clipLabels) {
      expect(find.text(label), findsOneWidget);
    }
    expect(_tile(0), findsOneWidget);
    expect(_tile(1), findsOneWidget);
    expect(_tile(2), findsOneWidget);
    expect(_tile(3), findsOneWidget);

    expect(find.byType(Hero), findsNWidgets(4));

    final p0 = tester.getTopLeft(_tile(0));
    final p1 = tester.getTopLeft(_tile(1));
    final p2 = tester.getTopLeft(_tile(2));
    final p3 = tester.getTopLeft(_tile(3));
    expect(p0.dx, lessThan(p1.dx));
    expect(p0.dy, equals(p1.dy));
    expect(p2.dx, equals(p0.dx));
    expect(p2.dy, greaterThan(p0.dy));
    expect(p3.dx, greaterThan(p2.dx));
    expect(p3.dy, equals(p2.dy));

    await tester.tap(find.byTooltip('播放'));
    await tester.pump();
    await _pumpUntil(tester, find.byTooltip('暂停'));
    expect(platform.playingPlayers, hasLength(4));

    // Enlarging one tile must not pause the other three players.
    await tester.tap(_tile(0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byTooltip('返回四格'), findsOneWidget);
    expect(_tile(1), findsNothing);
    expect(platform.playingPlayers, hasLength(4));

    final enlargedSide = find.byKey(
      const ValueKey('preview-enlarged-side-panel'),
    );
    final enlargedVideo = find.byKey(
      const ValueKey('preview-enlarged-video-area'),
    );
    expect(enlargedSide, findsOneWidget);
    expect(enlargedVideo, findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(
      find.descendant(of: enlargedSide, matching: find.text(_clipLabels[0])),
      findsOneWidget,
    );
    expect(
      find.descendant(of: enlargedSide, matching: find.byType(Slider)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: enlargedSide, matching: find.byTooltip('返回四格')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: enlargedVideo, matching: find.byType(Hero)),
      findsOneWidget,
    );
    final enlargedSideWidth = tester.getSize(enlargedSide).width;
    final enlargedVideoWidth = tester.getSize(enlargedVideo).width;
    expect(
      enlargedSideWidth / (enlargedSideWidth + enlargedVideoWidth),
      closeTo(0.25, 0.001),
    );
    expect(
      enlargedVideoWidth / (enlargedSideWidth + enlargedVideoWidth),
      closeTo(0.75, 0.001),
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_tile(0), findsOneWidget);
    expect(_tile(1), findsOneWidget);
    expect(_tile(2), findsOneWidget);
    expect(_tile(3), findsOneWidget);
    expect(find.byTooltip('返回四格'), findsNothing);
    expect(platform.playingPlayers, hasLength(4));

    await tester.tap(find.byTooltip('暂停'));
    await tester.pump();
    await _pumpUntil(tester, find.byTooltip('播放'));
    expect(platform.playingPlayers, isEmpty);
    await tester.pumpAndSettle();

    // The first back on the effect page only asks for confirmation.
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(PreviewEffectPage), findsOneWidget);
    expect(find.text('再按一次返回上个页面'), findsOneWidget);

    // The second back returns to the segment page.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PreviewEffectPage), findsNothing);
    expect(find.byType(PreviewSegmentPage), findsOneWidget);
    expect(find.widgetWithText(AppBar, '选择片段'), findsOneWidget);

    // Back from the segment page returns to the video picker.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PreviewSegmentPage), findsNothing);
    expect(find.byType(PreviewVideoPickerPage), findsOneWidget);
    expect(find.widgetWithText(AppBar, '选择视频'), findsOneWidget);
  });

  testWidgets(
    'portrait video locks the page orientation and portrait container',
    (tester) async {
      final platform = FakeVideoPlayerPlatform();
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = platform;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final orientationCalls = <List<Object?>>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientationCalls.add(List<Object?>.from(call.arguments as List));
        }
        return null;
      });

      final bridge = FakeNativeBridge()
        ..metadata = const VideoMeta(
          durationMs: 12000,
          width: 1080,
          height: 1920,
          bitrate: 12000000,
          frameRate: 30,
          codec: 'video/avc',
        );
      final media = FakeMediaRepository([
        VideoItem(
          id: 'video-portrait',
          path: '/fake/portrait.mp4',
          title: 'portrait.mp4',
          durationMs: 12000,
          width: 1080,
          height: 1920,
          sizeBytes: 18000000,
          createdAt: DateTime(2026, 1, 1),
        ),
      ]);
      final encoder = FakePreviewClipEncoder();
      final files = FakePreviewFileStore();

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(480, 900);

      addTearDown(() async {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await platform.close();
        VideoPlayerPlatform.instance = previous;
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeCountProvider.overrideWith((ref) => Stream<int>.value(0)),
            nativeBridgeProvider.overrideWithValue(bridge),
            mediaRepositoryProvider.overrideWithValue(media),
            appPermissionsProvider.overrideWithValue(
              FakePermissions(bridge: bridge),
            ),
            previewClipEncoderProvider.overrideWithValue(encoder),
            previewFileStoreProvider.overrideWithValue(files),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const PreviewVideoPickerPage(),
          ),
        ),
      );

      await tester.pump();
      await _pumpUntil(tester, find.text('portrait.mp4'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('portrait.mp4'));
      await tester.pump();
      await _pumpUntil(tester, find.text('选择片段'));
      await tester.pumpAndSettle();
      expect(find.byType(PreviewSegmentPage), findsOneWidget);
      expect(find.byType(PreviewVideoPickerPage), findsNothing);
      expect(find.widgetWithText(AppBar, '选择片段'), findsOneWidget);

      expect(
        orientationCalls.any(
          (arguments) =>
              arguments.length == 1 &&
              arguments.single == 'DeviceOrientation.portraitUp',
        ),
        isTrue,
      );
      final picker = tester.widget<PreviewSegmentPicker>(
        find.byType(PreviewSegmentPicker),
      );
      expect(picker.aspectRatio, closeTo(1080 / 1920, 0.001));

      await _tapVisible(tester, find.text('生成预览'));
      await _pumpUntil(tester, find.text('原始 · 12.0 Mbps'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('preview-side-panel')), findsNothing);
      expect(find.widgetWithText(AppBar, '效果预览'), findsOneWidget);
      expect(find.text('更改片段'), findsNothing);
      for (var i = 0; i < 4; i++) {
        final size = tester.getSize(_tile(i));
        expect(
          size.height,
          greaterThan(size.width),
          reason: 'portrait videos should keep portrait containers',
        );
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(orientationCalls.last, isEmpty);
      await tester.pump();
    },
  );

  testWidgets('failed clip can be retried on its own', (tester) async {
    final platform = FakeVideoPlayerPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;

    final bridge = FakeNativeBridge()
      ..metadata = const VideoMeta(
        durationMs: 12000,
        width: 1920,
        height: 1080,
        bitrate: 12000000,
        frameRate: 30,
        codec: 'video/avc',
      );
    final media = FakeMediaRepository([
      VideoItem(
        id: 'video-1',
        path: '/fake/sample.mp4',
        title: 'sample.mp4',
        durationMs: 12000,
        width: 1920,
        height: 1080,
        sizeBytes: 18000000,
        createdAt: DateTime(2026, 1, 1),
      ),
    ]);
    final encoder = FakePreviewClipEncoder()..failNext = true;
    final files = FakePreviewFileStore();

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await platform.close();
      VideoPlayerPlatform.instance = previous;
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeCountProvider.overrideWith((ref) => Stream<int>.value(0)),
          nativeBridgeProvider.overrideWithValue(bridge),
          mediaRepositoryProvider.overrideWithValue(media),
          appPermissionsProvider.overrideWithValue(
            FakePermissions(bridge: bridge),
          ),
          previewClipEncoderProvider.overrideWithValue(encoder),
          previewFileStoreProvider.overrideWithValue(files),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const PreviewVideoPickerPage(),
        ),
      ),
    );

    await tester.pump();
    await _pumpUntil(tester, find.text('sample.mp4'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('sample.mp4'));
    await tester.pump();
    await _pumpUntil(tester, find.text('选择片段'));
    await tester.pumpAndSettle();
    expect(find.byType(PreviewSegmentPage), findsOneWidget);
    expect(find.byType(PreviewVideoPickerPage), findsNothing);
    expect(find.widgetWithText(AppBar, '选择片段'), findsOneWidget);

    await _tapVisible(tester, find.text('生成预览'));
    await _pumpUntil(tester, find.text('模拟编码失败'));

    expect(find.text('重试失败项 (1)'), findsOneWidget);
    expect(find.text(_clipLabels.last), findsNothing);

    await _tapVisible(tester, find.text('重试失败项 (1)'));
    await _pumpUntil(tester, find.text(_clipLabels.last));
    expect(find.byType(PreviewEffectPage), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-side-panel')),
        matching: find.text('效果预览'),
      ),
      findsOneWidget,
    );

    expect(encoder.jobs, hasLength(4));
    expect(encoder.jobs.last.targetBitrate, 3000000);
    expect(find.byTooltip('播放'), findsOneWidget);
  });
}
