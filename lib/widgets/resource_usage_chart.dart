import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../core/models/gpu_usage.dart';

/// Live CPU / GPU usage chart shown at the top of the status page.
///
/// Sampling only runs while [active] is true and the app is in the foreground.
/// GPU utilisation is best-effort: Android does not expose it publicly, so on
/// most devices only the CPU line is available.
class ResourceUsageCard extends ConsumerStatefulWidget {
  const ResourceUsageCard({super.key, required this.active});

  final bool active;

  @override
  ConsumerState<ResourceUsageCard> createState() => _ResourceUsageCardState();
}

class _UsageSample {
  const _UsageSample({required this.cpu, this.gpu});

  final double? cpu;
  final double? gpu;
}

class _ResourceUsageCardState extends ConsumerState<ResourceUsageCard>
    with WidgetsBindingObserver {
  static const int _capacity = 60;

  final List<_UsageSample> _samples = [];

  Timer? _timer;
  bool _sampling = false;
  bool _gpuSupported = true;
  String _cpuScope = 'system';
  DateTime? _lastSampleAt;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant ResourceUsageCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _start();
    } else {
      _stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _stop();
    } else if (state == AppLifecycleState.resumed && widget.active) {
      _start();
    }
  }

  @override
  void dispose() {
    _stop();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _start() {
    if (_timer != null) return;
    _generation++;
    if (_samples.isNotEmpty &&
        _lastSampleAt != null &&
        DateTime.now().difference(_lastSampleAt!) >
            const Duration(seconds: 5)) {
      _samples.clear();
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _sample());
    // Prime /proc/stat, then take a second reading shortly after so the first
    // value appears without waiting a full second.
    final generation = _generation;
    unawaited(_prime(generation));
  }

  Future<void> _prime(int generation) async {
    await ref.read(nativeBridgeProvider).resetCpuUsage();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted || generation != _generation) return;
    await _sample();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _generation++;
  }

  Future<void> _sample() async {
    if (_sampling || !mounted) return;
    _sampling = true;
    try {
      final bridge = ref.read(nativeBridgeProvider);
      final cpu = await bridge.cpuUsage();
      GpuUsage? gpu;
      if (_gpuSupported) {
        gpu = await bridge.gpuUsage();
        if (!gpu.supported) _gpuSupported = false;
      }
      if (!mounted) return;
      setState(() {
        _cpuScope = cpu.scope;
        _samples.add(_UsageSample(cpu: cpu.percent, gpu: gpu?.percent));
        while (_samples.length > _capacity) {
          _samples.removeAt(0);
        }
        _lastSampleAt = DateTime.now();
      });
    } finally {
      _sampling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final latest = _samples.isEmpty ? null : _samples.last;
    final cpuText = latest?.cpu == null
        ? 'CPU —'
        : 'CPU ${latest!.cpu!.toStringAsFixed(0)}%';
    final gpuText = !_gpuSupported
        ? 'GPU N/A'
        : latest?.gpu == null
        ? 'GPU —'
        : 'GPU ${latest!.gpu!.toStringAsFixed(0)}%';
    final notes = [
      if (_cpuScope == 'app') '系统限制：CPU 仅统计本应用进程',
      if (!_gpuSupported) 'GPU 使用率不可读',
    ].join('；');
    final noteText = notes.isEmpty ? null : '$notes。';

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('资源占用', style: textTheme.titleSmall),
                const SizedBox(width: 6),
                if (!_gpuSupported)
                  Tooltip(
                    message:
                        'Android 未向普通应用开放 GPU 使用率，当前设备无法读取（通常需要 root 或系统权限）',
                    child: Icon(
                      Icons.info_outline,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                const Spacer(),
                Text(
                  '最近 60 秒',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _Legend(color: scheme.primary, label: cpuText),
                const SizedBox(width: 16),
                _Legend(
                  color: _gpuSupported ? scheme.tertiary : scheme.outline,
                  label: gpuText,
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 104,
              width: double.infinity,
              child: CustomPaint(
                painter: _UsageChartPainter(
                  samples: List<_UsageSample>.of(_samples),
                  capacity: _capacity,
                  cpuColor: scheme.primary,
                  gpuColor: scheme.tertiary,
                  gridColor: scheme.outlineVariant,
                  labelColor: scheme.onSurfaceVariant,
                  showGpu: _gpuSupported,
                  labelStyle:
                      textTheme.labelSmall ?? const TextStyle(fontSize: 10),
                ),
              ),
            ),
            if (noteText != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  noteText,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _UsageChartPainter extends CustomPainter {
  _UsageChartPainter({
    required this.samples,
    required this.capacity,
    required this.cpuColor,
    required this.gpuColor,
    required this.gridColor,
    required this.labelColor,
    required this.showGpu,
    required this.labelStyle,
  });

  final List<_UsageSample> samples;
  final int capacity;
  final Color cpuColor;
  final Color gpuColor;
  final Color gridColor;
  final Color labelColor;
  final bool showGpu;
  final TextStyle labelStyle;

  static const double _left = 30;
  static const double _right = 4;
  static const double _top = 8;
  static const double _bottom = 8;

  @override
  void paint(Canvas canvas, Size size) {
    final width = math.max(0.0, size.width - _left - _right);
    final height = math.max(0.0, size.height - _top - _bottom);
    if (width <= 0 || height <= 0) return;

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.55)
      ..strokeWidth = 1;

    for (final value in [0, 50, 100]) {
      final y = _top + height * (1 - value / 100);
      canvas.drawLine(Offset(_left, y), Offset(_left + width, y), gridPaint);
      _paintLabel(canvas, '$value%', Offset(0, y - 6));
    }

    if (samples.isEmpty) {
      _paintCentered(canvas, size, '采样中…');
      return;
    }

    _paintSeries(
      canvas,
      width,
      height,
      selector: (sample) => sample.cpu,
      color: cpuColor,
    );
    if (showGpu) {
      _paintSeries(
        canvas,
        width,
        height,
        selector: (sample) => sample.gpu,
        color: gpuColor,
      );
    }

    // Emphasize the newest point.
    final last = samples.last;
    if (last.cpu != null) {
      _paintDot(canvas, width, height, samples.length - 1, last.cpu!, cpuColor);
    }
    if (showGpu && last.gpu != null) {
      _paintDot(canvas, width, height, samples.length - 1, last.gpu!, gpuColor);
    }
  }

  void _paintSeries(
    Canvas canvas,
    double width,
    double height, {
    required double? Function(_UsageSample) selector,
    required Color color,
  }) {
    final path = Path();
    var started = false;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final offset = capacity - samples.length;
    for (var i = 0; i < samples.length; i++) {
      final value = selector(samples[i]);
      if (value == null) {
        started = false;
        continue;
      }
      final x = _left + width * (offset + i) / (capacity - 1);
      final y = _top + height * (1 - value.clamp(0.0, 100.0) / 100);
      if (!started) {
        path.moveTo(x, y);
        started = true;
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  void _paintDot(
    Canvas canvas,
    double width,
    double height,
    int index,
    double value,
    Color color,
  ) {
    final offset = capacity - samples.length;
    final x = _left + width * (offset + index) / (capacity - 1);
    final y = _top + height * (1 - value.clamp(0.0, 100.0) / 100);
    canvas.drawCircle(Offset(x, y), 3, Paint()..color = color);
  }

  void _paintLabel(Canvas canvas, String text, Offset offset) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: labelStyle.copyWith(color: labelColor),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  void _paintCentered(Canvas canvas, Size size, String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: labelStyle.copyWith(color: labelColor),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      Offset(
        (size.width - painter.width) / 2,
        (size.height - painter.height) / 2,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _UsageChartPainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.showGpu != showGpu ||
        oldDelegate.cpuColor != cpuColor ||
        oldDelegate.gpuColor != gpuColor;
  }
}
