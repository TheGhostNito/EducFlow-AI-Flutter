import 'package:flutter/foundation.dart';

import 'core/config/app_environment_config.dart';
import 'main.dart' as app;

Future<void> main() async {
  const webProfile = bool.fromEnvironment('EDUFLOW_WEB_TESTING');
  if (!kIsWeb ||
      !webProfile ||
      AppEnvironmentConfig.environment != EducFlowEnvironment.testing) {
    throw StateError('Se requiere el perfil Web Testing.');
  }
  await app.main();
}
