import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'core/theme/app_theme.dart';
import 'web_app/web_home.dart';

/// The web app: `flutter build web -t lib/main_web.dart`. See `lib/web_app/`.
void main() {
  runApp(
    ProviderScope(
      overrides: <Override>[webStillsOverride],
      child: MaterialApp(
        title: 'LiftJudge',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        home: const WebHome(),
      ),
    ),
  );
}
