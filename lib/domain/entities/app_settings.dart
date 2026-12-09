/// Which routing engine computes road-following polylines.
enum RoutingEngineType {
  /// Open Source Routing Machine (free, no API key).
  osrm,

  /// Google Directions API (requires an API key with billing enabled).
  google,

  /// Straight great-circle lines between waypoints (offline, no network).
  straightLine,
}

/// User preferences shown on the Settings screen.
class AppSettings {
  /// Creates settings. The defaults are what a fresh install uses.
  const AppSettings({
    this.jitterEnabled = true,
    this.jitterMeters = 2.0,
    this.accuracyNoiseEnabled = true,
    this.defaultVehicleId = 'car',
    this.defaultPlaybackSpeed = 1.0,
    this.routingEngine = RoutingEngineType.osrm,
    this.osrmBaseUrl = '',
    this.googleApiKey = '',
  });

  /// Adds random positional noise to every published fix.
  final bool jitterEnabled;

  /// Standard deviation of the positional jitter in meters.
  final double jitterMeters;

  /// Varies the reported accuracy radius slightly from fix to fix.
  final bool accuracyNoiseEnabled;

  /// Vehicle preselected for new routes.
  final String defaultVehicleId;

  /// Playback speed used when a simulation starts.
  final double defaultPlaybackSpeed;

  /// Selected routing engine.
  final RoutingEngineType routingEngine;

  /// Custom OSRM server, for example `http://192.168.1.10:5000`. Empty means
  /// the public FOSSGIS servers at routing.openstreetmap.de.
  final String osrmBaseUrl;

  /// Google Directions API key. Stored locally on the device only.
  final String googleApiKey;

  /// Returns a copy with the given fields replaced.
  AppSettings copyWith({
    bool? jitterEnabled,
    double? jitterMeters,
    bool? accuracyNoiseEnabled,
    String? defaultVehicleId,
    double? defaultPlaybackSpeed,
    RoutingEngineType? routingEngine,
    String? osrmBaseUrl,
    String? googleApiKey,
  }) => AppSettings(
    jitterEnabled: jitterEnabled ?? this.jitterEnabled,
    jitterMeters: jitterMeters ?? this.jitterMeters,
    accuracyNoiseEnabled: accuracyNoiseEnabled ?? this.accuracyNoiseEnabled,
    defaultVehicleId: defaultVehicleId ?? this.defaultVehicleId,
    defaultPlaybackSpeed: defaultPlaybackSpeed ?? this.defaultPlaybackSpeed,
    routingEngine: routingEngine ?? this.routingEngine,
    osrmBaseUrl: osrmBaseUrl ?? this.osrmBaseUrl,
    googleApiKey: googleApiKey ?? this.googleApiKey,
  );

  /// Deserializes settings, using defaults for missing keys so new settings
  /// can be added without a migration.
  factory AppSettings.fromJson(Map<String, dynamic> json) {
    const d = AppSettings();
    return AppSettings(
      jitterEnabled: json['jitterEnabled'] as bool? ?? d.jitterEnabled,
      jitterMeters:
          (json['jitterMeters'] as num?)?.toDouble() ?? d.jitterMeters,
      accuracyNoiseEnabled:
          json['accuracyNoiseEnabled'] as bool? ?? d.accuracyNoiseEnabled,
      defaultVehicleId:
          json['defaultVehicleId'] as String? ?? d.defaultVehicleId,
      defaultPlaybackSpeed:
          (json['defaultPlaybackSpeed'] as num?)?.toDouble() ??
          d.defaultPlaybackSpeed,
      routingEngine: RoutingEngineType.values.firstWhere(
        (e) => e.name == json['routingEngine'],
        orElse: () => d.routingEngine,
      ),
      osrmBaseUrl: json['osrmBaseUrl'] as String? ?? d.osrmBaseUrl,
      googleApiKey: json['googleApiKey'] as String? ?? d.googleApiKey,
    );
  }

  /// Serializes settings to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'jitterEnabled': jitterEnabled,
    'jitterMeters': jitterMeters,
    'accuracyNoiseEnabled': accuracyNoiseEnabled,
    'defaultVehicleId': defaultVehicleId,
    'defaultPlaybackSpeed': defaultPlaybackSpeed,
    'routingEngine': routingEngine.name,
    'osrmBaseUrl': osrmBaseUrl,
    'googleApiKey': googleApiKey,
  };
}
