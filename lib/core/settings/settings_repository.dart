import '../db/database.dart';
import '../models/bitrate_bucket.dart';

/// Persisted app settings backed by the SQLite key/value table.
class SettingsRepository {
  SettingsRepository(this._db);

  final AppDatabase _db;

  /// Whether the converted video is saved next to the source instead of
  /// replacing it. Defaults to false, i.e. overwrite the original video.
  static const String keepOriginalKey = 'keep_original';

  Future<Map<BitrateBucket, int>> loadPresets() async {
    final result = <BitrateBucket, int>{};
    for (final bucket in kBuckets) {
      final value = await _db.getIntSetting(bucket.settingKey);
      result[bucket] = bucket.clampMbps(value ?? bucket.defaultMbps);
    }
    return result;
  }

  Future<bool> loadLinkSliders() async {
    return await _db.getBoolSetting('link_sliders') ?? true;
  }

  Future<void> savePreset(BitrateBucket bucket, int mbps) {
    return _db.setIntSetting(bucket.settingKey, bucket.clampMbps(mbps));
  }

  Future<void> saveLinkSliders(bool value) {
    return _db.setBoolSetting('link_sliders', value);
  }

  Future<bool> loadKeepOriginal() async {
    return await _db.getBoolSetting(keepOriginalKey) ?? false;
  }

  Future<void> saveKeepOriginal(bool value) {
    return _db.setBoolSetting(keepOriginalKey, value);
  }
}
