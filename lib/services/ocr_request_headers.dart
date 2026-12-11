import 'package:firebase_app_check/firebase_app_check.dart';

Future<Map<String, String>> ocrRequestHeaders(
  String token, {
  Future<String?> Function()? obtenerAtestacion,
}) async {
  if (token.trim().isEmpty) {
    throw StateError('No hay una sesión de Firebase para el OCR.');
  }
  final attestation =
      await (obtenerAtestacion ?? () => FirebaseAppCheck.instance.getToken())();
  if (attestation == null || attestation.trim().isEmpty) {
    throw StateError('No se pudo verificar la aplicación para el OCR.');
  }
  return {'Authorization': 'Bearer $token', 'X-Firebase-AppCheck': attestation};
}
