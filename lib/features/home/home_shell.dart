import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../library/library_page.dart';
import '../settings/settings_page.dart';
import '../status/status_page.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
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

    return Scaffold(
      body: IndexedStack(
        index: index,
        children: const [
          LibraryPage(),
          StatusPage(),
          SettingsPage(),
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
    );
  }

  Widget _badge({required Widget icon, required int count}) {
    return Badge(
      isLabelVisible: count > 0,
      label: Text('$count'),
      child: icon,
    );
  }
}
