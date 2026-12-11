import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/models/video_item.dart';

class VideoThumbnail extends StatefulWidget {
  const VideoThumbnail({
    super.key,
    required this.item,
    this.width = 96,
    this.height = 64,
    this.borderRadius = 10,
  });

  final VideoItem item;
  final double width;
  final double height;
  final double borderRadius;

  @override
  State<VideoThumbnail> createState() => _VideoThumbnailState();
}

class _VideoThumbnailState extends State<VideoThumbnail> {
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant VideoThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _load();
    }
  }

  void _load() {
    final asset = widget.item.asset;
    if (asset == null) {
      _future = null;
      return;
    }
    _future = asset.thumbnailDataWithSize(
      ThumbnailSize(widget.width.round() * 2, widget.height.round() * 2),
      quality: 85,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: _future == null
              ? _placeholder(scheme)
              : FutureBuilder<Uint8List?>(
                  future: _future,
                  builder: (context, snapshot) {
                    final data = snapshot.data;
                    if (data == null) {
                      return _placeholder(scheme);
                    }
                    return Image.memory(
                      data,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
                    );
                  },
                ),
        ),
      ),
    );
  }

  Widget _placeholder(ColorScheme scheme) {
    return Center(
      child: Icon(
        Icons.movie_outlined,
        color: scheme.onSurfaceVariant,
        size: 26,
      ),
    );
  }
}

class FileThumbnail extends StatelessWidget {
  const FileThumbnail({
    super.key,
    required this.path,
    this.width = 96,
    this.height = 64,
    this.borderRadius = 10,
  });

  final String? path;
  final double width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: width,
        height: height,
        child: ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: path == null
              ? Center(
                  child: Icon(
                    Icons.movie_outlined,
                    color: scheme.onSurfaceVariant,
                    size: 26,
                  ),
                )
              : Image.file(
                  File(path!),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.low,
                  errorBuilder: (context, error, stack) => Center(
                    child: Icon(
                      Icons.movie_outlined,
                      color: scheme.onSurfaceVariant,
                      size: 26,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
