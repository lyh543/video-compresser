import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../widgets/app_snackbar.dart';
import '../library/library_page.dart';
import '../settings/settings_page.dart';
import '../status/status_page.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  final GlobalKey<LibraryPageState> _libraryKey = GlobalKey<LibraryPageState>();
  DateTime? _lastBackAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final bridge = ref.read(nativeBridgeProvider);
      bridge.listenStatusTap(() {
        if (!mounted) return;
        ref.read(homeTabProvider.notifier).select(1);
      });
      final openStatus = await bridge.consumeOpenStatus();
      if (openStatus && mounted) {
        ref.read(homeTabProvider.notifier).select(1);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(homeTabProvider);
    final activeCount = ref.watch(activeCountProvider).value ?? 0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        body: IndexedStack(
          index: index,
          children: [
            LibraryPage(key: _libraryKey),
            const StatusPage(),
            const SettingsPage(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: (value) {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            if (value == 0) {
              ref.read(libraryRefreshProvider.notifier).bump();
            }
            ref.read(homeTabProvider.notifier).select(value);
          },
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.video_library_outlined),
              selectedIcon: Icon(Icons.video_library),
              label: '视频',
            ),
            NavigationDestination(
              icon: _badge(
                icon: const Icon(Icons.downloading_outlined),
                count: activeCount,
              ),
              selectedIcon: _badge(
                icon: const Icon(Icons.downloading),
                count: activeCount,
              ),
              label: '状态',
            ),
            const NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: '设置',
            ),
          ],
        ),
      ),
    );
  }

  void _handleBack() {
    if (ref.read(homeTabProvider) == 0 &&
        (_libraryKey.currentState?.exitSelectionIfActive() ?? false)) {
      // A back gesture only leaves multi-select; the next one asks to exit.
      _lastBackAt = null;
      return;
    }
    final now = DateTime.now();
    final last = _lastBackAt;
    if (last == null || now.difference(last) > const Duration(seconds: 2)) {
      _lastBackAt = now;
      showTransientSnackBar(
        context,
        '再按一次返回键退出应用',
        duration: const Duration(seconds: 2),
      );
      return;
    }
    _lastBackAt = null;
    SystemNavigator.pop();
  }

  Widget _badge({required Widget icon, required int count}) {
    return Badge(isLabelVisible: count > 0, label: Text('$count'), child: icon);
  }
}
