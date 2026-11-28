import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../core/analytics/dashboard_aggregator.dart';
import '../../core/analytics/platform_scope.dart';

enum DashboardStatus { loading, ready, error }

/// ViewModel (MVVM) del tablero de analítica.
///
/// Pipeline completo dentro de la app, con una sola base de datos:
///  1. Las pantallas registran eventos en Firestore `analytics_events`
///     (AnalyticsService, MeetingCreationTracker; vía outbox si no hay red).
///  2. Este ViewModel escucha EN TIEMPO REAL esos eventos con `snapshots()`
///     (una consulta por plataforma de [PlatformScope] —Sprint 4: Flutter y
///     Kotlin—, tipos de [dashboardEventTypes]).
///  3. En cada cambio, calcula las BQ con [aggregateDashboard] en un isolate
///     (`compute`) para no bloquear la interfaz.
///  4. La vista observa este ChangeNotifier y dibuja los resultados.
/// "Refresh now" vuelve a leer del servidor bajo demanda. No hay pasos
/// manuales, scripts ni archivos descargados.
class AnalyticsDashboardViewModel extends ChangeNotifier {
  AnalyticsDashboardViewModel({
    FirebaseFirestore? firestore,
    PlatformScope scope = PlatformScope.all,
  })  : _firestore = firestore,
        _scope = scope;

  final FirebaseFirestore? _firestore;

  /// Sprint 4 (cross-platform): which app's events are included. Default:
  /// both apps (they share the collection and the event model).
  PlatformScope _scope;

  DashboardStatus _status = DashboardStatus.loading;
  Map<String, dynamic> _planning = const {};
  Map<String, dynamic> _peaks = const {};
  Map<String, dynamic> _latency = const {};
  int _eventCount = 0;
  DateTime? _updatedAt;
  bool _refreshing = false;
  String? _error;
  int _generation = 0;
  bool _disposed = false;

  /// One real-time listener per platform of [_scope] (see [PlatformScope]).
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
      _subscriptions = {};

  /// Last documents received per platform, already "plain" for the isolate.
  final Map<String, List<Map<String, dynamic>>> _docsByPlatform = {};
  final Map<String, bool> _fromCacheByPlatform = {};

  DashboardStatus get status => _status;
  Map<String, dynamic> get planningAbandonment => _planning;
  Map<String, dynamic> get meetingPeakWindows => _peaks;
  Map<String, dynamic> get recommendationLatency => _latency;
  int get eventCount => _eventCount;
  DateTime? get updatedAt => _updatedAt;
  PlatformScope get scope => _scope;

  /// Events received per platform (e.g. {FLUTTER: 120, KOTLIN: 34}).
  Map<String, int> get eventCountByPlatform => {
        for (final p in _scope.platforms) p: _docsByPlatform[p]?.length ?? 0,
      };

  /// Los datos vienen de la caché local de Firestore (sin conexión).
  bool get fromCache => _fromCacheByPlatform.values.any((v) => v);
  bool get refreshing => _refreshing;
  String? get error => _error;

  Query<Map<String, dynamic>> _queryFor(String platform) =>
      (_firestore ?? FirebaseFirestore.instance)
          .collection('analytics_events')
          .where('platform', isEqualTo: platform)
          .where('eventType', whereIn: dashboardEventTypes);

  /// Empieza a escuchar en tiempo real. Seguro de llamar varias veces.
  void start() {
    for (final platform in _scope.platforms) {
      _subscriptions[platform] ??= _queryFor(platform)
          .snapshots(includeMetadataChanges: true)
          .listen((snap) => _onSnapshot(platform, snap), onError: _onError);
    }
  }

  /// Cambia las apps incluidas y vuelve a escuchar desde cero.
  void setScope(PlatformScope scope) {
    if (scope == _scope) return;
    _scope = scope;
    retry();
  }

  /// Lectura bajo demanda desde el servidor (botón "Refresh now").
  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    _notify();
    try {
      await Future.wait([
        for (final platform in _scope.platforms)
          _queryFor(platform)
              .get(const GetOptions(source: Source.server))
              .timeout(const Duration(seconds: 15))
              .then((snap) => _onSnapshot(platform, snap)),
      ]);
    } catch (e) {
      _onError(e);
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  Future<void> _onSnapshot(
      String platform, QuerySnapshot<Map<String, dynamic>> snap) async {
    // Mapas planos (Timestamp -> ms) para poder enviarlos al isolate.
    _docsByPlatform[platform] = [for (final d in snap.docs) _plain(d.data())];
    _fromCacheByPlatform[platform] = snap.metadata.isFromCache;
    final events = [
      for (final p in _scope.platforms) ...?_docsByPlatform[p],
    ];
    final generation = ++_generation;
    final result = await compute(aggregateDashboard, events);
    // Si llegó otro snapshot mientras se calculaba, gana el más reciente.
    if (_disposed || generation != _generation) return;
    _planning = Map<String, dynamic>.from(result['planningAbandonment'] as Map);
    _peaks = Map<String, dynamic>.from(result['meetingPeakWindows'] as Map);
    _latency =
        Map<String, dynamic>.from(result['recommendationLatency'] as Map);
    _eventCount = result['eventCount'] as int;
    _updatedAt = DateTime.now();
    _error = null;
    _status = DashboardStatus.ready;
    _notify();
  }

  void _onError(Object error) {
    debugPrint('AnalyticsDashboardViewModel: $error');
    _error = error is FirebaseException && error.code == 'permission-denied'
        ? 'No permission to read analytics_events. Publish the Firestore rules that allow signed-in users to list FLUTTER and KOTLIN events.'
        : 'The analytics data could not be loaded. Check your connection.';
    if (_status == DashboardStatus.loading) _status = DashboardStatus.error;
    _notify();
  }

  /// Reintento completo tras un error (o al cambiar de alcance).
  void retry() {
    _cancelSubscriptions();
    _docsByPlatform.clear();
    _fromCacheByPlatform.clear();
    _generation++; // descarta cálculos en curso del alcance anterior
    _status = DashboardStatus.loading;
    _error = null;
    _notify();
    start();
  }

  void _cancelSubscriptions() {
    for (final sub in _subscriptions.values) {
      sub.cancel();
    }
    _subscriptions.clear();
  }

  static Map<String, dynamic> _plain(Map<String, dynamic> data) =>
      data.map((k, v) => MapEntry(k, _plainValue(v)));

  static Object? _plainValue(Object? v) {
    if (v is Timestamp) return v.millisecondsSinceEpoch;
    if (v is Map) {
      return v.map((k, value) => MapEntry(k.toString(), _plainValue(value)));
    }
    if (v is List) return v.map(_plainValue).toList();
    if (v is GeoPoint || v is DocumentReference) return v.toString();
    return v;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelSubscriptions();
    super.dispose();
  }
}
