import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../app/providers.dart';
import '../../core/models/video_item.dart';
import '../../core/utils/format.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/video_thumbnail.dart';
import 'preview_segment_page.dart';

/// First page of the effect-preview flow: choose the source video.
class PreviewVideoPickerPage extends ConsumerStatefulWidget {
  const PreviewVideoPickerPage({super.key});

  @override
  ConsumerState<PreviewVideoPickerPage> createState() =>
      _PreviewVideoPickerPageState();
}

class _PreviewVideoPickerPageState extends ConsumerState<PreviewVideoPickerPage>
    with WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();
  final List<VideoItem> _items = [];

  PermissionState? _permission;
  bool _loading = false;
  bool _loadingMore = false;
  bool _opening = false;
  bool _hasMore = true;
  int _page = 0;
  String? _error;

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
      unawaited(_refreshAfterResume());
    }
  }

  Future<void> _refreshAfterResume() async {
    if (_permission?.hasAccess == true) return;
    final permission = await ref
        .read(appPermissionsProvider)
        .mediaPermissionState();
    if (!mounted) return;
    setState(() => _permission = permission);
    if (permission.hasAccess) await _reload();
  }

  Future<void> _bootstrap() async {
    final permissions = ref.read(appPermissionsProvider);
    var permission = await permissions.mediaPermissionState();
    if (permission == PermissionState.notDetermined) {
      permission = await permissions.requestMediaPermission();
    }
    if (!mounted) return;
    setState(() => _permission = permission);
    if (permission.hasAccess) await _reload();
  }

  Future<void> _requestPermission() async {
    final permissions = ref.read(appPermissionsProvider);
    final permission = await permissions.requestMediaPermission();
    if (!mounted) return;
    setState(() => _permission = permission);
    if (permission.hasAccess) {
      await _reload();
    } else {
      await permissions.openSettings();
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

  Future<void> _select(VideoItem item) async {
    if (_opening) return;
    if (item.path.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法读取视频文件')));
      return;
    }
    setState(() => _opening = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (context) => PreviewSegmentPage(video: item),
        ),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final permission = _permission;
    final granted = permission?.hasAccess ?? false;
    final denied =
        permission == PermissionState.denied ||
        permission == PermissionState.restricted;

    return Scaffold(
      appBar: AppBar(
        title: const Text('选择视频'),
        actions: [
          if (granted)
            IconButton(
              tooltip: '刷新',
              onPressed: _reload,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: permission == null
          ? const Center(child: CircularProgressIndicator())
          : !granted
          ? EmptyState(
              icon: Icons.video_library_outlined,
              title: '无法访问视频',
              subtitle: denied ? '请在系统设置中允许应用读取视频' : '应用需要读取设备中的视频才能预览',
              action: FilledButton(
                onPressed: _requestPermission,
                child: Text(denied ? '打开设置' : '授权视频访问'),
              ),
            )
          : RefreshIndicator(onRefresh: _reload, child: _buildList()),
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
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _items.length + (_loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _items.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final item = _items[index];
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          leading: VideoThumbnail(item: item, width: 96, height: 64),
          title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${formatDuration(item.durationMs)} · ${item.resolutionLabel} · ${formatBitrate(item.estimatedBitrate)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => unawaited(_select(item)),
        );
      },
    );
  }
}
