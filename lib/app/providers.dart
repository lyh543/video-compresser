import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db/database.dart';
import '../core/media/media_repository.dart';
import '../core/permissions/app_permissions.dart';
import '../core/models/video_codec_support.dart';
import '../core/platform/native_bridge.dart';
import '../core/preview/preview_encoder.dart';
import '../core/preview/preview_file_store.dart';
import '../core/queue/queue_engine.dart';
import '../core/settings/settings_repository.dart';
import '../core/trash/trash_service.dart';

final appDatabaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('AppDatabase is provided in main()'),
);

final nativeBridgeProvider = Provider<NativeBridge>((ref) => NativeBridge());

final mediaRepositoryProvider = Provider<MediaRepository>(
  (ref) => MediaRepository(),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(appDatabaseProvider)),
);

final queueEngineProvider = Provider<QueueEngine>(
  (ref) => throw UnimplementedError('QueueEngine is provided in main()'),
);

final trashServiceProvider = Provider<TrashService>(
  (ref) => TrashService(
    db: ref.watch(appDatabaseProvider),
    bridge: ref.watch(nativeBridgeProvider),
  ),
);

final appPermissionsProvider = Provider<AppPermissions>(
  (ref) => AppPermissions(bridge: ref.watch(nativeBridgeProvider)),
);

final previewClipEncoderProvider = Provider<PreviewClipEncoder>(
  (ref) => FfmpegPreviewClipEncoder(),
);

final previewFileStoreProvider = Provider<PreviewFileStore>(
  (ref) => PreviewFileStore(),
);

/// Hardware codec state used by the status-page software-mode warning.
final videoCodecSupportProvider = FutureProvider<VideoCodecSupport>(
  (ref) => ref.watch(nativeBridgeProvider).videoCodecSupport(),
);

final activeTasksProvider = StreamProvider<List<ConversionTask>>(
  (ref) => ref.watch(appDatabaseProvider).watchActiveTasks(),
);

final activeCountProvider = StreamProvider<int>(
  (ref) => ref.watch(appDatabaseProvider).watchActiveCount(),
);

final historyTasksProvider = StreamProvider<List<ConversionTask>>(
  (ref) => ref.watch(appDatabaseProvider).watchHistory(),
);

final trashItemsProvider = StreamProvider<List<TrashItem>>(
  (ref) => ref.watch(appDatabaseProvider).watchTrash(),
);

final trashCountProvider = StreamProvider<int>(
  (ref) => ref.watch(appDatabaseProvider).watchTrashCount(),
);

class LibraryRefresh extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final libraryRefreshProvider = NotifierProvider<LibraryRefresh, int>(
  LibraryRefresh.new,
);

class HomeTab extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}

final homeTabProvider = NotifierProvider<HomeTab, int>(HomeTab.new);
