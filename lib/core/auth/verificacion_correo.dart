import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum EstadoEnvioVerificacion { enviado, espera, limitado, error }

class VerificacionCorreo extends ChangeNotifier {
  VerificacionCorreo({
    required this._auth,
    SharedPreferencesAsync? preferencias,
    DateTime Function()? reloj,
  }) : _preferencias = preferencias ?? SharedPreferencesAsync(),
       _reloj = reloj ?? DateTime.now;

  static final instance = VerificacionCorreo(auth: FirebaseAuth.instance);

  final FirebaseAuth _auth;
  final SharedPreferencesAsync _preferencias;
  final DateTime Function() _reloj;
  final _envios = <String>{};
  final _estados = <String, EstadoEnvioVerificacion>{};
  final _proximoEnvio = <String, int>{};
  Future<void>? _revision;
  String? _tokenPendiente;

  User? _cuenta(String uid) {
    final usuario = _auth.currentUser;
    if (usuario == null || usuario.uid != uid || usuario.email == null) {
      return null;
    }
    return usuario;
  }

  bool puedeContinuar(String uid) =>
      _cuenta(uid)?.emailVerified == true && _tokenPendiente != uid;

  String? correoPendiente(String uid) {
    final cuenta = _cuenta(uid);
    if (cuenta == null || (cuenta.emailVerified && _tokenPendiente != uid)) {
      return null;
    }
    return cuenta.email;
  }

  bool enviando(String uid) => _envios.contains(uid);
  EstadoEnvioVerificacion? estado(String uid) => _estados[uid];

  Future<void> enviar(String uid) async {
    if (_cuenta(uid)?.emailVerified != false || !_envios.add(uid)) return;
    notifyListeners();
    final llave = 'verificacion_correo_reenvio_$uid';
    final ahora = _reloj().millisecondsSinceEpoch;
    try {
      var almacenado = 0;
      try {
        almacenado = await _preferencias.getInt(llave) ?? 0;
      } catch (_) {
        // Firebase y el límite en memoria siguen disponibles.
      }
      final local = _proximoEnvio[uid] ?? 0;
      if (almacenado > ahora || local > ahora) {
        if (_estados[uid] != EstadoEnvioVerificacion.limitado) {
          _estados[uid] = EstadoEnvioVerificacion.espera;
        }
        return;
      }
      await _reservar(uid, llave, ahora, const Duration(minutes: 1));
      final cuenta = _cuenta(uid);
      if (cuenta == null || cuenta.emailVerified) return;
      await cuenta.sendEmailVerification();
      _estados[uid] = EstadoEnvioVerificacion.enviado;
    } on FirebaseAuthException catch (error) {
      if (error.code == 'too-many-requests' || error.code == 'quota-exceeded') {
        _estados[uid] = EstadoEnvioVerificacion.limitado;
        await _reservar(
          uid,
          llave,
          _reloj().millisecondsSinceEpoch,
          const Duration(minutes: 15),
        );
      } else {
        _estados[uid] = EstadoEnvioVerificacion.error;
      }
    } catch (_) {
      // Un fallo de envío no invalida el registro.
      _estados[uid] = EstadoEnvioVerificacion.error;
    } finally {
      _envios.remove(uid);
      notifyListeners();
    }
  }

  Future<void> _reservar(
    String uid,
    String llave,
    int ahora,
    Duration espera,
  ) async {
    final hasta = ahora + espera.inMilliseconds;
    _proximoEnvio[uid] = hasta;
    try {
      await _preferencias.setInt(llave, hasta);
    } catch (_) {
      // El límite en memoria cubre esta sesión si falla el almacenamiento.
    }
  }

  Future<void> actualizar(String uid) async {
    if (_revision case final enCurso?) return enCurso;
    if (correoPendiente(uid) == null) return;
    final tarea = _actualizar(uid);
    _revision = tarea;
    try {
      await tarea;
    } finally {
      _revision = null;
    }
  }

  Future<void> _actualizar(String uid) async {
    final usuario = _cuenta(uid);
    if (usuario == null) return;
    _tokenPendiente = uid;
    try {
      await usuario.reload();
      final actualizado = _cuenta(uid);
      if (actualizado?.emailVerified != true) return;
      final token = await actualizado!.getIdToken(true);
      if (_cuenta(uid) == null || token == null || token.isEmpty) return;
      _tokenPendiente = null;
      _estados.remove(uid);
      notifyListeners();
    } on FirebaseAuthException {
      // Se vuelve a consultar con la sesión actual al retomar la aplicación.
    }
  }
}
