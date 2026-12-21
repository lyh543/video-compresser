import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_compressor/core/models/bitrate_bucket.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/utils/format.dart';

void main() {
  test('resolution buckets follow pixel thresholds', () {
    expect(BitrateBucket.forPixels(1280 * 720), BitrateBucket.p720);
    expect(BitrateBucket.forPixels(1920 * 1080), BitrateBucket.p1080);
    expect(BitrateBucket.forPixels(2560 * 1440), BitrateBucket.p1080);
    expect(BitrateBucket.forPixels(3840 * 2160), BitrateBucket.p2160);
  });

  test('slider ranges are proportional to pixel count', () {
    final ratio720 = BitrateBucket.p720.maxMbps;
    final ratio1080 = BitrateBucket.p1080.maxMbps;
    final ratio4k = BitrateBucket.p2160.maxMbps;
    expect(ratio1080 / ratio720, closeTo(2.25, 0.3));
    expect(ratio4k / ratio720, closeTo(9, 0.1));
  });

  test('same normalized position yields similar bits per pixel', () {
    double bpp(int mbps, int pixels) => mbps * 1000000 / (pixels * 30);
    for (final t in [0.0, 0.25, 0.5, 0.75, 1.0]) {
      final values = [
        bpp(BitrateBucket.p720.denormalize(t), BitrateBucket.p720.pixels),
        bpp(BitrateBucket.p1080.denormalize(t), BitrateBucket.p1080.pixels),
        bpp(BitrateBucket.p2160.denormalize(t), BitrateBucket.p2160.pixels),
      ];
      final min = values.reduce((a, b) => a < b ? a : b);
      final max = values.reduce((a, b) => a > b ? a : b);
      expect(max / min, lessThan(1.35));
    }
  });

  test('bitrate formatting', () {
    expect(formatBitrate(5000000), '5.00 Mbps');
    expect(formatBitrate(12000000), '12.0 Mbps');
    expect(formatBitrate(null), '未知');
  });

  test('frame rate formatting', () {
    expect(formatFrameRate(30), '30 fps');
    expect(formatFrameRate(29.97), '29.97 fps');
    expect(formatFrameRate(23.976), '23.98 fps');
    expect(formatFrameRate(null), '未知');
  });

  test('estimated bitrate falls back to size and duration', () {
    final item = VideoItem(
      id: 'a',
      path: '/tmp/a.mp4',
      title: 'a.mp4',
      durationMs: 10000,
      width: 1920,
      height: 1080,
      sizeBytes: 1250000,
    );
    // 1.25 MB over 10 s -> 1 Mbps.
    expect(item.estimatedBitrate, 1000000);
    expect(formatBitrate(item.estimatedBitrate), '1.00 Mbps');
  });

  test('library date uses the asset modification date', () async {
    final created = DateTime(2026, 1, 1).millisecondsSinceEpoch ~/ 1000;
    final modified =
        DateTime(2020, 5, 4, 3, 2, 1).millisecondsSinceEpoch ~/ 1000;
    final asset = AssetEntity(
      id: 'v1',
      typeInt: AssetType.video.index,
      width: 1920,
      height: 1080,
      title: 'v.mp4',
      createDateSecond: created,
      modifiedDateSecond: modified,
    );

    final item = await VideoItem.fromAsset(asset);

    expect(item.createdAt!.millisecondsSinceEpoch ~/ 1000, modified);
    expect(item.createdAt!.millisecondsSinceEpoch ~/ 1000, isNot(created));
  });

  test('duration and size formatting', () {
    expect(formatDuration(65000), '01:05');
    expect(formatDuration(3725000), '1:02:05');
    expect(formatBytes(1024 * 1024 * 1024), '1.00 GB');
  });
}
