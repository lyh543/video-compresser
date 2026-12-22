import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../app/providers.dart';
import '../../core/models/video_item.dart';
import '../../core/models/video_meta.dart';
import '../../core/queue/queue_engine.dart';
import '../../core/utils/format.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/video_thumbnail.dart';
import '../convert/convert_sheet.dart';
import '../player/player_page.dart';

enum _SelectionMenuAction { openWith, openDirectory, selectAll }

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => LibraryPageState();
}

class LibraryPageState extends ConsumerState<LibraryPage>
    with WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();

  PermissionState? _permission;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 0;
  String? _error;
  final List<VideoItem> _items = [];
  final Set<String> _selected = {};
  bool _selectionMode = false;
  bool _allFilesGranted = true;
  bool _notificationsGranted = true;
  bool _busy = false;
  bool _silentRefreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionFlags();
      unawaited(_silentRefresh());
    }
  }

  Future<void> _bootstrap() async {
    final permissions = ref.read(appPermissionsProvider);
    var permission = await permissions.mediaPermissionState();
    if (permission == PermissionState.notDetermined) {
      permission = await permissions.requestMediaPermission();
    }
    if (!mounted) return;
    setState(() => _permission = permission);
    if (permission.hasAccess) {
      await _reload();
    }
    await _refreshPermissionFlags();
  }

  Future<void> _refreshPermissionFlags() async {
    final permissions = ref.read(appPermissionsProvider);
    final allFiles = await permissions.hasAllFilesAccess();
    final notifications = await permissions.hasNotificationPermission();
    if (!mounted) return;
    final shouldReload =
        _permission != null &&
        _permission!.hasAccess &&
        _items.isEmpty &&
        !_loading;
    setState(() {
      _allFilesGranted = allFiles;
      _notificationsGranted = notifications;
    });
    if (shouldReload) {
      unawaited(_reload());
    }
  }

  Future<void> _reload() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _page = 0;
      _hasMore = true;
      _items.clear();
      _selected.clear();
      _selectionMode = false;
    });
    try {
      final repository = ref.read(mediaRepositoryProvider);
      await repository.refresh();
      final items = await repository.loadVideos(page: 0, size: 40);
      if (!mounted) return;
      setState(() {
        _items.addAll(items);
        _page = 1;
        _hasMore = items.length >= 40;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  /// Refreshes page 0 without showing a loading state. The list is only
  /// replaced when the ids or the basic metadata actually changed.
  Future<void> _silentRefresh() async {
    if (_silentRefreshing || _loading || (_permission?.hasAccess != true)) {
      return;
    }
    _silentRefreshing = true;
    try {
      final repository = ref.read(mediaRepositoryProvider);
      // Drop photo_manager's cached asset path so newly scanned videos and
      // replaced files are visible to the paged query.
      await repository.refresh();
      final fresh = await repository.loadVideos(page: 0, size: 40);
      if (!mounted || fresh.isEmpty && _items.isEmpty) return;

      var changed = fresh.length != _items.length;
      if (!changed) {
        for (var i = 0; i < fresh.length; i++) {
          final a = _items[i];
          final b = fresh[i];
          if (a.id != b.id ||
              a.sizeBytes != b.sizeBytes ||
              a.durationMs != b.durationMs) {
            changed = true;
            break;
          }
        }
      }
      if (!changed) return;

      final ids = fresh.map((e) => e.id).toSet();
      setState(() {
        _items
          ..clear()
          ..addAll(fresh);
        _page = 1;
        _hasMore = fresh.length >= 40;
        _selected.removeWhere((id) => !ids.contains(id));
        if (_selected.isEmpty) _selectionMode = false;
      });
    } catch (_) {
      // Silent refresh must never surface an error.
    } finally {
      _silentRefreshing = false;
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    setState(() => _loadingMore = true);
    try {
      final items = await ref
          .read(mediaRepositoryProvider)
          .loadVideos(page: _page, size: 40);
      if (!mounted) return;
      setState(() {
        _items.addAll(items);
        _page++;
        _hasMore = items.length >= 40;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.pixels >
        _scrollController.position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  Future<void> _requestPermission() async {
    final permissions = ref.read(appPermissionsProvider);
    final state = await permissions.requestMediaPermission();
    if (!mounted) return;
    setState(() => _permission = state);
    if (state.hasAccess) {
      await _reload();
    } else {
      await permissions.openSettings();
    }
    await _refreshPermissionFlags();
  }

  Future<void> _requestAllFiles() async {
    final permissions = ref.read(appPermissionsProvider);
    final granted = await permissions.requestAllFilesAccess();
    if (!mounted) return;
    setState(() => _allFilesGranted = granted);
    if (!granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('未获得「所有文件访问」权限，无法移动原视频'),
          action: SnackBarAction(
            label: '去设置',
            onPressed: permissions.openSettings,
          ),
        ),
      );
    }
  }

  void _toggleSelection(VideoItem item) {
    setState(() {
      if (_selected.contains(item.id)) {
        _selected.remove(item.id);
      } else {
        _selected.add(item.id);
      }
      _selectionMode = _selected.isNotEmpty;
    });
  }

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selected.clear();
    });
  }

  /// Exits selection mode for a back gesture. Returns whether it was active.
  bool exitSelectionIfActive() {
    if (!_selectionMode) return false;
    _exitSelection();
    return true;
  }

  List<VideoItem> get _selectedItems =>
      _items.where((e) => _selected.contains(e.id)).toList();

  Future<void> _startConversion() async {
    if (_busy) return;
    final selected = _selectedItems;
    if (selected.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('点选视频或左上角复选框后，再点击右下角「转换」')));
      return;
    }
    if (!_allFilesGranted) {
      final granted = await ref
          .read(appPermissionsProvider)
          .requestAllFilesAccess();
      if (!mounted) return;
      setState(() => _allFilesGranted = granted);
      if (!granted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('需要「所有文件访问」权限才能移动原视频')));
        return;
      }
    }
    if (!_notificationsGranted) {
      final granted = await ref
          .read(appPermissionsProvider)
          .requestNotificationPermission();
      if (!mounted) return;
      setState(() => _notificationsGranted = granted);
    }

    setState(() => _busy = true);
    final result = await showModalBottomSheet<List<EnqueueRequest>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => ConvertSheet(videos: selected),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null || result.isEmpty) return;

    await ref.read(queueEngineProvider).enqueue(result);
    if (!mounted) return;
    _exitSelection();
    showTransientSnackBar(
      context,
      '已加入队列，开始转换',
      action: SnackBarAction(
        label: '查看',
        onPressed: () => ref.read(homeTabProvider.notifier).select(1),
      ),
    );
  }

  Future<void> _deleteSelected() async {
    final items = _selectedItems;
    if (items.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('将视频移动到回收站？'),
        content: Text('${items.length} 个视频将移入回收站，之后可以还原。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移动'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    if (!_allFilesGranted) {
      final granted = await ref
          .read(appPermissionsProvider)
          .requestAllFilesAccess();
      if (!mounted) return;
      setState(() => _allFilesGranted = granted);
      if (!granted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('需要「所有文件访问」权限才能移动到回收站')));
        return;
      }
    }

    final report = await ref.read(trashServiceProvider).moveToTrash(items);
    if (!mounted) return;
    _exitSelection();
    final message = report.failed == 0
        ? '已移动到回收站'
        : '已移动 ${report.moved} 个，失败 ${report.failed} 个';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: report.hasFailure
            ? SnackBarAction(
                label: '详情',
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('移动失败'),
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
      ),
    );
    await _reload();
  }

  Future<void> _showInfo() async {
    final items = _selectedItems;
    if (items.isEmpty) return;
    if (items.length > 1) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('已选 ${items.length} 个视频'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final video in items)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      video.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${formatDuration(video.durationMs)} · ${formatBytes(video.sizeBytes)} · ${video.resolutionLabel} · ${formatBitrate(video.estimatedBitrate)}',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
      return;
    }
    final item = items.first;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );
    VideoMeta? meta;
    try {
      meta = await ref.read(nativeBridgeProvider).videoMetadata(item.path);
    } catch (_) {
      meta = null;
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    if (meta == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法读取视频信息')));
      return;
    }
    final metaValue = meta;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _InfoRow(label: '路径', value: item.path),
              _InfoRow(
                label: '时长',
                value: formatDuration(metaValue.durationMs),
              ),
              _InfoRow(label: '大小', value: formatBytes(item.sizeBytes)),
              _InfoRow(
                label: '分辨率',
                value: '${metaValue.width} × ${metaValue.height}',
              ),
              _InfoRow(label: '编码', value: metaValue.codecLabel),
              _InfoRow(label: '码率', value: formatBitrate(metaValue.bitrate)),
              _InfoRow(label: '旋转', value: '${metaValue.rotation}°'),
              _InfoRow(label: 'HDR', value: metaValue.hdr ? '是' : '否'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _shareSelected() async {
    final items = _selectedItems;
    final paths = items
        .map((item) => item.path)
        .where((path) => path.isNotEmpty)
        .toList();
    if (paths.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法读取视频文件')));
      return;
    }
    final shared = await ref.read(nativeBridgeProvider).shareVideos(paths);
    if (!mounted || shared) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('没有可用于分享的应用')));
  }

  Future<void> _openWithSelected() async {
    final item = _singleSelectedItem;
    if (item == null) return;
    if (item.path.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法读取视频文件')));
      return;
    }
    final opened = await ref.read(nativeBridgeProvider).openWith(item.path);
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('没有可用于打开该视频的应用')));
  }

  Future<void> _openDirectorySelected() async {
    final item = _singleSelectedItem;
    if (item == null) return;
    if (item.path.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法读取视频文件')));
      return;
    }
    final opened = await ref
        .read(nativeBridgeProvider)
        .openDirectory(item.path);
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('无法打开视频所在目录')));
  }

  VideoItem? get _singleSelectedItem {
    final items = _selectedItems;
    return items.length == 1 ? items.first : null;
  }

  void _selectAll() {
    setState(() {
      _selected.addAll(_items.map((e) => e.id));
      _selectionMode = _selected.isNotEmpty;
    });
  }

  void _play(VideoItem item) {
    if (item.path.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法读取视频文件')));
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => PlayerPage(path: item.path, title: item.title),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(libraryRefreshProvider, (previous, next) {
      if (previous != next) unawaited(_silentRefresh());
    });
    ref.listen<AsyncValue<int>>(activeCountProvider, (previous, next) {
      if ((previous?.value ?? 0) > 0 && (next.value ?? 0) == 0) {
        unawaited(_silentRefresh());
      }
    });

    final permission = _permission;
    final granted = permission?.hasAccess ?? false;

    return Scaffold(
      appBar: _selectionMode
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: _exitSelection,
              ),
              title: Text('已选 ${_selected.length} 个'),
              actions: [
                IconButton(
                  tooltip: '查看信息',
                  onPressed: _selected.isNotEmpty ? _showInfo : null,
                  icon: const Icon(Icons.info_outline),
                ),
                IconButton(
                  tooltip: '分享',
                  onPressed: _selected.isNotEmpty ? _shareSelected : null,
                  icon: const Icon(Icons.share_outlined),
                ),
                IconButton(
                  tooltip: '删除',
                  onPressed: _deleteSelected,
                  icon: const Icon(Icons.delete_outline),
                ),
                PopupMenuButton<_SelectionMenuAction>(
                  tooltip: '更多',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (action) {
                    switch (action) {
                      case _SelectionMenuAction.openWith:
                        unawaited(_openWithSelected());
                      case _SelectionMenuAction.openDirectory:
                        unawaited(_openDirectorySelected());
                      case _SelectionMenuAction.selectAll:
                        _selectAll();
                    }
                  },
                  itemBuilder: (context) {
                    final single = _singleSelectedItem;
                    return [
                      PopupMenuItem<_SelectionMenuAction>(
                        value: _SelectionMenuAction.openWith,
                        enabled: single != null,
                        child: const _SelectionMenuItem(
                          icon: Icons.open_in_new,
                          label: '打开方式',
                        ),
                      ),
                      PopupMenuItem<_SelectionMenuAction>(
                        value: _SelectionMenuAction.openDirectory,
                        enabled: single != null,
                        child: const _SelectionMenuItem(
                          icon: Icons.folder_open_outlined,
                          label: '打开目录',
                        ),
                      ),
                      const PopupMenuItem<_SelectionMenuAction>(
                        value: _SelectionMenuAction.selectAll,
                        child: _SelectionMenuItem(
                          icon: Icons.select_all,
                          label: '全选',
                        ),
                      ),
                    ];
                  },
                ),
              ],
            )
          : AppBar(
              title: const Text('视频'),
              actions: [
                IconButton(
                  tooltip: '刷新',
                  onPressed: granted ? _reload : _requestPermission,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
      floatingActionButton: granted
          ? FloatingActionButton.extended(
              onPressed: _startConversion,
              icon: const Icon(Icons.play_arrow),
              label: Text(_selectionMode ? '转换 (${_selected.length})' : '转换'),
            )
          : null,
      body: !granted
          ? _PermissionView(
              denied:
                  permission == PermissionState.denied ||
                  permission == PermissionState.restricted,
              onGrant: _requestPermission,
            )
          : RefreshIndicator(
              onRefresh: _reload,
              child: Column(
                children: [
                  if (!_allFilesGranted)
                    _AllFilesBanner(onGrant: _requestAllFiles),
                  if (!_notificationsGranted)
                    _NotificationBanner(
                      onGrant: () async {
                        final ok = await ref
                            .read(appPermissionsProvider)
                            .requestNotificationPermission();
                        if (mounted) setState(() => _notificationsGranted = ok);
                      },
                    ),
                  Expanded(child: _buildList()),
                ],
              ),
            ),
    );
  }

  Widget _buildList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return EmptyState(
        icon: Icons.error_outline,
        title: '加载失败',
        subtitle: _error,
        action: FilledButton(onPressed: _reload, child: const Text('重试')),
      );
    }
    if (_items.isEmpty) {
      return EmptyState(
        icon: Icons.video_library_outlined,
        title: '还没有视频',
        subtitle: '设备中没有可用的视频文件',
        action: FilledButton(onPressed: _reload, child: const Text('刷新')),
      );
    }

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: _items.length + (_loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _items.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final item = _items[index];
        final previous = index == 0 ? null : _items[index - 1];
        final showHeader =
            previous == null || !_isSameDay(previous.createdAt, item.createdAt);
        final tile = _VideoTile(
          key: ValueKey(item.id),
          item: item,
          selected: _selected.contains(item.id),
          onToggle: () => _toggleSelection(item),
          onPreview: () => _play(item),
        );
        if (!showHeader) return tile;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
              child: Text(
                _dateLabel(item.createdAt),
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: Theme.of(context).colorScheme.primary),
              ),
            ),
            tile,
          ],
        );
      },
    );
  }

  bool _isSameDay(DateTime? a, DateTime? b) {
    if (a == null || b == null) return a == b;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  String _dateLabel(DateTime? date) {
    if (date == null) return '更早';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    if (date.year == now.year) return '${date.month}月${date.day}日';
    return '${date.year}年${date.month}月${date.day}日';
  }
}

