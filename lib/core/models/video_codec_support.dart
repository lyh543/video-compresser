/// Hardware video codec capability reported by MediaCodecList.
class VideoCodecSupport {
  const VideoCodecSupport({
    required this.hardwareHevcEncoder,
    required this.hardwareHevcDecoder,
  });

  /// Whether the device exposes a hardware-accelerated HEVC encoder.
  final bool hardwareHevcEncoder;

  /// Whether the device exposes a hardware-accelerated HEVC decoder.
  final bool hardwareHevcDecoder;

  /// The hardware pipeline is only used when both sides are available;
  /// otherwise the app falls back to software decoding and encoding.
  bool get hasHardwareHevc => hardwareHevcEncoder && hardwareHevcDecoder;

  static const VideoCodecSupport softwareOnly = VideoCodecSupport(
    hardwareHevcEncoder: false,
    hardwareHevcDecoder: false,
  );

  static const VideoCodecSupport hardware = VideoCodecSupport(
    hardwareHevcEncoder: true,
    hardwareHevcDecoder: true,
  );

  factory VideoCodecSupport.fromMap(Map<dynamic, dynamic> map) {
    return VideoCodecSupport(
      hardwareHevcEncoder: map['hardwareHevcEncoder'] as bool? ?? false,
      hardwareHevcDecoder: map['hardwareHevcDecoder'] as bool? ?? false,
    );
  }
}
