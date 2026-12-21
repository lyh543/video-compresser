import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:video_compressor/core/preview/preview_file_store.dart';
import 'package:video_compressor/core/preview/preview_plan.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('preview_store_test_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test(
    'sessions are isolated and stale sessions are removed on entry',
    () async {
      final store = PreviewFileStore(tempDirectoryProvider: () async => temp);
      final root = Directory('${temp.path}/preview_clips');
      await root.create(recursive: true);
      final stale = Directory('${root.path}/stale_session');
      await stale.create();
      await File('${stale.path}/quarter.mp4').writeAsBytes([1, 2, 3]);

      final first = await store.createSession();
      expect(first.existsSync(), isTrue);
      expect(stale.existsSync(), isFalse);

      final second = await store.createSession();
      expect(
        first.existsSync(),
        isTrue,
        reason: 'active sessions must survive',
      );
      expect(second.existsSync(), isTrue);

      await store.deleteSession(first);
      expect(first.existsSync(), isFalse);
      await store.deleteSession(second);
      expect(second.existsSync(), isFalse);
    },
  );

  test('clip paths use the fraction names', () async {
    final store = PreviewFileStore(tempDirectoryProvider: () async => temp);
    final session = await store.createSession();
    addTearDown(() => store.deleteSession(session));

    final path = store.clipPath(session, PreviewQualityFraction.threeQuarters);
    expect(path, endsWith('threeQuarters.mp4'));
    expect(path, startsWith(session.path));
  });
}
