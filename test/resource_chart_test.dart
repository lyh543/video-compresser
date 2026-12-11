import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/app/providers.dart';
import 'package:video_compressor/core/models/cpu_usage.dart';
import 'package:video_compressor/core/models/gpu_usage.dart';
import 'package:video_compressor/core/platform/native_bridge.dart';
import 'package:video_compressor/widgets/resource_usage_chart.dart';

class _FakeBridge extends NativeBridge {
  @override
  Future<void> resetCpuUsage() async {}

  @override
  Future<CpuUsage> cpuUsage() async {
    return const CpuUsage(scope: 'system', percent: 42);
  }

  @override
  Future<GpuUsage> gpuUsage() async => GpuUsage.unsupported;
}

void main() {
  testWidgets('resource usage card renders without starting a sampler', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ResourceUsageCard(active: false)),
        ),
      ),
    );

    expect(find.text('资源占用'), findsOneWidget);
    expect(find.text('最近 60 秒'), findsOneWidget);
    expect(find.text('CPU —'), findsOneWidget);
  });

  testWidgets('resource usage card samples CPU and marks GPU unavailable', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [nativeBridgeProvider.overrideWithValue(_FakeBridge())],
        child: const MaterialApp(
          home: Scaffold(body: ResourceUsageCard(active: true)),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(find.text('CPU 42%'), findsOneWidget);
    expect(find.text('GPU N/A'), findsOneWidget);
    expect(find.textContaining('GPU 使用率不可读'), findsOneWidget);

    // Dispose the widget so the periodic timer is cancelled.
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
