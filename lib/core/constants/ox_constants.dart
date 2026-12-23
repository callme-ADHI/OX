/// Core constants and configuration values for Ox.
class OxConstants {
  OxConstants._();

  static const String appName = 'Ox';

  /// Turntable speed: one 360-degree revolution equals 30 seconds of track time.
  static const Duration vinylRotationPeriod = Duration(seconds: 30);
  static const double vinylSecondsPerRevolution = 30.0;

  /// Listen threshold (>30%) before a track increments local play history/count.
  static const double playCountThreshold = 0.30;

  /// Maximum concurrent download tasks executed simultaneously.
  static const int maxConcurrentDownloads = 2;

  /// Radial gesture navigation parameters.
  static const double radialBottomZoneHeight = 80.0;
  static const Duration radialHoldDuration = Duration(milliseconds: 150);
  static const double radialMoveCancelDistance = 20.0;
  static const double radialDeadzoneRadius = 50.0;
  static const double radialArcDegrees = 160.0;
  static const double radialMenuRadius = 170.0;

  /// Persistent layout spacing constants to clear mini-player & radial nav zone.
  static const double miniPlayerHeight = 64.0;
  static const double miniPlayerBottomOffset = 78.0;
  static const double listBottomClearance = 164.0;

  /// Optional static remote config URL holding updated YouTube client contexts.
  /// Update `extractor_config.json` in the repo to adjust client params without
  /// shipping an app update; extraction itself still executes 100% on-device.
  static const String remoteExtractorConfigUrl =
      'https://raw.githubusercontent.com/callme-ADHI/OX/main/extractor_config.json';

  /// Page indices corresponding to the 6 radial destinations.
  static const int pageHome = 0;
  static const int pageAllSongs = 1;
  static const int pagePlaylists = 2;
  static const int pageDownload = 3;
  static const int pageAllMp3 = 4;
  static const int pageSettings = 5;
}
