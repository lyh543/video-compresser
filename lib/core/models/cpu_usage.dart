/// CPU usage sample from the native bridge.
///
/// [scope] is `system` when `/proc/stat` is readable, otherwise `app` because
/// Android 12+ denies system-wide counters to ordinary apps.
class CpuUsage {
  const CpuUsage({required this.scope, this.percent});

  final String scope;
  final double? percent;

  bool get isAppScope => scope == 'app';

  factory CpuUsage.fromMap(Map<dynamic, dynamic> map) {
    return CpuUsage(
      scope: map['scope'] as String? ?? 'system',
      percent: (map['percent'] as num?)?.toDouble(),
    );
  }
}
