import 'package:espoti/core/concurrency/analytics_worker.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sprint 4 · Concurrency. Runs on the Dart VM used by `flutter test`, where
/// `Isolate.spawn` is available.
int _sum(List<int> values) => values.fold(0, (a, b) => a + b);

int _slowSquare(int n) {
  var x = 0;
  for (var i = 0; i < 2000000; i++) {
    x = (x + i) % 7;
  }
  return n * n + x * 0;
}

int _fail(int _) => throw StateError('boom');

void main() {
  late AnalyticsWorker worker;
  setUp(() => worker = AnalyticsWorker());
  tearDown(() => worker.dispose());

  test('runs tasks in one reused background isolate', () async {
    expect(await worker.run(_sum, [1, 2, 3]), 6);
    expect(await worker.run(_sum, [10, 20]), 30);
    expect(worker.spawnCount, 1);
  });

  test('concurrent requests get their own results', () async {
    final results = await Future.wait([
      for (var i = 0; i < 8; i++) worker.run(_slowSquare, i),
    ]);
    expect(results, [0, 1, 4, 9, 16, 25, 36, 49]);
    expect(worker.spawnCount, 1);
    expect(worker.inFlight, 0);
  });

  test('errors inside a task are rethrown and the worker keeps working', () async {
    await expectLater(worker.run(_fail, 1), throwsA(isA<AnalyticsWorkerException>()));
    expect(await worker.run(_sum, [2, 2]), 4);
  });

  test('runLatest discards results superseded by a newer request', () async {
    final older = worker.runLatest('dashboard', _slowSquare, 3);
    final newer = worker.runLatest('dashboard', _slowSquare, 4);
    expect(await older, isNull);
    expect(await newer, 16);
  });

  test('invalidate marks in-flight results as stale', () async {
    final pending = worker.runLatest('coffee', _slowSquare, 5);
    worker.invalidate('coffee');
    expect(await pending, isNull);
  });

  test('after dispose the next call starts a new isolate', () async {
    await worker.run(_sum, [1]);
    worker.dispose();
    expect(await worker.run(_sum, [5]), 5);
    expect(worker.spawnCount, 2);
  });
}
