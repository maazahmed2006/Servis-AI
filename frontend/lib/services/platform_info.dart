import 'package:flutter/foundation.dart';

/// True only in an Android app build. Uses [defaultTargetPlatform] (not
/// `dart:io`) so it compiles on web and is false there.
bool get isAndroidApp =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
