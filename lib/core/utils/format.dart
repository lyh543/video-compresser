import 'dart:math' as math;

/// Formats a duration in milliseconds as `mm:ss` or `h:mm:ss`.
String formatDuration(int milliseconds) {
  if (milliseconds <= 0) return '00:00';
  final totalSeconds = milliseconds ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// Formats a byte count using binary units.
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 || unit == 0 ? 0 : (value >= 10 ? 1 : 2);
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// Formats a bitrate in bits per second.
String formatBitrate(int? bitsPerSecond) {
  if (bitsPerSecond == null || bitsPerSecond <= 0) return '未知';
  if (bitsPerSecond >= 1000000) {
    final mbps = bitsPerSecond / 1000000;
    return '${mbps.toStringAsFixed(mbps >= 10 ? 1 : 2)} Mbps';
  }
  return '${(bitsPerSecond / 1000).round()} kbps';
}

/// Formats a frame rate, avoiding unnecessary decimal places.
String formatFrameRate(double? frameRate) {
  if (frameRate == null || frameRate <= 0) return '未知';
  final rounded = (frameRate * 100).round() / 100;
  final text = rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toStringAsFixed(2);
  return '$text fps';
}

/// Formats a speed multiplier, e.g. `1.8x`.
String formatSpeed(double? speed) {
  if (speed == null || speed <= 0) return '—';
  return '${speed.toStringAsFixed(speed >= 10 ? 0 : 1)}x';
}

/// Formats an ETA given the remaining milliseconds.
String formatEta(int? remainingMs) {
  if (remainingMs == null || remainingMs <= 0) return '—';
  final d = Duration(milliseconds: remainingMs);
  if (d.inHours >= 1) return '${d.inHours} 小时 ${d.inMinutes % 60} 分';
  if (d.inMinutes >= 1) return '${d.inMinutes} 分 ${d.inSeconds % 60} 秒';
  return '${d.inSeconds} 秒';
}

/// Shortens a file name while keeping its extension.
String shortenFileName(String name, {int maxLength = 28}) {
  if (name.length <= maxLength) return name;
  final dot = name.lastIndexOf('.');
  final extension = dot > 0 && name.length - dot <= 6
      ? name.substring(dot)
      : '';
  final stem = extension.isEmpty ? name : name.substring(0, dot);
  final keep = math.max(4, maxLength - extension.length - 1);
  return '${stem.substring(0, keep)}…$extension';
}

String fileNameWithoutExtension(String path) {
  final name = path.split(RegExp(r'[\\/]')).last;
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

String fileExtension(String path) {
  final name = path.split(RegExp(r'[\\/]')).last;
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
}

/// Rough output size estimate for a video-only re-encode plus AAC audio.
String estimateOutputSize(int targetBitsPerSecond, int durationMs) {
  final seconds = durationMs / 1000.0;
  final bytes = (targetBitsPerSecond / 8.0 + 16000) * seconds;
  return formatBytes(bytes.round());
}
