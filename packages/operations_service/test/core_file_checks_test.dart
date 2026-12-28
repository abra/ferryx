import 'dart:io';

import 'package:domain_models/domain_models.dart';
import 'package:ferryx_backend/ferryx_backend.dart' show FerryxBackend;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:monitoring/monitoring.dart';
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

  test('a compared directory keeps its identity in a sync plan', () async {
    final sync = FolderSyncService(backend: backend);
    addTearDown(sync.dispose);
    final root = await Directory.systemTemp.createTemp('ferryx-sync-');
    addTearDown(() => root.delete(recursive: true));
    final left = await Directory.fromUri(root.uri.resolve('left')).create();
    final right = await Directory.fromUri(root.uri.resolve('right')).create();
    await Directory.fromUri(left.uri.resolve('only')).create();
    final rows = sync.updates.firstWhere((u) => u.rows.isNotEmpty);
    final id = await sync.compare(
      FolderCompareRequest(left: left.path, right: right.path),
    );
    final update = await rows.timeout(const Duration(seconds: 10));
    expect(update.taskId, id);
    final row = update.rows.single;
    expect(row.left!.directoryIdentity, isNotEmpty);
    final plan = SyncPlan(
      left: left.path,
      right: right.path,
      recursive: true,
      items: [SyncItem(row: row, action: SyncAction.copyToRight)],
    );
    final operations = OperationsService(backend: backend, logger: Logger());
    addTearDown(operations.dispose);
    final operation = await sync.synchronize(plan);
    final result = await operations
        .waitForCompletion(operation)
        .timeout(const Duration(seconds: 10));
    expect(result.state, OpState.done);
    expect(await Directory.fromUri(right.uri.resolve('only')).exists(), isTrue);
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
