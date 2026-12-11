import 'dart:async';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum HorarioOcrStage {
  selection('local'),
  upload('supabase'),
  authentication('firebaseAuth'),
  vision('supabase'),
  gemini('firebaseAi'),
  validation('local'),
  analysis(null),
  deletion('supabase');

  const HorarioOcrStage(this.provider);
  final String? provider;
}

enum HorarioOcrFailureKind {
  deadline,
  inProgress,
  connection,
  session,
  permission,
  quota,
  file,
  vision,
  gemini,
  invalidResponse,
  unexpected,
}

typedef HorarioOcrFailureLogger = void Function(HorarioOcrFailure failure);

/// Only controlled codes and numeric statuses cross the diagnostics boundary.
/// Never retains the original exception, payload, document or stack trace.
class HorarioOcrFailure implements Exception {
  const HorarioOcrFailure._(
    this.stage,
    this.kind,
    this.code, {
    this.retryable = false,
  });

  static const sessionUnavailable = HorarioOcrFailure._(
    HorarioOcrStage.authentication,
    HorarioOcrFailureKind.session,
    'session_unavailable',
  );

  factory HorarioOcrFailure.deadline(
    HorarioOcrStage stage, {
    bool retryable = false,
  }) => HorarioOcrFailure._(
    stage,
    HorarioOcrFailureKind.deadline,
    'deadline_exceeded',
    retryable: retryable,
  );

  static const inProgress = HorarioOcrFailure._(
    HorarioOcrStage.analysis,
    HorarioOcrFailureKind.inProgress,
    'analysis_in_progress',
  );
  static const sessionChanged = HorarioOcrFailure._(
    HorarioOcrStage.authentication,
    HorarioOcrFailureKind.session,
    'session_changed',
  );
  static const truncated = HorarioOcrFailure._(
    HorarioOcrStage.gemini,
    HorarioOcrFailureKind.invalidResponse,
    'max_tokens',
    retryable: true,
  );
  static const visionRejected = HorarioOcrFailure._(
    HorarioOcrStage.vision,
    HorarioOcrFailureKind.vision,
    'ocr_rejected',
    retryable: true,
  );
  static const noSubjects = HorarioOcrFailure._(
    HorarioOcrStage.validation,
    HorarioOcrFailureKind.invalidResponse,
    'no_subjects',
    retryable: true,
  );

  final HorarioOcrStage stage;
  final HorarioOcrFailureKind kind;
  final String code;
  final bool retryable;

  static Future<T> at<T>(
    HorarioOcrStage stage,
    FutureOr<T> Function() operation,
  ) async {
    try {
      return await operation();
    } catch (error) {
      throw HorarioOcrFailure.from(error, stage: stage);
    }
  }

