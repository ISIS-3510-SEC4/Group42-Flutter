import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

/// Sprint 4 · Multithreading / Concurrency — long-lived worker isolate.
///
/// Problem: the analytics dashboards recompute their business questions on
/// every real-time Firestore snapshot. Sprints 2-3 used `compute()`, which
/// spawns a NEW isolate per call and tears it down afterwards. When
/// snapshots arrive in bursts (initial cache snapshot, server snapshot,
/// metadata changes, several events synced at once), that is one isolate
/// creation per snapshot, and results of older snapshots can arrive after
/// newer ones.
///
/// Strategy (different from `compute`/`Isolate.run` used before):
///  - ONE background isolate created on first use with `Isolate.spawn` and
///    reused for every task (message passing with `SendPort`/`ReceivePort`).
///  - Each request carries an id; replies are matched to their `Completer`,
///    so several requests can be in flight at the same time.
///  - [runLatest] implements "latest wins" per channel: if a newer request
///    for the same channel was submitted, the older result is discarded
///    (returns null) so the UI never shows stale numbers.
///  - Errors inside a task are sent back and rethrown in the caller; if the
///    isolate dies, pending requests fail and the next call restarts it.
///  - On the web (no isolates with `Isolate.spawn`) tasks run inline.
///
/// Tasks must be top-level or static functions and their argument/result
/// must be sendable (plain maps, lists, numbers, strings).
class AnalyticsWorker {
  AnalyticsWorker({this.timeout = const Duration(seconds: 20)});

  /// Shared worker used by the app.
  static final AnalyticsWorker instance = AnalyticsWorker();

  final Duration timeout;

  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  ReceivePort? _exitPort;
  Future<void>? _starting;
  int _nextId = 0;
  final Map<int, Completer<Object?>> _pending = {};
  final Map<String, int> _latestByChannel = {};

  /// Number of times the background isolate was created (for profiling).
  int spawnCount = 0;

  bool get isRunning => _toWorker != null;
  int get inFlight => _pending.length;

  /// Runs [task] with [argument] in the background isolate.
  Future<R> run<A, R>(R Function(A) task, A argument) async {
    if (kIsWeb) return task(argument);
    await _ensureStarted();
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _toWorker!.send(_request<A, R>(id, task, argument));
    try {
      final result = await completer.future.timeout(timeout);
      return result as R;
    } finally {
      _pending.remove(id);
    }
  }

  // Static on purpose: a closure created inside an instance method could
  // capture `this` (with its ReceivePorts, which cannot be sent).
  static _Request _request<A, R>(int id, R Function(A) task, A argument) =>
      _Request(id, (Object? a) => task(a as A), argument);

  /// Like [run], but only the most recent request of [channel] is
  /// delivered: an older one that finishes later resolves to null.
  Future<R?> runLatest<A, R>(String channel, R Function(A) task, A argument) async {
    final ticket = (_latestByChannel[channel] ?? 0) + 1;
    _latestByChannel[channel] = ticket;
    final result = await run<A, R>(task, argument);
    return _latestByChannel[channel] == ticket ? result : null;
  }

  /// Marks every in-flight [runLatest] result of [channel] as stale (for
  /// example when the screen changes its filter).
  void invalidate(String channel) =>
      _latestByChannel[channel] = (_latestByChannel[channel] ?? 0) + 1;

  Future<void> _ensureStarted() => _toWorker != null
      ? Future.value()
      : (_starting ??= _start().whenComplete(() => _starting = null));

  Future<void> _start() async {
    final fromWorker = ReceivePort('espoti-analytics-worker-replies');
    final exitPort = ReceivePort('espoti-analytics-worker-exit');
    final ready = Completer<SendPort>();

    fromWorker.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is _Reply) {
        final completer = _pending[message.id];
        if (completer == null || completer.isCompleted) return;
        if (message.error != null) {
          completer.completeError(AnalyticsWorkerException(message.error!));
        } else {
          completer.complete(message.result);
        }
      }
    });
    // The isolate died (uncaught error, killed): fail pending requests and
    // let the next call start a new one.
    exitPort.listen((_) => _reset('The analytics worker stopped.'));

    _isolate = await Isolate.spawn<SendPort>(
      _workerMain,
      fromWorker.sendPort,
      onExit: exitPort.sendPort,
      onError: exitPort.sendPort,
      debugName: 'espoti-analytics-worker',
    );
    spawnCount++;
    _fromWorker = fromWorker;
    _exitPort = exitPort;
    _toWorker = await ready.future;
  }

  void _reset(String reason) {
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(AnalyticsWorkerException(reason));
    }
    _pending.clear();
    _fromWorker?.close();
    _exitPort?.close();
    _fromWorker = null;
    _exitPort = null;
    _toWorker = null;
    _isolate = null;
  }

  /// Stops the isolate (tests, sign-out). The next call starts a new one.
  void dispose() {
    _isolate?.kill(priority: Isolate.immediate);
    _reset('The analytics worker was disposed.');
  }
}

class AnalyticsWorkerException implements Exception {
  final String message;
  const AnalyticsWorkerException(this.message);
  @override
  String toString() => 'AnalyticsWorkerException: $message';
}

class _Request {
  final int id;
  final Object? Function(Object?) task;
  final Object? argument;
  const _Request(this.id, this.task, this.argument);
}

class _Reply {
  final int id;
  final Object? result;
  final String? error;
  const _Reply(this.id, this.result, this.error);
}

/// Entry point of the background isolate: answers requests forever.
void _workerMain(SendPort toMain) {
  final inbox = ReceivePort('espoti-analytics-worker-inbox');
  toMain.send(inbox.sendPort);
  inbox.listen((message) {
    if (message is! _Request) return;
    try {
      toMain.send(_Reply(message.id, message.task(message.argument), null));
    } catch (e) {
      toMain.send(_Reply(message.id, null, e.toString()));
    }
  });
}
