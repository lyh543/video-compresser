import 'package:photo_manager/photo_manager.dart';

import '../models/video_item.dart';

/// Media-library access built on top of photo_manager.
class MediaRepository {
  AssetPathEntity? _allVideos;

  static const PermissionRequestOption _permissionOption =
      PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.video,
          mediaLocation: false,
        ),
      );

  Future<PermissionState> requestPermission() {
    return PhotoManager.requestPermissionExtend(
      requestOption: _permissionOption,
    );
  }

  Future<PermissionState> checkPermission() {
    return PhotoManager.getPermissionState(requestOption: _permissionOption);
  }

  Future<List<VideoItem>> loadVideos({int page = 0, int size = 40}) async {
    _allVideos ??= await _findAllVideosPath();
    final assets = await _allVideos!.getAssetListPaged(page: page, size: size);
    final items = <VideoItem>[];
    for (final asset in assets) {
      items.add(await VideoItem.fromAsset(asset));
    }
    return items;
  }

  Future<AssetPathEntity?> _findAllVideosPath() async {
    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.video,
      onlyAll: true,
      filterOption: FilterOptionGroup(
        orders: [OrderOption(type: OrderOptionType.createDate, asc: false)],
      ),
    );
    if (paths.isEmpty) return null;
    return paths.first;
  }

  Future<bool> deleteVideos(List<String> ids) async {
    if (ids.isEmpty) return true;
    final deleted = await PhotoManager.editor.deleteWithIds(ids);
    await PhotoManager.clearFileCache();
    return deleted.length == ids.length;
  }

  Future<void> refresh() async {
    // Only invalidate the cached asset path. Clearing photo_manager's file
    // cache would also drop thumbnails and make the list flicker.
    _allVideos = null;
  }
}
