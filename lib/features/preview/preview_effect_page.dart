import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/preview/preview_file_store.dart';
import 'preview_comparison.dart';
import 'preview_playback.dart';

/// Dedicated page for the four-way comparison.
///
/// It owns the playback controller and the temporary clip session handed over
/// by the segment-selection page. Returning to the previous page disposes the
/// players and removes the generated clips.
class PreviewEffectPage extends StatefulWidget {
  const PreviewEffectPage({
    super.key,
    required this.playback,
    required this.fileStore,
    required this.sessionDir,
    required this.videoTitle,
    required this.segmentLabel,
    required this.videoAspectRatio,
    this.onCleanedUp,
  });

  final PreviewPlaybackController playback;
  final PreviewFileStore fileStore;
  final Directory sessionDir;
  final String videoTitle;
  final String segmentLabel;
  final double videoAspectRatio;
  final VoidCallback? onCleanedUp;

  @override
  State<PreviewEffectPage> createState() => _PreviewEffectPageState();
}

class _PreviewEffectPageState extends State<PreviewEffectPage>
    with WidgetsBindingObserver {
  static const _doubleBackWindow = Duration(seconds: 2);

  bool _loading = true;
  String? _error;
  DateTime? _lastBackAt;

  /// The effect page requires a second back within a short window. This gives
  /// the user a chance to cancel accidentally leaving the comparison.
  void _handleBack() {
    final now = DateTime.now();
    final last = _lastBackAt;
    if (last == null || now.difference(last) > _doubleBackWindow) {
      _lastBackAt = now;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('再按一次返回上个页面'),
          duration: _doubleBackWindow,
        ),
      );
      return;
    }
    _leave();
  }

  void _leave() {
    _lastBackAt = null;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await widget.playback.initialize();
    } catch (error) {
      if (mounted) setState(() => _error = '无法准备播放器：$error');
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(widget.playback.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final playback = widget.playback;
    final fileStore = widget.fileStore;
    final session = widget.sessionDir;
    final onCleanedUp = widget.onCleanedUp;
    unawaited(_cleanup(playback, fileStore, session, onCleanedUp));
    super.dispose();
  }

  Future<void> _cleanup(
    PreviewPlaybackController playback,
    PreviewFileStore fileStore,
    Directory session,
    VoidCallback? onCleanedUp,
  ) async {
    try {
      await playback.close();
    } catch (_) {
      // Best effort; the temporary clips are removed below.
    }
    onCleanedUp?.call();
    await fileStore.deleteSession(session);
  }

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: landscape ? _buildLandscape() : _buildPortrait(),
    );
  }

  Widget _buildPortrait() {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back),
          onPressed: _handleBack,
        ),
        title: const Text('效果预览'),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: Colors.white70),
            )
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            )
          : PreviewComparison(
              playback: widget.playback,
              videoTitle: widget.videoTitle,
              segmentLabel: widget.segmentLabel,
              videoAspectRatio: widget.videoAspectRatio,
              onChangeSegment: _leave,
            ),
    );
  }

  /// Landscape uses the full height for the video grid: the page title, back
  /// button, video information and playback controls all live in a 25% left
  /// panel, and the four previews occupy the remaining 75%.
  Widget _buildLandscape() {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return ColoredBox(
                key: const ValueKey('preview-comparison'),
                color: Colors.black,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      key: const ValueKey('preview-side-panel'),
                      width:
                          constraints.maxWidth *
                          kPreviewLandscapeSidebarFraction,
                      child: _buildLandscapeSidePanel(),
                    ),
                    Expanded(
                      child: Container(
                        key: const ValueKey('preview-grid-area'),
                        padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                        child: _buildLandscapeBody(),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildLandscapeBody() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white70),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }
    return PreviewGrid(
      playback: widget.playback,
      videoAspectRatio: widget.videoAspectRatio,
    );
  }

  Widget _buildLandscapeSidePanel() {
    final loaded = !_loading && _error == null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: '返回',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                onPressed: _handleBack,
              ),
              const SizedBox(width: 4),
              const Expanded(
                child: Text(
                  '效果预览',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Expanded(
            child: SingleChildScrollView(
              child: PreviewHeader(
                videoTitle: widget.videoTitle,
                segmentLabel: widget.segmentLabel,
                onChangeSegment: _leave,
                compact: true,
              ),
            ),
          ),
          if (loaded) PreviewControls(playback: widget.playback, compact: true),
        ],
      ),
    );
  }
}
