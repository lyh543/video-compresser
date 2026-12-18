import 'package:flutter_test/flutter_test.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/queue/encoder.dart';

ConversionTask taskWith({String? codec, int targetBitrate = 3000000}) {
  return ConversionTask(
    id: 'task-1',
    mediaId: '',
    sourcePath: '/sdcard/DCIM/in.mp4',
    displayName: 'in.mp4',
    durationMs: 10000,
    sizeBytes: 1000,
    width: 1920,
    height: 1080,
    rotation: 0,
    sourceBitrate: 12000000,
    sourceCodec: codec,
    targetBitrate: targetBitrate,
    status: TaskStatus.queued,
    progress: 0,
    sortIndex: 1,
    attempt: 0,
    createdAt: DateTime(2026, 1, 1),
  );
}

void main() {
  test('zero-copy arguments enable MediaCodec hwaccel and CBR H.265', () {
    final args = FfmpegEncoder.buildArguments(
      task: taskWith(codec: 'video/avc'),
      tmpPath: '/tmp/out.mp4',
      zeroCopy: true,
      software: false,
    );
    final inputIndex = args.indexOf('-i');
    expect(args.indexOf('-hwaccel'), lessThan(inputIndex));
    expect(args.sublist(0, inputIndex), contains('mediacodec'));
    expect(args.sublist(0, inputIndex), contains('-noautorotate'));
    expect(args.sublist(0, inputIndex), isNot(contains('h264_mediacodec')));

    expect(args, containsAllInOrder(['-c:v', 'hevc_mediacodec']));
    expect(args, containsAllInOrder(['-b:v', '3000000']));
    expect(args, containsAllInOrder(['-bitrate_mode', 'cbr']));
    expect(args, containsAllInOrder(['-c:a', 'aac']));
    expect(args.last, '/tmp/out.mp4');
    expect(args, contains('-hwaccel_output_format'));
  });

  test('explicit decoder path selects the source codec wrapper', () {
    final args = FfmpegEncoder.buildArguments(
      task: taskWith(codec: 'video/avc'),
      tmpPath: '/tmp/out.mp4',
      zeroCopy: false,
      software: false,
    );
    final inputIndex = args.indexOf('-i');
    final decoderIndex = args.indexOf('h264_mediacodec');
    expect(decoderIndex, lessThan(inputIndex));
    expect(args[decoderIndex - 1], '-c:v');
    expect(args, isNot(contains('-hwaccel')));
    expect(args.sublist(0, inputIndex), contains('-noautorotate'));
    expect(args, contains('hevc_mediacodec'));
  });

  test('explicit decoder path for HEVC and AV1 sources', () {
    expect(
      FfmpegEncoder.buildArguments(
        task: taskWith(codec: 'video/hevc'),
        tmpPath: '/tmp/out.mp4',
        zeroCopy: false,
        software: false,
      ).sublist(0, 5),
      contains('hevc_mediacodec'),
    );
    expect(
      FfmpegEncoder.buildArguments(
        task: taskWith(codec: 'video/av01'),
        tmpPath: '/tmp/out.mp4',
        zeroCopy: false,
        software: false,
      ).sublist(0, 5),
      contains('av1_mediacodec'),
    );
  });

  test('unknown source codec uses no explicit input decoder', () {
    final args = FfmpegEncoder.buildArguments(
      task: taskWith(codec: 'video/unknown'),
      tmpPath: '/tmp/out.mp4',
      zeroCopy: false,
      software: false,
    );
    final inputIndex = args.indexOf('-i');
    expect(args.sublist(0, inputIndex), isNot(contains('-c:v')));
  });

  test('software path uses libx265 without MediaCodec options', () {
    final args = FfmpegEncoder.buildArguments(
      task: taskWith(codec: 'video/avc'),
      tmpPath: '/tmp/out.mp4',
      zeroCopy: false,
      software: true,
    );
    final inputIndex = args.indexOf('-i');
    expect(args.sublist(0, inputIndex), isNot(contains('-hwaccel')));
    expect(args.sublist(0, inputIndex), isNot(contains('-c:v')));
    expect(args.sublist(0, inputIndex), contains('-noautorotate'));
    expect(args, containsAllInOrder(['-c:v', 'libx265']));
    expect(args, containsAllInOrder(['-preset', 'ultrafast']));
    expect(args, isNot(contains('hevc_mediacodec')));
    expect(args, isNot(contains('-bitrate_mode')));
    expect(args, containsAllInOrder(['-b:v', '3000000']));
  });

  test('rotation metadata is restored with a stream copy pass', () {
    expect(FfmpegEncoder.rotationMetadataValue(0), isNull);
    expect(FfmpegEncoder.rotationMetadataValue(360), isNull);
    expect(FfmpegEncoder.rotationMetadataValue(90), 270);
    expect(FfmpegEncoder.rotationMetadataValue(180), 180);
    expect(FfmpegEncoder.rotationMetadataValue(270), 90);

    final args = FfmpegEncoder.buildRotationArguments(
      inputPath: '/tmp/out.mp4',
      outputPath: '/tmp/out.rotate.mp4',
      rotation: 90,
    );
    final inputIndex = args.indexOf('-i');
    expect(
      args.sublist(0, inputIndex),
      containsAllInOrder(['-display_rotation', '270']),
    );
    expect(args, containsAllInOrder(['-map', '0']));
    expect(args, containsAllInOrder(['-c', 'copy']));
    expect(args.last, '/tmp/out.rotate.mp4');
  });

  test('decoder mapping covers common Android codecs', () {
    expect(FfmpegEncoder.decoderFor('video/avc'), 'h264_mediacodec');
    expect(FfmpegEncoder.decoderFor('video/hevc'), 'hevc_mediacodec');
    expect(FfmpegEncoder.decoderFor('video/av01'), 'av1_mediacodec');
    expect(FfmpegEncoder.decoderFor('video/x-vnd.on2.vp9'), 'vp9_mediacodec');
    expect(FfmpegEncoder.decoderFor('video/mp4v-es'), 'mpeg4_mediacodec');
    expect(FfmpegEncoder.decoderFor(null), isNull);
    expect(FfmpegEncoder.decoderFor('video/unknown'), isNull);
  });
}