  factory HorarioOcrFailure.from(
    Object error, {
    required HorarioOcrStage stage,
  }) {
    if (error is HorarioOcrFailure) return error;

    HorarioOcrFailure failure(
      HorarioOcrFailureKind kind,
      String code, {
      bool retryable = false,
    }) => HorarioOcrFailure._(stage, kind, code, retryable: retryable);

    final status = switch (error) {
      FunctionException value => value.status,
      StorageException value => int.tryParse(value.statusCode ?? ''),
      QuotaExceeded _ => 429,
      FirebaseAIException value when stage == HorarioOcrStage.gemini =>
        int.tryParse(
          RegExp(r'^Server Error \[([1-5]\d{2})\]:')
                  .firstMatch(value.message)
                  ?.group(1) ??
              '',
        ),
      _ => null,
    };

    switch (status) {
      case 0 when error is FunctionException:
        return failure(
          HorarioOcrFailureKind.connection,
          'transport',
          retryable: true,
        );
      case 401:
        // A rejection from Gemini does not establish that Firebase Auth expired.
        return failure(
          stage == HorarioOcrStage.gemini
              ? HorarioOcrFailureKind.permission
              : HorarioOcrFailureKind.session,
          'http_401',
        );
      case 403:
        return failure(HorarioOcrFailureKind.permission, 'http_403');
      case 429:
        final details = error is FunctionsHttpException ? error.details : null;
        final reason = details is Map && details['quotaBlocked'] == true
            ? details['quotaReason']
            : null;
        return failure(HorarioOcrFailureKind.quota, switch (reason) {
          'daily_limit' => 'daily_limit',
          'monthly_limit' => 'monthly_limit',
          _ => 'http_429',
        }, retryable: true);
      case 400 when stage == HorarioOcrStage.vision:
        final details = error is FunctionsHttpException ? error.details : null;
        if (details is Map &&
            details['maxPdfPages'] == 5 &&
            details['pageCount'] is int &&
            (details['pageCount'] as int) > 5) {
          return failure(HorarioOcrFailureKind.file, 'pdf_page_limit');
        }
      case 413 || 415 when stage != HorarioOcrStage.gemini:
        return failure(HorarioOcrFailureKind.file, 'http_$status');
    }

    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'network-request-failed':
          return failure(
            HorarioOcrFailureKind.connection,
            'network-request-failed',
            retryable: true,
          );
        case 'user-token-expired' || 'invalid-user-token' || 'user-not-found':
          return failure(HorarioOcrFailureKind.session, error.code);
        case 'user-disabled':
          return failure(HorarioOcrFailureKind.permission, 'user-disabled');
      }
    }
    if (error is TimeoutException ||
        const {
          'SocketException',
          '_ClientSocketException',
          'ClientException',
          'HandshakeException',
        }.contains(error.runtimeType.toString())) {
      return failure(
        HorarioOcrFailureKind.connection,
        error is TimeoutException ? 'timeout' : 'transport',
        retryable: true,
      );
    }
    if (error is ArgumentError &&
        (stage == HorarioOcrStage.selection ||
            stage == HorarioOcrStage.upload)) {
      return failure(HorarioOcrFailureKind.file, 'invalid_file');
    }
    if (error is FormatException || error is FirebaseAISdkException) {
      return failure(
        HorarioOcrFailureKind.invalidResponse,
        'invalid_response',
        retryable: true,
      );
    }
    final httpCode = status != null && status >= 100 && status <= 599
        ? 'http_$status'
        : null;
    if (stage == HorarioOcrStage.vision && error is FunctionException) {
      return failure(
        HorarioOcrFailureKind.vision,
        httpCode ?? 'ocr_request_failed',
        retryable: status != null && status >= 500 && status <= 599,
      );
    }
    if (stage == HorarioOcrStage.gemini && error is FirebaseAIException) {
      return failure(
        HorarioOcrFailureKind.gemini,
        httpCode ?? 'gemini_request_failed',
        retryable: status != null ? status >= 500 : error is ServerException,
      );
    }
    return failure(
      HorarioOcrFailureKind.unexpected,
      httpCode ?? 'unexpected',
      retryable: true,
    );
  }

  Map<String, Object?> toSafeLog() => {
    'stage': stage.name,
    'provider': stage.provider,
    'category': kind.name,
    'code': code,
    'retryable': retryable,
  };

  static void logLocally(HorarioOcrFailure failure) {
    debugPrint('[EducFlow AI][schedule_ocr_failure] ${failure.toSafeLog()}');
  }

  String userMessage({required bool spanish, bool canRetry = true}) {
    if (code == 'pdf_page_limit') {
      return spanish
          ? 'Elige un PDF de hasta cinco páginas.'
          : 'Choose a PDF with up to five pages.';
    }
    final (es, en) = switch (kind) {
      HorarioOcrFailureKind.deadline => switch (stage) {
        HorarioOcrStage.upload => (
          'Se agotó el tiempo de espera al subir el documento.',
          'The wait for the document upload timed out.',
        ),
        HorarioOcrStage.authentication => (
          'Se agotó el tiempo de espera al verificar tu sesión.',
          'The wait to verify your session timed out.',
        ),
        HorarioOcrStage.vision => (
          'Se agotó el tiempo de espera al leer el documento.',
          'The wait for the document reading service timed out.',
        ),
        _ => (
          'Se agotó el tiempo de espera al interpretar el horario con Gemini.',
          'The wait for Gemini to interpret the schedule timed out.',
        ),
      },
      HorarioOcrFailureKind.inProgress => (
        'Todavía hay un análisis pendiente.',
        'A schedule analysis is still pending.',
      ),
      HorarioOcrFailureKind.connection => (
        canRetry
            ? 'Revisa tu conexión y vuelve a intentar.'
            : 'Revisa tu conexión.',
        canRetry
            ? 'Check your connection and try again.'
            : 'Check your connection.',
      ),
      HorarioOcrFailureKind.session => (
        'Vuelve a iniciar sesión para analizar tu horario.',
        'Sign in again to analyze your schedule.',
      ),
      HorarioOcrFailureKind.permission => (
        'No pudimos verificar tu acceso. Si el problema continúa, contacta a soporte.',
        'We could not verify your access. If the problem continues, contact support.',
      ),
      HorarioOcrFailureKind.quota => (
        canRetry
            ? 'Se alcanzó un límite de análisis. Inténtalo más tarde.'
            : 'Se alcanzó un límite de análisis.',
        canRetry
            ? 'An analysis limit was reached. Please try again later.'
            : 'An analysis limit was reached.',
      ),
      HorarioOcrFailureKind.file => (
        'Elige un PDF, JPEG, PNG o WebP válido de hasta 10 MB.',
        'Choose a valid PDF, JPEG, PNG or WebP file up to 10 MB.',
      ),
      HorarioOcrFailureKind.vision => (
        'El servicio de lectura del documento no pudo completar el análisis.',
        'The document reading service could not complete the analysis.',
      ),
      HorarioOcrFailureKind.gemini => (
        'Gemini no pudo interpretar el horario en este momento.',
        'Gemini could not interpret the schedule right now.',
      ),
      HorarioOcrFailureKind.invalidResponse => (
        canRetry
            ? 'No obtuvimos un resultado de horario utilizable. Intenta de nuevo o selecciona otro documento.'
            : 'No obtuvimos un resultado de horario utilizable.',
        canRetry
            ? 'We did not get a usable schedule result. Try again or choose another document.'
            : 'We did not get a usable schedule result.',
      ),
      HorarioOcrFailureKind.unexpected => (
        canRetry
            ? 'No pudimos completar la operación. Inténtalo de nuevo.'
            : 'No pudimos completar la operación.',
        canRetry
            ? 'We could not complete the operation. Please try again.'
            : 'We could not complete the operation.',
      ),
    };
    return spanish ? es : en;
  }
}
