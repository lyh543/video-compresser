import 'package:permission_handler/permission_handler.dart';
import 'package:photo_manager/photo_manager.dart';

import '../platform/native_bridge.dart';

/// Runtime permissions used by the app.
class AppPermissions {
  AppPermissions({required this.bridge});

  final NativeBridge bridge;

  Future<PermissionState> requestMediaPermission() async {
    return PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.video,
          mediaLocation: false,
        ),
      ),
    );
  }

  Future<PermissionState> mediaPermissionState() {
    return PhotoManager.getPermissionState(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.video,
          mediaLocation: false,
        ),
      ),
    );
  }

  Future<bool> hasAllFilesAccess() async {
    if (await Permission.manageExternalStorage.isGranted) return true;
    // Android 10 and below use the legacy storage permission instead.
    return Permission.storage.isGranted;
  }

  Future<bool> requestAllFilesAccess() async {
    if (await hasAllFilesAccess()) return true;
    final manage = await Permission.manageExternalStorage.request();
    if (manage.isGranted) return true;
    final storage = await Permission.storage.request();
    return storage.isGranted;
  }

  Future<bool> hasNotificationPermission() async {
    if (await Permission.notification.isGranted) return true;
    return bridge.hasNotificationPermission();
  }

  Future<bool> requestNotificationPermission() async {
    final status = await Permission.notification.request();
    return status.isGranted;
  }

  Future<bool> isIgnoringBatteryOptimizations() {
    return Permission.ignoreBatteryOptimizations.isGranted;
  }

  Future<bool> requestIgnoreBatteryOptimizations() async {
    final status = await Permission.ignoreBatteryOptimizations.request();
    return status.isGranted;
  }

  Future<void> openSettings() => openAppSettings();
}
