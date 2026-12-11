import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../firebase_options.dart';
import '../../firebase_options_testing.dart';

enum EducFlowEnvironment { production, testing }

class AppEnvironmentConfig {
  const AppEnvironmentConfig._();

  static const _androidEnvironmentChannel = MethodChannel(
    'educflow/environment',
  );

  static const _environmentName = String.fromEnvironment(
    'EDUFLOW_APP_ENVIRONMENT',
    defaultValue: 'production',
  );
  static const _testing = _environmentName == 'testing';

  static const productionFirebaseProjectId = 'educflow-ai';
  static const testingFirebaseProjectId = 'eduflow-ai-testing';
  static const productionFirebaseAndroidAppId =
      '1:621346416674:android:ebdfb4dcdf7d41c8dd027b';
  static const testingFirebaseAndroidAppId =
      '1:495312343955:android:3ca51a17095d2702f9ce66';
  static const testingFirebaseWebAppId =
      '1:495312343955:web:b5e677017f65d3f5f9ce66';
  static const productionAndroidPackage = 'com.martinrozas.eduflowai';
  static const testingAndroidPackage = 'com.martinrozas.eduflowai.testing';
  static const productionSupabaseProjectRef = 'ubjmdfwkjgblnjgmufpc';
  static const testingSupabaseProjectRef = 'oxrvksaljxcwdhkeapej';

  static EducFlowEnvironment get environment => switch (_environmentName) {
    'production' => EducFlowEnvironment.production,
    'testing' => EducFlowEnvironment.testing,
    _ => throw StateError(
      'EDUFLOW_APP_ENVIRONMENT debe ser production o testing.',
    ),
  };

  static FirebaseOptions get firebaseOptions {
    if (_environmentName == 'production') {
      return DefaultFirebaseOptions.currentPlatform;
    }
    if (_environmentName != 'testing') {
      throw StateError(
        'EDUFLOW_APP_ENVIRONMENT debe ser production o testing.',
      );
    }
    if (kIsWeb) return TestingFirebaseOptions.web;
    if (defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError(
        'El entorno Testing está habilitado para Android y Web.',
      );
    }
    return TestingFirebaseOptions.android;
  }

  static String get expectedFirebaseProjectId =>
      _testing ? testingFirebaseProjectId : productionFirebaseProjectId;

  static String get expectedFirebaseAppId =>
      _testing ? testingFirebaseAndroidAppId : productionFirebaseAndroidAppId;

  static String get expectedSupabaseProjectRef =>
      _testing ? testingSupabaseProjectRef : productionSupabaseProjectRef;

  static String get expectedAndroidPackage =>
      _testing ? testingAndroidPackage : productionAndroidPackage;

  static Future<({String version, String compilacion})?>
  consultarCompilacion() async {
    Map<Object?, Object?>? datos;
    if (kIsWeb) {
      final respuesta = await http
          .get(Uri.base.resolve('version.json'))
          .timeout(const Duration(seconds: 5));
      if (respuesta.statusCode == 200) {
        datos = jsonDecode(respuesta.body) as Map;
      }
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      datos = await _androidEnvironmentChannel.invokeMapMethod('getBuildInfo');
    }
    final version = datos?['version'];
    final compilacion = datos?['build_number'];
    if (version is! String || compilacion == null) return null;
    return (version: version, compilacion: '$compilacion');
  }

  static Future<void> validateNativeEnvironment() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final applicationId = await _androidEnvironmentChannel.invokeMethod<String>(
      'getApplicationId',
    );
    if (applicationId == null || applicationId.isEmpty) {
      throw StateError('Android no informó el identificador de la aplicación.');
    }
    validateAndroidPackage(
      actualPackage: applicationId,
      expectedPackage: expectedAndroidPackage,
    );
  }

  static void validateFirebase(FirebaseOptions actual) {
    if (actual.projectId != expectedFirebaseProjectId) {
      throw StateError(
        'Firebase no coincide con el entorno ${environment.name}.',
      );
    }
    if (kIsWeb && _testing) {
      if (actual != TestingFirebaseOptions.web) {
        throw StateError('Firebase Web no coincide con la app de Testing.');
      }
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      validateAndroidFirebaseAppId(
        actualAppId: actual.appId,
        expectedAppId: expectedFirebaseAppId,
      );
    }
  }

  static void validateSupabaseUrl(String actualUrl) {
    final destino = 'https://$expectedSupabaseProjectRef.supabase.co';
    if (actualUrl != destino && actualUrl != '$destino/') {
      throw StateError(
        'El origen de Supabase no coincide con el entorno ${environment.name}.',
      );
    }
  }

  static void validateSupabaseProjectRef(String actualProjectRef) {
    if (actualProjectRef != expectedSupabaseProjectRef) {
      throw StateError(
        'Supabase no coincide con el entorno ${environment.name}.',
      );
    }
  }

  @visibleForTesting
  static void validateAndroidFirebaseAppId({
    required String actualAppId,
    required String expectedAppId,
  }) {
    if (actualAppId != expectedAppId) {
      throw StateError(
        'La aplicación Firebase Android no coincide con el flavor activo.',
      );
    }
  }

  @visibleForTesting
  static void validateAndroidPackage({
    required String actualPackage,
    required String expectedPackage,
  }) {
    if (actualPackage != expectedPackage) {
      throw StateError(
        'El paquete Android no coincide con el entorno seleccionado.',
      );
    }
  }
}
