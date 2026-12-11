import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/db/database.dart';
import 'core/platform/native_bridge.dart';
import 'core/queue/queue_engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase();
  final bridge = NativeBridge();
  final engine = QueueEngine(db: database, bridge: bridge);
  await engine.init();

  runApp(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        queueEngineProvider.overrideWithValue(engine),
      ],
      child: const VideoCompressorApp(),
    ),
  );

  // Start after the first frame so the foreground service can be started
  // while the app is visibly in the foreground.
  WidgetsBinding.instance.addPostFrameCallback((_) => engine.kick());
}
