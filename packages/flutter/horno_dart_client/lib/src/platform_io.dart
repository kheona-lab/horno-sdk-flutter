import 'dart:io';

/// The Dart version and the system, as `dart 3.11.5; macos`.
String platformDetail() =>
    'dart ${Platform.version.split(' ').first}; ${Platform.operatingSystem}';
