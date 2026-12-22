import 'dart:async';
import 'dart:io';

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
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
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
      ),
    );
  }
}
