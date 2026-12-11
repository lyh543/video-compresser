import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Shows a SnackBar that closes itself after [duration].
///
/// Relying on SnackBar.duration alone can leave the bar on screen when the
/// owning Scaffold lives in an inactive IndexedStack tab (its ticker is
/// paused). An explicit timer keeps the behavior predictable.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showTransientSnackBar(
  BuildContext context,
  String message, {
  SnackBarAction? action,
  Duration duration = const Duration(seconds: 3),
}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  final controller = messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      action: action,
      duration: duration,
    ),
  );
  Timer(duration, () {
    try {
      controller.close();
    } catch (_) {}
  });
  return controller;
}
