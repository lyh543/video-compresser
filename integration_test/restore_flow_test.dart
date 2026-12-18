import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_compressor/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Needs a converted original in the trash (convertedPath != null).
  // Restoring a plain library-deleted video skips the overwrite dialog.
  testWidgets('restore overwrite from trash', (tester) async {
    app.main();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    // Settings tab.
    await tester.tap(find.text('设置').last);
    await tester.pump(const Duration(milliseconds: 800));

    // Trash entry (below the fold on phone-sized screens).
    await tester.scrollUntilVisible(
      find.text('回收站'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('回收站'));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(seconds: 1));

    final checkboxes = find.byType(Checkbox);
    expect(checkboxes, findsWidgets);
    await tester.tap(checkboxes.first);
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.textContaining('还原'));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('覆盖压缩后的视频'));
    await tester.pump(const Duration(seconds: 3));

    expect(find.text('回收站'), findsOneWidget);
  });
}
