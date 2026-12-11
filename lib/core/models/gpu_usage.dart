/// Result of a best-effort GPU utilisation query.
///
/// Android has no public GPU-utilisation API. Vendor sysfs nodes are readable
/// on a few devices; everywhere else [supported] is false.
class GpuUsage {
  const GpuUsage({required this.supported, this.percent, this.source});

  final bool supported;
  final double? percent;
  final String? source;

  static const GpuUsage unsupported = GpuUsage(supported: false);

  factory GpuUsage.fromMap(Map<dynamic, dynamic> map) {
    final supported = map['supported'] as bool? ?? false;
    if (!supported) return GpuUsage.unsupported;
    return GpuUsage(
      supported: true,
      percent: (map['percent'] as num?)?.toDouble(),
      source: map['source'] as String?,
    );
  }
}
