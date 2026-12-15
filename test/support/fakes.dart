import 'package:drift/drift.dart' show Value;
import 'package:photo_manager/photo_manager.dart';
import 'package:video_compressor/core/db/database.dart';
import 'package:video_compressor/core/media/media_repository.dart';
import 'package:video_compressor/core/models/video_item.dart';
import 'package:video_compressor/core/permissions/app_permissions.dart';
import 'package:video_compressor/core/queue/queue_engine.dart';

/// Media repository backed by an in-memory list.
class FakeMediaRepository extends MediaRepository {
  FakeMediaRepository(this.videos);

  final List<VideoItem> videos;
  int refreshCalls = 0;

  @override
  Future<PermissionState> requestPermission() async =>
      PermissionState.authorized;

  @override
  Future<PermissionState> checkPermission() async => PermissionState.authorized;

  @override
  Future<void> refresh() async {
    refreshCalls++;
  }

  @override
  Future<List<VideoItem>> loadVideos({int page = 0, int size = 40}) async {
    return page == 0 ? List<VideoItem>.of(videos) : const <VideoItem>[];
  }

  @override
  Future<bool> deleteVideos(List<String> ids) async {
    videos.removeWhere((video) => ids.contains(video.id));
    return true;
  }
}

/// Permission facade that always grants access.
class FakePermissions extends AppPermissions {
  FakePermissions({required super.bridge});

  @override
  Future<PermissionState> requestMediaPermission() async =>
      PermissionState.authorized;

  @override
  Future<PermissionState> mediaPermissionState() async =>
      PermissionState.authorized;

  @override
  Future<bool> hasAllFilesAccess() async => true;

  @override
  Future<bool> requestAllFilesAccess() async => true;

  @override
  Future<bool> hasNotificationPermission() async => true;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<bool> isIgnoringBatteryOptimizations() async => true;

  @override
  Future<bool> requestIgnoreBatteryOptimizations() async => true;

  @override
  Future<void> openSettings() async {}
}

/// Queue engine that completes requests synchronously for UI tests.
class FakeQueueEngine extends QueueEngine {
  FakeQueueEngine({required super.db, required super.bridge});

  final List<EnqueueRequest> enqueued = [];

  @override
  Future<void> init() async {}

  @override
  Future<void> kick() async {}

  @override
  Future<void> waitForIdle({
    Duration timeout = const Duration(seconds: 15),
  }) async {}

  @override
  Future<void> enqueue(List<EnqueueRequest> requests) async {
    enqueued.addAll(requests);
    for (var i = 0; i < requests.length; i++) {
      final request = requests[i];
      final now = DateTime.now();
      await db.insertTask(
        ConversionTasksCompanion.insert(
          id: 'fake-${now.microsecondsSinceEpoch}-$i',
          sourcePath: request.video.path,
          displayName: request.video.title,
          durationMs: request.meta.durationMs,
          sizeBytes: request.video.sizeBytes,
          width: request.meta.width,
          height: request.meta.height,
          targetBitrate: request.targetBitrate,
          status: TaskStatus.completed,
          progress: const Value(1),
          sourceBitrate: Value(request.meta.bitrate),
          sourceCodec: Value(request.meta.codec),
          sortIndex: await db.nextSortIndex(),
          createdAt: now,
          finishedAt: Value(now),
        ),
      );
    }
  }
}