class _VideoTile extends StatelessWidget {
  const _VideoTile({
    super.key,
    required this.item,
    required this.selected,
    required this.onToggle,
    required this.onPreview,
  });

  final VideoItem item;
  final bool selected;
  final VoidCallback onToggle;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ColoredBox(
      // Always keep the ColoredBox in the tree: Container(color: null) omits
      // it, which changes the ancestor depth and recreates the thumbnail state
      // (the preview would flash) whenever selection toggles.
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.35)
          : Colors.transparent,
      child: InkWell(
        onTap: onToggle,
        // A long press must not fall through as a tap and select the video.
        onLongPress: () {},
        child: Padding(
          // Material list layout places the 18dp checkbox 16dp from the
          // leading edge while preserving a 48dp touch target. The target
          // starts at 1dp (15dp inset + 1dp), and the thumbnail starts one
          // 16dp visual gap after the checkbox.
          padding: const EdgeInsets.fromLTRB(1, 8, 16, 8),
          child: Row(
            children: [
              SizedBox(
                width: 48,
                height: 68,
                child: Center(
                  child: _ThumbnailCheckbox(
                    key: ValueKey('select-${item.id}'),
                    selected: selected,
                    onTap: onToggle,
                  ),
                ),
              ),
              const SizedBox(width: 1),
              SizedBox(
                width: 104,
                height: 68,
                child: GestureDetector(
                  key: ValueKey('preview-${item.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onPreview,
                  onLongPress: () {},
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VideoThumbnail(
                        key: ValueKey('thumb-${item.id}'),
                        item: item,
                        width: 104,
                        height: 68,
                        borderRadius: 12,
                      ),
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.66),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            formatDuration(item.durationMs),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${item.sizeLabel} · ${item.resolutionLabel} · ${formatBitrate(item.estimatedBitrate)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectionMenuItem extends StatelessWidget {
  const _SelectionMenuItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)],
    );
  }
}

class _ThumbnailCheckbox extends StatelessWidget {
  const _ThumbnailCheckbox({
    super.key,
    required this.selected,
    required this.onTap,
  });

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: selected ? '取消选择视频' : '选择视频',
      child: Checkbox(value: selected, onChanged: (_) => onTap()),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

class _PermissionView extends StatelessWidget {
  const _PermissionView({required this.denied, required this.onGrant});

  final bool denied;
  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.video_library_outlined,
      title: '需要访问视频',
      subtitle: denied
          ? '应用需要读取设备中的视频才能进行压缩。若已拒绝，请在系统设置中授予权限。'
          : '授予媒体访问权限后即可浏览并选择视频。',
      action: FilledButton.icon(
        onPressed: onGrant,
        icon: const Icon(Icons.lock_open),
        label: Text(denied ? '打开设置' : '授权视频访问'),
      ),
    );
  }
}

class _AllFilesBanner extends StatelessWidget {
  const _AllFilesBanner({required this.onGrant});

  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            Icons.folder_special_outlined,
            color: scheme.onTertiaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '需要「所有文件访问」权限，才能把原视频移入回收站',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onTertiaryContainer),
            ),
          ),
          TextButton(onPressed: onGrant, child: const Text('授权')),
        ],
      ),
    );
  }
}

class _NotificationBanner extends StatelessWidget {
  const _NotificationBanner({required this.onGrant});

  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            Icons.notifications_outlined,
            color: scheme.onSecondaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '开启通知权限可查看常驻的转换进度',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSecondaryContainer),
            ),
          ),
          TextButton(onPressed: onGrant, child: const Text('开启')),
        ],
      ),
    );
  }
}
