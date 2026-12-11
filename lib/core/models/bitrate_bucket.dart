/// Resolution buckets used for default bitrate presets.
///
/// The slider ranges are proportional to the pixel count
/// (720p : 1080p : 4K = 1 : 2.25 : 9), so the same relative slider
/// position yields roughly the same bits-per-pixel ratio, i.e. similar
/// perceived quality across the three buckets.
enum BitrateBucket {
  p720('720p', 1280 * 720, 1, 8, 2),
  p1080('1080p', 1920 * 1080, 2, 18, 5),
  p2160('4K', 3840 * 2160, 9, 72, 20);

  const BitrateBucket(
    this.label,
    this.pixels,
    this.minMbps,
    this.maxMbps,
    this.defaultMbps,
  );

  final String label;
  final int pixels;
  final int minMbps;
  final int maxMbps;
  final int defaultMbps;

  String get settingKey => 'preset_$name';

  int get divisions => maxMbps - minMbps;

  static BitrateBucket forPixels(int pixels) {
    if (pixels >= 5000000) return BitrateBucket.p2160;
    if (pixels >= 1400000) return BitrateBucket.p1080;
    return BitrateBucket.p720;
  }

  /// Normalized position (0..1) for an integer Mbps value.
  double normalize(int mbps) {
    final clamped = mbps.clamp(minMbps, maxMbps);
    return (clamped - minMbps) / divisions;
  }

  /// Integer Mbps for a normalized position (0..1).
  int denormalize(double t) {
    final value = minMbps + t.clamp(0.0, 1.0) * divisions;
    return value.round().clamp(minMbps, maxMbps);
  }

  int clampMbps(int mbps) => mbps.clamp(minMbps, maxMbps);
}

/// Default preset values used before settings are loaded.
const Map<BitrateBucket, int> kDefaultPresets = {
  BitrateBucket.p720: 2,
  BitrateBucket.p1080: 5,
  BitrateBucket.p2160: 20,
};

/// All buckets in display order (small to large).
const List<BitrateBucket> kBuckets = [
  BitrateBucket.p720,
  BitrateBucket.p1080,
  BitrateBucket.p2160,
];
