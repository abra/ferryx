import 'dart:io';

import 'package:domain_models/domain_models.dart';
import 'package:ferryx_backend/ferryx_backend.dart' show FerryxBackend;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:operations_service/operations_service.dart';

final _library = File(
  '../../rust/target/debug/${Platform.isMacOS
      ? 'libferryx_api.dylib'
      : Platform.isWindows
      ? 'ferryx_api.dll'
      : 'libferryx_api.so'}',
);

void main() {
  late FerryxBackend backend;
  final skip = _library.existsSync() ? null : 'run make core first';
  setUpAll(() async {
    if (skip != null) return;
    backend = await FerryxBackend.initialize(
      externalLibrary: ExternalLibrary.open(_library.path),
    );
  });

  test('folder names use the same Unicode keys as recursive sync', () async {
    final sync = FolderSyncService(backend: backend);
    addTearDown(sync.dispose);
    expect(
      await sync.comparisonKeys(['Café', 'Cafe\u0301'], caseSensitive: true),
      ['Café', 'Café'],
    );
    expect(
      await sync.comparisonKeys(['CAFÉ', 'Cafe\u0301'], caseSensitive: false),
      ['café', 'café'],
    );
  }, skip: skip);

  test(
    'duplicate versions survive the bridge and invalidate after an edit',
    () async {
      final service = DuplicatesService(backend: backend);
      addTearDown(service.dispose);
      final root = await Directory.systemTemp.createTemp('ferryx-versions-');
      addTearDown(() => root.delete(recursive: true));
      final a = File.fromUri(root.uri.resolve('a.txt'));
      final b = File.fromUri(root.uri.resolve('b.txt'));
      await a.writeAsString('same');
      await b.writeAsString('same');
      final groups = service.updates.firstWhere((u) => u.groups.isNotEmpty);
      final id = await service.start(DuplicatesRequest(roots: [root.path]));
      final found = await groups.timeout(const Duration(seconds: 10));
      expect(found.taskId, id);
      final files = found.groups.single.files;
      expect(files, hasLength(2));
      expect(await service.unchanged(files), isTrue);
      await a.writeAsString('edited');
      expect(await service.unchanged(files), isFalse);
    },
    skip: skip,
  );
}
