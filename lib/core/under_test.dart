import 'dart:io';

/// True while `flutter test` runs (the runner sets the variable).
///
/// Automatic network work is skipped then: a real HTTP call under the fake
/// clock leaves Dio's timer pending and fails suites that only meant to look
/// at a screen.
final bool underFlutterTest = Platform.environment.containsKey('FLUTTER_TEST');
