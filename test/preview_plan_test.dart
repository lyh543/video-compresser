import 'package:flutter_test/flutter_test.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/models/video_meta.dart';
import 'package:video_compressor/core/preview/preview_plan.dart';

VideoItem item({
  int durationMs = 10000,
  int sizeBytes = 1250000,
  int width = 1920,
  int height = 1080,
}) {
  return VideoItem(
    id: 'video-1',
    path: '/fake/video.mp4',
    title: 'video.mp4',
    durationMs: durationMs,
    width: width,
    height: height,
    sizeBytes: sizeBytes,
  );
}

void main() {
  test('video metadata parses frame rate', () {
    final meta = VideoMeta.fromMap({
      'durationMs': 1000,
      'width': 1920,
      'height': 1080,
      'frameRate': 29.97,
    });
    expect(meta.frameRate, 29.97);
    expect(
      VideoMeta.fromMap({'durationMs': 1000, 'frameRate': 0}).frameRate,
      isNull,
    );
  });

  test('three preview rates are derived from the source bitrate', () {
    final rates = buildPreviewRates(12000000);
    expect(rates.map((rate) => rate.label), ['1/4', '1/2', '3/4']);
    expect(rates.map((rate) => rate.bitrate), [3000000, 6000000, 9000000]);
  });

  test('preview bitrate has a positive floor', () {
    final rates = buildPreviewRates(1000);
    expect(rates.map((rate) => rate.bitrate), everyElement(kPreviewMinBitrate));
  });

  test(
    'source bitrate prefers metadata and falls back to the size estimate',
    () {
      final video = item(durationMs: 10000, sizeBytes: 1250000);
      expect(
        previewSourceBitrate(
          video: video,
          meta: const VideoMeta(
            durationMs: 10000,
            width: 1920,
            height: 1080,
            bitrate: 5000000,
          ),
        ),
        5000000,
      );
      expect(
        previewSourceBitrate(
          video: video,
          meta: const VideoMeta(durationMs: 10000, width: 1920, height: 1080),
        ),
        1000000,
      );
      expect(
        previewSourceBitrate(
          video: item(durationMs: 10000, sizeBytes: 0),
          meta: const VideoMeta(durationMs: 10000, width: 1920, height: 1080),
        ),
        isNull,
      );
    },
  );

  test('display aspect ratio follows rotation metadata', () {
    final video = item(width: 1920, height: 1080);
    const landscape = VideoMeta(durationMs: 1000, width: 1920, height: 1080);
    expect(
      previewDisplayAspectRatio(video: video, meta: landscape),
      closeTo(16 / 9, 0.001),
    );
    expect(previewIsLandscape(video: video, meta: landscape), isTrue);

    const rotated = VideoMeta(
      durationMs: 1000,
      width: 1920,
      height: 1080,
      rotation: 90,
    );
    expect(
      previewDisplayAspectRatio(video: video, meta: rotated),
      closeTo(1080 / 1920, 0.001),
    );
    expect(previewIsLandscape(video: video, meta: rotated), isFalse);

    expect(
      previewDisplayAspectRatio(
        video: video,
        meta: const VideoMeta(durationMs: 1000, width: 0, height: 0),
      ),
      closeTo(16 / 9, 0.001),
    );
  });

  test(
    'trim handles keep the segment in bounds and preserve the opposite edge',
    () {
      const segment = PreviewSegment(startSeconds: 2, lengthSeconds: 5);
      expect(
        resizePreviewSegmentStart(
          segment: segment,
          startSeconds: 4,
          durationSeconds: 12,
        ),
        const PreviewSegment(startSeconds: 4, lengthSeconds: 3),
      );
      expect(
        resizePreviewSegmentStart(
          segment: segment,
          startSeconds: -2,
          durationSeconds: 12,
        ),
        const PreviewSegment(startSeconds: 0, lengthSeconds: 7),
      );
      expect(
        resizePreviewSegmentEnd(
          segment: segment,
          endSeconds: 10,
          durationSeconds: 12,
        ),
        const PreviewSegment(startSeconds: 2, lengthSeconds: 8),
      );
      expect(
        resizePreviewSegmentEnd(
          segment: segment,
          endSeconds: 20,
          durationSeconds: 12,
        ),
        const PreviewSegment(startSeconds: 2, lengthSeconds: 10),
      );
    },
  );

  test(
    'moving the selected range keeps its length and stays inside the video',
    () {
      const segment = PreviewSegment(startSeconds: 2, lengthSeconds: 5);
      expect(
        movePreviewSegment(
          segment: segment,
          deltaSeconds: 3,
          durationSeconds: 12,
        ),
        const PreviewSegment(startSeconds: 5, lengthSeconds: 5),
      );
      expect(
        movePreviewSegment(
          segment: segment,
          deltaSeconds: 20,
          durationSeconds: 12,
        ),
        const PreviewSegment(startSeconds: 7, lengthSeconds: 5),
      );
    },
  );

  test('a long clip is capped at thirty seconds when resized', () {
    const segment = PreviewSegment(startSeconds: 40, lengthSeconds: 5);
    expect(
      resizePreviewSegmentStart(
        segment: segment,
        startSeconds: 0,
        durationSeconds: 60,
      ),
      const PreviewSegment(startSeconds: 15, lengthSeconds: 30),
    );
  });

  test('initial segment defaults to five seconds and fits short videos', () {
    expect(
      initialPreviewSegment(12),
      const PreviewSegment(startSeconds: 0, lengthSeconds: 5),
    );
    expect(
      initialPreviewSegment(3),
      const PreviewSegment(startSeconds: 0, lengthSeconds: 3),
    );
    expect(
      initialPreviewSegment(1),
      const PreviewSegment(startSeconds: 0, lengthSeconds: 1),
    );
    expect(initialPreviewSegment(0), isNull);
  });

  test('segment stays inside the video and the 1-30 second bounds', () {
    expect(
      clampPreviewSegment(
        startSeconds: 58,
        lengthSeconds: 5,
        durationSeconds: 60,
      ),
      const PreviewSegment(startSeconds: 55, lengthSeconds: 5),
    );
    expect(
      clampPreviewSegment(
        startSeconds: 55,
        lengthSeconds: 40,
        durationSeconds: 60,
      ),
      const PreviewSegment(startSeconds: 30, lengthSeconds: 30),
    );
    expect(
      clampPreviewSegment(
        startSeconds: 10,
        lengthSeconds: 5,
        durationSeconds: 12,
      ),
      const PreviewSegment(startSeconds: 7, lengthSeconds: 5),
    );
    expect(
      clampPreviewSegment(
        startSeconds: 0,
        lengthSeconds: 0,
        durationSeconds: 12,
      ),
      const PreviewSegment(startSeconds: 0, lengthSeconds: 1),
    );
  });

  test('duration falls back to the video item and is whole seconds', () {
    expect(
      previewDurationSeconds(
        video: item(durationMs: 12345),
        meta: const VideoMeta(durationMs: 0, width: 0, height: 0),
      ),
      12,
    );
    expect(
      previewDurationSeconds(
        video: item(durationMs: 0),
        meta: const VideoMeta(durationMs: 9999, width: 0, height: 0),
      ),
      9,
    );
  });
}
