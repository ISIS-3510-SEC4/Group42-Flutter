/// Which app's analytics events a dashboard reads (Sprint 4 · cross-platform).
///
/// Both apps write to the same `analytics_events` collection with
/// `platform` = `FLUTTER` or `KOTLIN` (see AnalyticsEvent). Before Sprint 4
/// every dashboard query was hard-coded to `platform == 'FLUTTER'`, so events
/// created from the Kotlin app never appeared in the Flutter app.
///
/// Each platform is read with its own query (`platform == X`): it is the
/// query shape the app already used (no new composite index) and the
/// security rules can prove it (`resource.data.platform in [...]`).
enum PlatformScope {
  all(['FLUTTER', 'KOTLIN'], 'Both apps'),
  flutter(['FLUTTER'], 'Flutter'),
  kotlin(['KOTLIN'], 'Kotlin');

  const PlatformScope(this.platforms, this.label);

  /// Values of the `platform` field included in this scope.
  final List<String> platforms;

  /// Text shown in the selector.
  final String label;
}
