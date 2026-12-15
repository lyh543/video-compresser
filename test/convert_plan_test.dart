import 'package:flutter_test/flutter_test.dart';
import 'package:video_compressor/core/models/bitrate_bucket.dart';
import 'package:video_compressor/core/models/convert_plan.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/models/video_meta.dart';

VideoItem item(String path, {int width = 1920, int height = 1080}) {
  return VideoItem(
    id: path,
    path: path,
    title: 'video.mp4',
    durationMs: 10000,
    width: width,
    height: height,
    sizeBytes: 1000,
  );
}

VideoMeta meta({
  int bitrate = 12000000,
  String? codec = 'video/avc',
  bool hdr = false,
  int width = 1920,
  int height = 1080,
}) {
  return VideoMeta(
    durationMs: 10000,
    width: width,
    height: height,
    bitrate: bitrate,
    codec: codec,
    hdr: hdr,
  );
}

void main() {
  test('normal H.264 source is converted by default', () {
    expect(
      conversionSkipReason(path: '/v.mp4', meta: meta(), targetMbps: 5),
      isNull,
    );
  });

  test('HEVC with bitrate at or below target is skipped', () {
    expect(
      conversionSkipReason(
        path: '/v.mp4',
        meta: meta(bitrate: 5000000, codec: 'video/hevc'),
        targetMbps: 5,
      ),
      '已是 H.265 且码率不高于目标',
    );
  });

  test('HEVC with a higher bitrate is still converted', () {
    expect(
      conversionSkipReason(
        path: '/v.mp4',
        meta: meta(bitrate: 20000000, codec: 'video/hevc'),
        targetMbps: 5,
      ),
      isNull,
    );
  });

  test('source below target bitrate is skipped', () {
    expect(
      conversionSkipReason(
        path: '/v.mp4',
        meta: meta(bitrate: 4000000),
        targetMbps: 5,
      ),
      '源码率低于目标码率',
    );
  });

  test('HDR and missing paths are skipped with explicit reasons', () {
    expect(
      conversionSkipReason(
        path: '/v.mp4',
        meta: meta(hdr: true),
        targetMbps: 5,
      ),
      'HDR 视频暂不支持硬件转码',
    );
    expect(
      conversionSkipReason(path: '', meta: meta(), targetMbps: 5),
      '无法读取文件路径',
    );
  });

  test('unknown source bitrate does not trigger a skip', () {
    expect(
      conversionSkipReason(
        path: '/v.mp4',
        meta: VideoMeta(durationMs: 10000, width: 1920, height: 1080),
        targetMbps: 5,
      ),
      isNull,
    );
  });

  test('candidates pick the preset bucket by pixel count', () {
    final candidates = buildConversionCandidates(
      videos: [
        item('/720.mp4', width: 1280, height: 720),
        item('/1440.mp4', width: 2560, height: 1440),
        item('/4k.mp4', width: 3840, height: 2160),
      ],
      metas: [
        meta(bitrate: 3000000, width: 1280, height: 720),
        meta(bitrate: 9000000, width: 2560, height: 1440),
        meta(bitrate: 10000000, codec: 'video/hevc', width: 3840, height: 2160),
      ],
      presets: const {
        BitrateBucket.p720: 2,
        BitrateBucket.p1080: 5,
        BitrateBucket.p2160: 20,
      },
    );

    expect(candidates.map((c) => c.bucket), [
      BitrateBucket.p720,
      BitrateBucket.p1080,
      BitrateBucket.p2160,
    ]);
    expect(candidates.map((c) => c.targetMbps), [2, 5, 20]);
    expect(candidates.map((c) => c.selected), [true, true, false]);
    expect(candidates[2].skipReason, '已是 H.265 且码率不高于目标');
  });

  test('custom presets override the defaults', () {
    final candidate = buildConversionCandidates(
      videos: [item('/v.mp4')],
      metas: [meta(bitrate: 12000000)],
      presets: const {BitrateBucket.p1080: 9},
    ).single;
    expect(candidate.targetMbps, 9);
  });
}
