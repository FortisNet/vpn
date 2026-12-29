import 'dart:io';

/// Flutter supplies these from the package version or the build overrides.
/// They describe the client release, never a user, subscription or device.
abstract final class AppRelease {
  static const version = String.fromEnvironment('FLUTTER_BUILD_NAME');
  static const build = String.fromEnvironment('FLUTTER_BUILD_NUMBER');
  static String get release =>
      version.isEmpty || build.isEmpty ? 'unknown' : '$version+$build';
  static String get platform => Platform.operatingSystem;
}

extension FortisRequest on HttpClientRequest {
  /// Apply before sending any bytes. Only FortisNet API calls use this
  /// policy. Never forward app metadata or credentials to a redirect.
  void prepareFortisRequest() {
    followRedirects = false;
    headers.set('X-Fortis-App', AppRelease.release);
    headers.set('X-Fortis-Platform', AppRelease.platform);
  }
}
