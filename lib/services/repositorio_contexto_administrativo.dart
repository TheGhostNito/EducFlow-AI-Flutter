import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/contexto_administrativo.dart';

abstract interface class RepositorioContextoAdministrativo {
  Future<ContextoAdministrativo> obtener(String uid);
}

class ContextoAdministrativoSupabase
    implements RepositorioContextoAdministrativo {
  const ContextoAdministrativoSupabase(this._cliente);

  final SupabaseClient _cliente;

  @override
  Future<ContextoAdministrativo> obtener(String uid) async {
    final respuesta = await _cliente
        .rpc<Object?>('admin_contexto_actual')
        .timeout(const Duration(seconds: 8));
    return ContextoAdministrativo.desdeRpc(respuesta, uid: uid);
  }
}
