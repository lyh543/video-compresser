import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/db/database.dart';
import '../../core/trash/trash_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/empty_state.dart';
import '../player/player_page.dart';

class TrashPage extends ConsumerStatefulWidget {
  const TrashPage({super.key});

  @override
  ConsumerState<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends ConsumerState<TrashPage> {
  final Set<String> _selected = {};

  bool get _selectionMode => _selected.isNotEmpty;

  void _toggle(TrashItem item) {
    setState(() {
      if (_selected.contains(item.id)) {
        _selected.remove(item.id);
      } else {
        _selected.add(item.id);
      }
    });
  }

  Future<void> _restore(List<TrashItem> allItems) async {
    final items = allItems.where((e) => _selected.contains(e.id)).toList();
    if (items.isEmpty) return;
    // Items deleted from the library have no compressed counterpart, so the
    // overwrite / keep-both choice only applies to converted originals.
    final needsMode = items.any((item) => item.convertedPath != null);
    final mode = needsMode
        ? await _showRestoreDialog(items.length)
        : RestoreMode.overwrite;
    if (mode == null || !mounted) return;

    final report = await ref.read(trashServiceProvider).restoreAll(items, mode);
    if (!mounted) return;
    setState(() => _selected.clear());
    final message = report.failed == 0
        ? '已还原 ${report.restored} 个视频'
        : '已还原 ${report.restored} 个，失败 ${report.failed} 个';
    showTransientSnackBar(
      context,
      message,
      action: report.hasFailure
          ? SnackBarAction(
              label: '详情',
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('还原失败'),
                  content: Text(report.firstError ?? '未知错误'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }

  Future<RestoreMode?> _showRestoreDialog(int count) {
    return showDialog<RestoreMode>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('还原 $count 个视频'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('请选择处理压缩后视频的方式：'),
            const SizedBox(height: 12),
            _RestoreOption(
              title: '覆盖压缩后的视频',
              subtitle: '删除压缩文件，用原视频恢复原位置',
              icon: Icons.restore,
              onTap: () => Navigator.pop(context, RestoreMode.overwrite),
            ),
            const SizedBox(height: 8),
            _RestoreOption(
              title: '保留两者',
              subtitle: '原视频恢复原位置，压缩文件重命名保留',
              icon: Icons.copy_all_outlined,
              onTap: () => Navigator.pop(context, RestoreMode.keepBoth),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trashAsync = ref.watch(trashItemsProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        leading: _selectionMode
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _selected.clear()),
              )
            : null,
        title: Text(_selectionMode ? '已选 ${_selected.length} 个' : '回收站'),
        actions: [
          if (_selectionMode)
            IconButton(
              tooltip: '全选',
              onPressed: () {
                final items = trashAsync.value ?? const <TrashItem>[];
                setState(() => _selected.addAll(items.map((e) => e.id)));
              },
              icon: const Icon(Icons.select_all),
            ),
        ],
      ),
      body: trashAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => EmptyState(
          icon: Icons.error_outline,
          title: '加载失败',
          subtitle: '$error',
        ),
        data: (items) {
          if (items.isEmpty) {
            return const EmptyState(
              icon: Icons.delete_outline,
              title: '回收站是空的',
              subtitle: '删除的视频和转换前的原视频会出现在这里',
            );
          }
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 120),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 360,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 16 / 11,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final selected = _selected.contains(item.id);
              return _TrashTile(
                item: item,
                selected: selected,
                selectionMode: _selectionMode,
                onTap: () {
                  if (_selectionMode) {
                    _toggle(item);
                  } else {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (context) => PlayerPage(
                          path: item.trashPath,
                          title: item.displayName,
                        ),
                      ),
                    );
                  }
                },
                onToggle: () => _toggle(item),
              );
            },
          );
        },
      ),
      bottomNavigationBar: _selectionMode
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  border: Border(top: BorderSide(color: scheme.outlineVariant)),
                ),
                child: FilledButton.icon(
                  onPressed: () {
                    final items = trashAsync.value ?? const <TrashItem>[];
                    _restore(items);
                  },
                  icon: const Icon(Icons.restore),
                  label: Text('还原 (${_selected.length})'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
            )
          : null,
    );
  }
}

class _TrashTile extends StatelessWidget {
  const _TrashTile({
    required this.item,
    required this.selected,
    required this.selectionMode,
    required this.onTap,
    required this.onToggle,
  });

  final TrashItem item;
  final bool selected;
  final bool selectionMode;
  final VoidCallback onTap;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Material(
        color: scheme.surfaceContainerHighest,
        child: InkWell(
          onTap: onTap,
          onLongPress: onToggle,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (item.thumbPath == null)
                Center(
                  child: Icon(
                    Icons.movie_outlined,
                    color: scheme.onSurfaceVariant,
                    size: 32,
                  ),
                )
              else
                Image.file(
                  File(item.thumbPath!),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (context, error, stack) => Center(
                    child: Icon(
                      Icons.movie_outlined,
                      color: scheme.onSurfaceVariant,
                      size: 32,
                    ),
                  ),
                ),
              if (selected)
                Container(color: scheme.primary.withValues(alpha: 0.28)),
              Positioned(
                right: 4,
                bottom: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    shape: BoxShape.circle,
                  ),
                  child: Checkbox(
                    value: selected,
                    onChanged: (_) => onToggle(),
                    visualDensity: VisualDensity.compact,
                    side: const BorderSide(color: Colors.white70, width: 2),
                    shape: const CircleBorder(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RestoreOption extends StatelessWidget {
  const _RestoreOption({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.bodyLarge),
                  Text(
                    subtitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
