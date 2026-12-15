import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/bitrate_bucket.dart';
import '../about/about_page.dart';
import '../trash/trash_page.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage>
    with WidgetsBindingObserver {
  Map<BitrateBucket, int> _presets = Map.of(kDefaultPresets);
  bool _linkSliders = true;
  bool _keepOriginal = false;
  bool _loaded = false;
  bool _allFiles = false;
  bool _notifications = false;
  bool _batteryOptimized = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshPermissions();
  }

  Future<void> _load() async {
    final settings = ref.read(settingsRepositoryProvider);
    final presets = await settings.loadPresets();
    final link = await settings.loadLinkSliders();
    final keepOriginal = await settings.loadKeepOriginal();
    if (!mounted) return;
    setState(() {
      _presets = presets;
      _linkSliders = link;
      _keepOriginal = keepOriginal;
      _loaded = true;
    });
    await _refreshPermissions();
  }

  Future<void> _refreshPermissions() async {
    final permissions = ref.read(appPermissionsProvider);
    final allFiles = await permissions.hasAllFilesAccess();
    final notifications = await permissions.hasNotificationPermission();
    final battery = await permissions.isIgnoringBatteryOptimizations();
    if (!mounted) return;
    setState(() {
      _allFiles = allFiles;
      _notifications = notifications;
      _batteryOptimized = battery;
    });
  }

  void _onPresetChanged(BitrateBucket bucket, int mbps) {
    setState(() {
      _presets[bucket] = bucket.clampMbps(mbps);
      if (_linkSliders) {
        final t = bucket.normalize(_presets[bucket]!);
        for (final other in kBuckets) {
          if (other == bucket) continue;
          _presets[other] = other.denormalize(t);
        }
      }
    });
  }

  Future<void> _persistPresets() async {
    final settings = ref.read(settingsRepositoryProvider);
    for (final bucket in kBuckets) {
      await settings.savePreset(bucket, _presets[bucket] ?? bucket.defaultMbps);
    }
  }

  Future<void> _onLinkChanged(bool value) async {
    setState(() {
      _linkSliders = value;
      if (value) {
        final t = BitrateBucket.p1080.normalize(_presets[BitrateBucket.p1080]!);
        for (final bucket in kBuckets) {
          _presets[bucket] = bucket.denormalize(t);
        }
      }
    });
    await ref.read(settingsRepositoryProvider).saveLinkSliders(value);
    await _persistPresets();
  }

  Future<void> _onKeepOriginalChanged(bool value) async {
    setState(() => _keepOriginal = value);
    await ref.read(settingsRepositoryProvider).saveKeepOriginal(value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final trashCount = ref.watch(trashCountProvider).value ?? 0;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                _SectionTitle('转码', textTheme: textTheme, scheme: scheme),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('默认目标码率', style: textTheme.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          '滑杆量程与像素数成比例（1 : 2.25 : 9），相同位置清晰度接近',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final bucket in kBuckets)
                          _PresetSlider(
                            bucket: bucket,
                            value: _presets[bucket] ?? bucket.defaultMbps,
                            onChanged: (value) =>
                                _onPresetChanged(bucket, value),
                            onChangeEnd: (_) => _persistPresets(),
                          ),
                        const Divider(height: 20),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _linkSliders,
                          onChanged: _onLinkChanged,
                          title: const Text('三档联动'),
                          subtitle: const Text('调整任一档位时，其余档位按像素比例同步'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('转换完成后', style: textTheme.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          '保留原视频时，压缩结果会另存为「文件名_h265.mp4」',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                value: false,
                                label: Text('覆盖掉原视频'),
                              ),
                              ButtonSegment(value: true, label: Text('保留原视频')),
                            ],
                            selected: {_keepOriginal},
                            onSelectionChanged: (selection) =>
                                _onKeepOriginalChanged(selection.first),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _SectionTitle('存储', textTheme: textTheme, scheme: scheme),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.delete_outline),
                    title: const Text('回收站'),
                    subtitle: Text(
                      trashCount == 0 ? '暂无视频' : '$trashCount 个视频',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (context) => const TrashPage(),
                      ),
                    ),
                  ),
                ),
                _SectionTitle('权限', textTheme: textTheme, scheme: scheme),
                Card(
                  child: Column(
                    children: [
                      _PermissionTile(
                        icon: Icons.folder_special_outlined,
                        title: '所有文件访问',
                        subtitle: '移动原视频到回收站、写回原位置',
                        granted: _allFiles,
                        onGrant: () async {
                          await ref
                              .read(appPermissionsProvider)
                              .requestAllFilesAccess();
                          await _refreshPermissions();
                        },
                      ),
                      const Divider(height: 1, indent: 56),
                      _PermissionTile(
                        icon: Icons.notifications_outlined,
                        title: '通知',
                        subtitle: '显示常驻的转换进度通知',
                        granted: _notifications,
                        onGrant: () async {
                          await ref
                              .read(appPermissionsProvider)
                              .requestNotificationPermission();
                          await _refreshPermissions();
                        },
                      ),
                      const Divider(height: 1, indent: 56),
                      _PermissionTile(
                        icon: Icons.battery_charging_full_outlined,
                        title: '忽略电池优化',
                        subtitle: '避免后台转换被系统中断',
                        granted: _batteryOptimized,
                        onGrant: () async {
                          await ref
                              .read(appPermissionsProvider)
                              .requestIgnoreBatteryOptimizations();
                          await _refreshPermissions();
                        },
                      ),
                    ],
                  ),
                ),
                _SectionTitle('关于', textTheme: textTheme, scheme: scheme),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.info_outline),
                    title: const Text('关于应用'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (context) => const AboutPage(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _PresetSlider extends StatelessWidget {
  const _PresetSlider({
    required this.bucket,
    required this.value,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final BitrateBucket bucket;
  final int value;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          Row(
            children: [
              Text(bucket.label, style: textTheme.bodyMedium),
              const Spacer(),
              Text(
                '$value Mbps',
                style: textTheme.titleSmall?.copyWith(color: scheme.primary),
              ),
            ],
          ),
          Slider(
            value: bucket.clampMbps(value).toDouble(),
            min: bucket.minMbps.toDouble(),
            max: bucket.maxMbps.toDouble(),
            divisions: bucket.divisions,
            label: '$value Mbps',
            onChanged: (v) => onChanged(v.round()),
            onChangeEnd: (v) => onChangeEnd(v.round()),
          ),
        ],
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.granted,
    required this.onGrant,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool granted;
  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: granted
          ? Icon(Icons.check_circle, color: scheme.primary, size: 22)
          : TextButton(onPressed: onGrant, child: const Text('授权')),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(
    this.title, {
    required this.textTheme,
    required this.scheme,
  });

  final String title;
  final TextTheme textTheme;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(
        title,
        style: textTheme.labelLarge?.copyWith(color: scheme.primary),
      ),
    );
  }
}
