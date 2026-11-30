import 'package:flutter/foundation.dart';

/// Default API server. Override at build time:
///   flutter run --dart-define=API_BASE_URL=https://api.example.com
/// Users can also change it at runtime from the login screen / Settings.
String defaultServerUrl() {
  const fromEnv = String.fromEnvironment('API_BASE_URL');
  if (fromEnv.isNotEmpty) return fromEnv;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    // Android emulator's alias for the host machine's localhost.
    return 'http://10.0.2.2:5000';
  }
  return 'http://localhost:5000';
}
