import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

/// Task lifecycle states.
abstract final class TaskStatus {
  static const String queued = 'queued';
  static const String running = 'running';
  static const String committing = 'committing';
  static const String completed = 'completed';
  static const String failed = 'failed';
  static const String canceled = 'canceled';

  static const List<String> active = [queued, running, committing];
  static const List<String> history = [completed, failed, canceled];
}

class ConversionTasks extends Table {
  TextColumn get id => text()();
  TextColumn get mediaId => text().withDefault(const Constant(''))();
  TextColumn get sourcePath => text()();
  TextColumn get displayName => text()();
  IntColumn get durationMs => integer()();
  IntColumn get sizeBytes => integer()();
  IntColumn get width => integer()();
  IntColumn get height => integer()();
  IntColumn get rotation => integer().withDefault(const Constant(0))();
  IntColumn get sourceBitrate => integer().nullable()();
  TextColumn get sourceCodec => text().nullable()();
  IntColumn get targetBitrate => integer()();
  TextColumn get status => text()();
  RealColumn get progress => real().withDefault(const Constant(0))();
  RealColumn get speed => real().nullable()();
  IntColumn get sortIndex => integer()();
  TextColumn get tempPath => text().nullable()();
  TextColumn get outputPath => text().nullable()();
  TextColumn get errorMessage => text().nullable()();
  IntColumn get attempt => integer().withDefault(const Constant(0))();

  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get startedAt => dateTime().nullable()();
  DateTimeColumn get finishedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class TrashItems extends Table {
  TextColumn get id => text()();
  TextColumn get originalPath => text()();
  TextColumn get trashPath => text()();
  TextColumn get convertedPath => text().nullable()();
  TextColumn get thumbPath => text().nullable()();
  TextColumn get displayName => text()();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  IntColumn get sizeBytes => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(tables: [ConversionTasks, TrashItems, AppSettings])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'video_compressor'));

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(conversionTasks, conversionTasks.outputPath);
      }
    },
  );

  // ---------------------------------------------------------------- tasks

  Stream<List<ConversionTask>> watchActiveTasks() {
    final query = select(conversionTasks)
      ..where((t) => t.status.isIn(TaskStatus.active))
      ..orderBy([
        (t) => OrderingTerm(
          expression: CustomExpression<int>(
            "CASE WHEN status IN ('running', 'committing') THEN 0 ELSE 1 END",
          ),
        ),
        (t) => OrderingTerm(expression: t.sortIndex),
      ]);
    return query.watch();
  }

  Stream<int> watchActiveCount() {
    final count = conversionTasks.id.count();
    final query = selectOnly(conversionTasks)
      ..addColumns([count])
      ..where(conversionTasks.status.isIn(TaskStatus.active));
    return query.map((row) => row.read(count) ?? 0).watchSingle();
  }

  Stream<List<ConversionTask>> watchHistory() {
    final query = select(conversionTasks)
      ..where((t) => t.status.isIn(TaskStatus.history))
      ..orderBy([
        (t) => OrderingTerm(expression: t.finishedAt, mode: OrderingMode.desc),
      ])
      ..limit(100);
    return query.watch();
  }

  Future<List<ConversionTask>> tasksWithStatuses(List<String> statuses) {
    return (select(
      conversionTasks,
    )..where((t) => t.status.isIn(statuses))).get();
  }

  Future<ConversionTask?> taskById(String id) {
    return (select(
      conversionTasks,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<int> activeCount() async {
    final count = conversionTasks.id.count();
    final query = selectOnly(conversionTasks)
      ..addColumns([count])
      ..where(conversionTasks.status.isIn(TaskStatus.active));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<ConversionTask?> nextQueuedTask() {
    return (select(conversionTasks)
          ..where((t) => t.status.equals(TaskStatus.queued))
          ..orderBy([(t) => OrderingTerm.asc(t.sortIndex)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<int> nextSortIndex() async {
    final maxIndex = conversionTasks.sortIndex.max();
    final row = await (selectOnly(
      conversionTasks,
    )..addColumns([maxIndex])).getSingle();
    return (row.read(maxIndex) ?? 0) + 1;
  }

  Future<void> insertTask(ConversionTasksCompanion task) {
    return into(conversionTasks).insert(task);
  }

  Future<bool> markRunning(
    String id,
    String tempPath,
    DateTime startedAt,
  ) async {
    final rows = await (update(conversionTasks)..where((t) => t.id.equals(id)))
        .write(
          ConversionTasksCompanion(
            status: const Value(TaskStatus.running),
            tempPath: Value(tempPath),
            outputPath: const Value(null),
            startedAt: Value(startedAt),
            progress: const Value(0),
            speed: const Value(null),
            errorMessage: const Value(null),
          ),
        );
    return rows > 0;
  }

  Future<void> markCommitting(String id, {String? outputPath}) {
    return (update(conversionTasks)..where((t) => t.id.equals(id))).write(
      ConversionTasksCompanion(
        status: const Value(TaskStatus.committing),
        outputPath: outputPath == null
            ? const Value.absent()
            : Value(outputPath),
      ),
    );
  }

  Future<void> markQueued(String id, {int? attempt}) {
    return (update(conversionTasks)..where((t) => t.id.equals(id))).write(
      ConversionTasksCompanion(
        status: const Value(TaskStatus.queued),
        progress: const Value(0),
        speed: const Value(null),
        tempPath: const Value(null),
        startedAt: const Value(null),
        attempt: attempt == null ? const Value.absent() : Value(attempt),
      ),
    );
  }

  Future<void> markCompleted(String id, DateTime finishedAt) {
    return (update(conversionTasks)..where((t) => t.id.equals(id))).write(
      ConversionTasksCompanion(
        status: const Value(TaskStatus.completed),
        progress: const Value(1),
        speed: const Value(null),
        finishedAt: Value(finishedAt),
        errorMessage: const Value(null),
      ),
    );
  }

  Future<void> markFailed(String id, String message, DateTime finishedAt) {
    return (update(conversionTasks)..where((t) => t.id.equals(id))).write(
      ConversionTasksCompanion(
        status: const Value(TaskStatus.failed),
        errorMessage: Value(message),
        finishedAt: Value(finishedAt),
        speed: const Value(null),
      ),
    );
  }

  Future<void> markCanceled(String id, DateTime finishedAt) {
    return (update(conversionTasks)..where((t) => t.id.equals(id))).write(
      ConversionTasksCompanion(
        status: const Value(TaskStatus.canceled),
        errorMessage: const Value(null),
        finishedAt: Value(finishedAt),
        speed: const Value(null),
      ),
    );
  }

  Future<void> updateProgress(String id, double progress, double? speed) {
    return (update(conversionTasks)..where((t) => t.id.equals(id))).write(
      ConversionTasksCompanion(
        progress: Value(progress.clamp(0.0, 0.999)),
        speed: Value(speed),
      ),
    );
  }

  Future<void> deleteTask(String id) {
    return (delete(conversionTasks)..where((t) => t.id.equals(id))).go();
  }

  Future<void> clearHistory() {
    return (delete(
      conversionTasks,
    )..where((t) => t.status.isIn(TaskStatus.history))).go();
  }

  Future<void> pinTask(String id) async {
    final minIndex = conversionTasks.sortIndex.min();
    final row = await (selectOnly(
      conversionTasks,
    )..addColumns([minIndex])).getSingle();
    final newIndex = (row.read(minIndex) ?? 1) - 1;
    await (update(conversionTasks)..where((t) => t.id.equals(id))).write(
      ConversionTasksCompanion(sortIndex: Value(newIndex)),
    );
  }

  // ---------------------------------------------------------------- trash

  Stream<List<TrashItem>> watchTrash() {
    final query = select(trashItems)
      ..orderBy([
        (t) => OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
      ]);
    return query.watch();
  }

  Stream<int> watchTrashCount() {
    final count = trashItems.id.count();
    final query = selectOnly(trashItems)..addColumns([count]);
    return query.map((row) => row.read(count) ?? 0).watchSingle();
  }

  Future<List<TrashItem>> allTrashItems() => select(trashItems).get();

  Future<void> insertTrashItem(TrashItemsCompanion item) {
    return into(trashItems).insertOnConflictUpdate(item);
  }

  Future<void> deleteTrashItem(String id) {
    return (delete(trashItems)..where((t) => t.id.equals(id))).go();
  }

  // ------------------------------------------------------------- settings

  Future<String?> getSetting(String key) async {
    final row = await (select(
      appSettings,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<int?> getIntSetting(String key) async {
    final value = await getSetting(key);
    return value == null ? null : int.tryParse(value);
  }

  Future<bool?> getBoolSetting(String key) async {
    final value = await getSetting(key);
    return value == null ? null : value == 'true';
  }

  Future<void> setSetting(String key, String value) {
    return into(appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(key: key, value: value),
    );
  }

  Future<void> setIntSetting(String key, int value) =>
      setSetting(key, '$value');

  Future<void> setBoolSetting(String key, bool value) =>
      setSetting(key, '$value');
}
