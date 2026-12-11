import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/contexto_administrativo.dart';
import '../../services/time_format_service.dart';
import '../../widgets/comunicado_estudiantil.dart';
import '../session/mantenimiento_page.dart';
import '../../services/repositorio_panel_administrativo.dart';
import '../../services/sincronizacion_ayuda.dart';
import '../../widgets/app_status_snackbar.dart';
import '../../widgets/app_search_field.dart';
import '../../widgets/app_section_heading.dart';
import '../../widgets/app_surface_card.dart';
import '../ayuda/adjuntos_reporte_ayuda.dart';
import '../ayuda/detalle_reporte_ayuda.dart';
import '../ayuda/formulario_ayuda.dart';
import '../session/cuenta_suspendida_page.dart';
import 'permisos_administrativos.dart';
import 'selector_periodo_auditoria.dart';

enum ModuloAdministrativo {
  administradores(
    'Administradores',
    'Administrators',
    Icons.admin_panel_settings_outlined,
    'administradores.consultar',
  ),
  usuarios('Usuarios', 'Users', Icons.people_outline, 'usuarios.consultar'),
  solicitudes(
    'Solicitudes',
    'Requests',
    Icons.inbox_outlined,
    'solicitudes.propias.consultar',
  ),
  auditoria(
    'Auditoría',
    'Audit log',
    Icons.fact_check_outlined,
    'auditoria.consultar',
  ),
  mantenimiento(
    'Mantenimiento',
    'Maintenance',
    Icons.build_outlined,
    'mantenimiento.gestionar',
  ),
  mensajes(
    'Comunicados',
    'Announcements',
    Icons.campaign_outlined,
    'mensajes.publicar',
  ),
  notificaciones(
    'Notificaciones',
    'Notifications',
    Icons.notifications_none,
    'notificaciones.individuales',
  );

  const ModuloAdministrativo(this.es, this.en, this.icono, this.permiso);
  final String es;
  final String en;
  final IconData icono;
  final String permiso;
  String get titulo => textoAyuda(es, en);
}

class ModuloAdministrativoView extends StatefulWidget {
  const ModuloAdministrativoView({
    super.key,
    required this.modulo,
    required this.contexto,
    required this.repositorio,
    this.solicitudDestacada,
    this.solicitudCritica,
  });

  final ModuloAdministrativo modulo;
  final ContextoAdministrativo contexto;
  final RepositorioPanelAdministrativo repositorio;
  final String? solicitudDestacada;
  final bool? solicitudCritica;

  @override
  State<ModuloAdministrativoView> createState() =>
      _ModuloAdministrativoViewState();
}

class _ModuloAdministrativoViewState extends State<ModuloAdministrativoView> {
  final _busqueda = TextEditingController();
  Timer? _demoraBusqueda;
  String _estadoUsuario = 'todos';
  String _filtroSolicitud = 'todas';
  String _filtroComunicacion = 'todas';
  String? _auditoriaAccion;
  String? _auditoriaActor;
  String? _auditoriaResultado;
  DateTimeRange? _auditoriaPeriodo;
  final _motivoMantenimiento = TextEditingController();
  final _tituloMantenimiento = TextEditingController();
  final _mensajeMantenimiento = TextEditingController();
  bool _mantenimientoInmediato = true;
  DateTime? _inicioMantenimiento;
  DateTime? _finMantenimiento;
  bool _previsualizarMantenimiento = false;
  Future<DatosRpc>? _historialMantenimiento;
  DatosRpc? _mantenimientoSincronizado;
  late Future<DatosRpc> _datos = _consultar();
  late bool _criticas =
      widget.solicitudCritica ??
      (widget.contexto.esTitular && _permite('solicitudes.criticas.resolver'));
  bool _ocupado = false;
  bool _sincronizando = false;
  DatosRpc? _cursorActual;
  final _cursorPrevio = <DatosRpc?>[];
  String? _idPublicacion;
  final _recuperaciones = <String, String>{};
  (String, String, String?, DateTime?)? _borradorPublicacion;
  final _operacionesDirectas = <String, String>{};
  String? _filtroRol;
  late String? _filtroEstado = widget.contexto.esTitular ? 'activo' : null;

  RepositorioOperacionesTitular? get _titular => switch (_repo) {
    final RepositorioOperacionesTitular repo when widget.contexto.esTitular =>
      repo,
    _ => null,
  };

  Future<void> _ejecutarDirecta(String accion, DatosRpc datos) async {
    final clave = jsonEncode([accion, datos]);
    final id = _operacionesDirectas.putIfAbsent(
      clave,
      idOperacionAdministrativa,
    );
    try {
      await _titular!.ejecutarComoTitular(id, accion, datos);
    } on OperacionIdentidadException catch (error) {
      if (error.codigo == 'mantenimiento_rechazado') {
        _operacionesDirectas.remove(clave);
      }
      rethrow;
    }
    _operacionesDirectas.remove(clave);
  }

  RepositorioPanelAdministrativo get _repo => widget.repositorio;
  bool _permite(String permiso) => widget.contexto.permite(permiso);

  Future<DatosRpc> _consultar({DatosRpc? cursor}) async =>
      switch (widget.modulo) {
        ModuloAdministrativo.administradores => _consultarAdministradores(),
        ModuloAdministrativo.usuarios => {
          'filas': await _repo.usuarios(_busqueda.text.trim()),
        },
        ModuloAdministrativo.solicitudes => _consultarSolicitudes(cursor),
        ModuloAdministrativo.auditoria => _consultarAuditoria(cursor),
        ModuloAdministrativo.mantenimiento => _repo.mantenimiento(),
        _ => _repo.operaciones(),
      };

  Future<DatosRpc> _consultarAuditoria(DatosRpc? cursor) {
    final repo = _repo;
    if (!widget.contexto.esTitular || repo is! ConsultasTitular) {
      return repo.auditoria(cursor: cursor);
    }
    final fin = _auditoriaPeriodo?.end;
    final consulta = _busqueda.text.trim();
    return (repo as ConsultasTitular).filtrarAuditoria(
      cursor: cursor,
      consulta: consulta.isEmpty ? null : consulta,
      accion: _auditoriaAccion,
      actor: _auditoriaActor,
      resultado: _auditoriaResultado,
      desde: _auditoriaPeriodo?.start,
      hasta: fin == null ? null : DateTime(fin.year, fin.month, fin.day + 1),
    );
  }

  Future<DatosRpc> _consultarAdministradores() async {
    final filas = await _repo.administradores();
    if (!_permite('administradores.crear')) return {'filas': filas};
    try {
      return {'filas': filas, 'altas': await _repo.altas()};
    } catch (_) {
      return {'filas': filas, 'altas_no_disponibles': true};
    }
  }

  Future<DatosRpc> _consultarSolicitudes(DatosRpc? cursor) async {
    final criticas = _criticas;
    final resultado = await _repo.solicitudes(
      criticas: criticas,
      cursor: cursor,
    );
    if (!criticas) return resultado;
    try {
      final filas = filasRpc(resultado['solicitudes']);
      final contratoActual = filas.every(
        (fila) => fila.containsKey('ejecutado_en'),
      );
      final operacion = contratoActual
          ? const <String, dynamic>{}
          : await _repo.operaciones(
              solicitudes: filas.map((fila) => fila['id'] as String).toList(),
            );
      final ejecutadas =
          (operacion['solicitudes_ejecutadas'] as List?) ?? const [];
      final vencidas = (operacion['solicitudes_vencidas'] as List?) ?? const [];
      final ordenadas = [
        for (final fila in filas)
          {
            ...fila,
            'ejecutada':
                fila['ejecutado_en'] != null || ejecutadas.contains(fila['id']),
            'vencida':
                fila['vencido_en'] != null ||
                vencidas.contains(fila['id']) ||
                (fila['ejecutado_en'] == null &&
                    DateTime.tryParse(
                          '${_datosOpcionales(fila['ventana'])['fin']}',
                        )?.isBefore(DateTime.now()) ==
                        true),
          },
      ];
      if (widget.contexto.esTitular) {
        int prioridad(DatosRpc fila) => switch (fila) {
          {'estado': 'pendiente', 'vencida': false} => 0,
          {'estado': 'aprobada', 'ejecutada': false, 'vencida': false} => 1,
          _ => 2,
        };
        return {
          ...resultado,
          'hay_ejecutor_operativo': true,
          'solicitudes': [
            for (var i = 0; i < 3; i++)
              ...ordenadas.where((fila) => prioridad(fila) == i),
          ],
        };
      }
      return {
        ...resultado,
        'hay_ejecutor_operativo': true,
        'solicitudes': ordenadas,
      };
    } catch (_) {
      return resultado;
    }
  }

  void _cargar({DatosRpc? cursor, bool reiniciar = false}) {
    _demoraBusqueda?.cancel();
    if (reiniciar) _cursorPrevio.clear();
    _cursorActual = cursor;
    setState(() {
      _mantenimientoSincronizado = null;
      _datos = _consultar(cursor: cursor);
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.contexto.esTitular &&
        (widget.modulo == ModuloAdministrativo.solicitudes ||
            widget.modulo == ModuloAdministrativo.mantenimiento)) {
      SincronizacionAyuda.instance.addListener(_sincronizar);
    }
  }

  Future<void> _sincronizar() async {
    if (!mounted ||
        _ocupado ||
        _sincronizando ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final anterior = _datos;
    _sincronizando = true;
    try {
      final datos = await _consultar(cursor: _cursorActual);
      if (mounted && !_ocupado && identical(_datos, anterior)) {
        setState(() {
          if (widget.modulo == ModuloAdministrativo.mantenimiento) {
            _mantenimientoSincronizado = datos;
          } else {
            _datos = Future.value(datos);
          }
        });
      }
    } catch (_) {
      // Conservar el último estado confirmado.
    } finally {
      _sincronizando = false;
    }
  }

  @override
  void dispose() {
    SincronizacionAyuda.instance.removeListener(_sincronizar);
    _demoraBusqueda?.cancel();
    _busqueda.dispose();
    _motivoMantenimiento.dispose();
    _tituloMantenimiento.dispose();
    _mensajeMantenimiento.dispose();
    super.dispose();
  }

  Future<void> _accion(
    Future<String> Function() llamada, {
    String? procesamiento,
  }) async {
    if (_ocupado || !mounted) return;
    setState(() => _ocupado = true);
    final navegador = Navigator.of(context);
    final espera = procesamiento == null
        ? null
        : DialogRoute<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => PopScope(
              canPop: false,
              child: AlertDialog(
                title: Semantics(liveRegion: true, child: Text(procesamiento)),
                content: const LinearProgressIndicator(),
              ),
            ),
          );
    if (espera != null) unawaited(navegador.push(espera));
    try {
      final mensaje = await llamada();
      if (!mounted) return;
      showAppStatusSnackBar(context, message: mensaje);
      _cargar(reiniciar: true);
    } catch (error) {
      if (mounted) {
        final comunicado = switch (error) {
          OperacionIdentidadException(codigo: 'mantenimiento_rechazado') =>
            textoAyuda(
              'El mantenimiento no se aplicó. Revisa la ventana antes de intentarlo otra vez.',
              'Maintenance did not take effect. Review the window before trying again.',
            ),
          OperacionIdentidadException(codigo: 'envio_incierto') => textoAyuda(
            'El proveedor no confirmó el envío. Evita reenviarlo hasta revisar su estado.',
            'The provider did not confirm the email. Check its status before resending.',
          ),
          OperacionIdentidadException(codigo: 'ejecutor_cerrado') => textoAyuda(
            'El ejecutor de identidad está cerrado.',
            'The identity worker is disabled.',
          ),
          OperacionIdentidadException(
            codigo: 'ejecutor_no_disponible' ||
                'ejecutor_sin_configuracion' ||
                'entorno_invalido',
          ) =>
            textoAyuda(
              'El servicio de identidad no está disponible en este entorno.',
              'The identity service is unavailable in this environment.',
            ),
          OperacionIdentidadException(codigo: 'recuperacion_no_disponible') =>
            textoAyuda(
              'Firebase no tiene una cuenta habilitada con correo para esta recuperación.',
              'Firebase has no enabled account with an email for this recovery.',
            ),
          OperacionIdentidadException(codigo: 'proveedor_rechazo') =>
            textoAyuda(
              'Firebase rechazó la solicitud. Revisa el registro de la operación.',
              'Firebase rejected the request. Check the operation log.',
            ),
          OperacionIdentidadException(codigo: 'temporalmente_limitado') =>
            textoAyuda(
              'Ya existe una solicitud reciente o sin confirmación para esta cuenta.',
              'This account already has a recent or unconfirmed request.',
            ),
          OperacionIdentidadException(codigo: 'sesion_invalida') => textoAyuda(
            'El servicio de identidad rechazó la sesión. Vuelve a iniciar sesión.',
            'The identity service rejected the session. Sign in again.',
          ),
          OperacionIdentidadException(
            codigo: 'datos_pendientes' || 'condiciones_no_cumplidas',
          ) =>
            textoAyuda(
              'Revisa las condiciones y los datos pendientes del expediente.',
              'Check the account prerequisites and any remaining records.',
            ),
          _ => textoAyuda(
            'No se confirmó la operación. Revisa el estado antes de reintentar.',
            'The operation was not confirmed. Check its status before retrying.',
          ),
        };
        showAppStatusSnackBar(
          context,
          type: AppStatusType.error,
          message: comunicado,
        );
        if (procesamiento != null ||
            error is OperacionIdentidadException &&
                error.codigo == 'envio_incierto') {
          _cargar(reiniciar: true);
        }
      }
    } finally {
      if (espera != null && mounted) {
        await _datos.then<void>((_) {}, onError: (Object _) {});
      }
      if (espera?.isActive == true && navegador.mounted) {
        navegador.removeRoute(espera!);
      }
      if (mounted) setState(() => _ocupado = false);
    }
  }

  CampoAyuda get _motivo =>
      CampoAyuda(textoAyuda('Motivo', 'Reason'), minimo: 5, lineas: 2);
  static const _roles = {'AP': 'AP', 'AS': 'AS', 'AN': 'AN'};
  static final _formatoCorreo = RegExp(r'^[^@\s]+@[^@\s.]+(?:[.][^@\s.]+)+$');

  Future<void> _permisos(DatosRpc fila) async {
    final uid = fila['usuario_uid'] as String;
    late List<DatosRpc> permisos;
    try {
      permisos = await _repo.permisosCuenta(uid);
    } catch (_) {
      if (mounted) {
        showAppStatusSnackBar(
          context,
          type: AppStatusType.error,
          message: textoAyuda(
            'No se pudieron cargar los permisos.',
            'Permissions could not be loaded.',
          ),
        );
      }
      return;
    }
    if (!mounted || permisos.isEmpty) return;
    final porCodigo = {
      for (final permiso in permisos) permiso['codigo'] as String: permiso,
    };
    final grupos = agruparPermisosAdministrativos(porCodigo.keys);
    final codigo = await showDialog<String>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 510, maxHeight: 620),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              AppSectionHeading(
                title: textoAyuda(
                  'Permisos de la cuenta',
                  'Account permissions',
                ),
                subtitle: '${fila['nombre']} · ${_nombreRol('${fila['rol']}')}',
              ),
              const SizedBox(height: 8),
              Text(
                textoAyuda(
                  'Los cambios se aplican exclusivamente a esta cuenta.',
                  'Changes apply only to this account.',
                ),
              ),
              for (final grupo in grupos.entries)
                ExpansionTile(
                  leading: Icon(grupo.key.$1),
                  title: Text(grupo.key.$2),
                  children: [
                    for (final permiso in grupo.value)
                      ListTile(
                        title: Text(nombrePermisoAdministrativo(permiso)),
                        subtitle: Text(
                          porCodigo[permiso]!['habilitado'] == true
                              ? textoAyuda('Habilitado', 'Enabled')
                              : textoAyuda('Suspendido', 'Suspended'),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.pop(context, permiso),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || codigo == null) return;
    final restaurar = porCodigo[codigo]!['habilitado'] != true;
    final titulo = restaurar
        ? textoAyuda(
            'Restaurar permiso de la cuenta',
            'Restore account permission',
          )
        : textoAyuda(
            'Suspender permiso de la cuenta',
            'Suspend account permission',
          );
    final seleccion = await formularioAyuda(
      context,
      titulo: titulo,
      descripcion: '${fila['nombre']} · ${nombrePermisoAdministrativo(codigo)}',
      confirmar: titulo,
      campos: [_motivo],
    );
    if (seleccion == null || !mounted) return;
    await _accion(() async {
      await _repo.configurarPermiso(uid, codigo, restaurar, seleccion.single);
      return textoAyuda('Permiso actualizado', 'Permission updated');
    });
  }

  Future<void> _recuperar(String uid, String nombre, String? correo) async {
    final correoValido = correo != null && _formatoCorreo.hasMatch(correo);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        title: Text(textoAyuda('Recuperar contraseña', 'Reset password')),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _datoCuenta(
                textoAyuda('Nombre del estudiante', 'Student name'),
                nombre,
              ),
              _datoCuenta(textoAyuda('UID de la cuenta', 'Account UID'), uid),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _copiarUid(uid),
                  icon: const Icon(Icons.copy_outlined),
                  label: Text(textoAyuda('Copiar UID', 'Copy UID')),
                ),
              ),
              _datoCuenta(
                textoAyuda(
                  'Correo electrónico registrado',
                  'Registered email address',
                ),
                correo == null || correo.isEmpty
                    ? textoAyuda('Sin correo registrado', 'No registered email')
                    : correo,
              ),
              if (!correoValido)
                Text(
                  textoAyuda(
                    'La cuenta requiere un correo registrado válido para solicitar el enlace.',
                    'The account needs a valid registered email address to request a reset link.',
                  ),
                ),
              Text(
                textoAyuda(
                  'Firebase enviará el enlace al correo registrado en la cuenta. La administración no tiene acceso a la contraseña actual.',
                  'Firebase will send the link to the email registered for the account. Administrators cannot access the current password.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo, false),
            child: Text(textoAyuda('Cerrar', 'Close')),
          ),
          FilledButton(
            onPressed: correoValido ? () => Navigator.pop(dialogo, true) : null,
            child: Text(
              textoAyuda(
                'Enviar enlace de recuperación',
                'Send password reset link',
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _accion(
      () async {
        final id = _recuperaciones.putIfAbsent(uid, idOperacionAdministrativa);
        try {
          await _repo.ejecutarIdentidad(id, 'recuperar', uid: uid);
        } on OperacionIdentidadException catch (error) {
          if (error.codigo == 'proveedor_rechazo') _recuperaciones.remove(uid);
          rethrow;
        }
        _recuperaciones.remove(uid);
        return textoAyuda(
          'Firebase aceptó la solicitud de correo de recuperación. Entrega pendiente de confirmación.',
          'Firebase accepted the recovery email request. Delivery is unconfirmed.',
        );
      },
      procesamiento: textoAyuda(
        'Solicitando correo de recuperación…',
        'Requesting recovery email…',
      ),
    );
  }

  Widget _datoCuenta(String etiqueta, String valor) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(etiqueta, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 4),
        SelectableText(valor),
      ],
    ),
  );

  Future<void> _copiarUid(String uid) async {
    await Clipboard.setData(ClipboardData(text: uid));
    if (mounted) {
      showAppStatusSnackBar(
        context,
        message: textoAyuda('UID copiado', 'UID copied'),
      );
    }
  }

  Future<DateTime?> _fechaHora(String titulo) async {
    final ahora = DateTime.now();
    final dia = await showDatePicker(
      context: context,
      initialDate: ahora,
      firstDate: ahora,
      lastDate: ahora.add(const Duration(days: 365)),
      helpText: titulo,
    );
    if (dia == null || !mounted) return null;
    final hora = await TimeFormatService.instance.pickTime(
      context: context,
      initialTime: TimeOfDay.now(),
      helpText: titulo,
    );
    if (hora == null) return null;
    final resultado = DateTime(
      dia.year,
      dia.month,
      dia.day,
      hora.hour,
      hora.minute,
    );
    return resultado.hour == hora.hour && resultado.minute == hora.minute
        ? resultado
        : null;
  }

  Widget _selectorMantenimiento({required bool inicio}) {
    final valor = inicio ? _inicioMantenimiento : _finMantenimiento;
    final etiqueta = inicio
        ? textoAyuda('Inicio', 'Start')
        : textoAyuda('Finalización', 'End');
    final local = MaterialLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_today_outlined, size: 19),
            title: Text(etiqueta),
            subtitle: Text(
              valor == null
                  ? textoAyuda('Elegir fecha', 'Choose date')
                  : local.formatCompactDate(valor),
            ),
            onTap: () => _editarVentana(inicio: inicio, fecha: true),
          ),
        ),
        Expanded(
          child: ListTile(
            leading: const Icon(Icons.schedule, size: 19),
            title: Text(
              valor == null
                  ? textoAyuda('Elegir hora', 'Choose time')
                  : TimeFormatService.instance.formatInstant(context, valor),
            ),
            onTap: () => _editarVentana(inicio: inicio, fecha: false),
          ),
        ),
      ],
    );
  }

  Future<void> _editarVentana({
    required bool inicio,
    required bool fecha,
  }) async {
    final ahora = DateTime.now();
    final actual =
        (inicio ? _inicioMantenimiento : _finMantenimiento) ??
        ahora.add(Duration(minutes: inicio ? 10 : 60));
    DateTime dia = actual;
    var hora = TimeOfDay.fromDateTime(actual);
    if (fecha) {
      final elegido = await showDatePicker(
        context: context,
        initialDate: actual.isBefore(ahora) ? ahora : actual,
        firstDate: DateUtils.dateOnly(ahora),
        lastDate: ahora.add(const Duration(days: 365)),
      );
      if (elegido == null) return;
      dia = elegido;
    } else {
      final elegida = await TimeFormatService.instance.pickTime(
        context: context,
        initialTime: hora,
      );
      if (elegida == null) return;
      hora = elegida;
    }
    if (!mounted) return;
    final instante = DateTime(
      dia.year,
      dia.month,
      dia.day,
      hora.hour,
      hora.minute,
    );
    if (instante.hour != hora.hour || instante.minute != hora.minute) {
      showAppStatusSnackBar(
        context,
        type: AppStatusType.error,
        message: textoAyuda(
          'La hora elegida no existe en la zona local.',
          'That time is unavailable in the local time zone.',
        ),
      );
      return;
    }
    setState(() {
      if (inicio) {
        _inicioMantenimiento = instante;
      } else {
        _finMantenimiento = instante;
      }
    });
  }

  Future<void> _guardarMantenimientoTitular() async {
    final ahora = DateTime.now();
    final inicio = _mantenimientoInmediato ? null : _inicioMantenimiento;
    final fin = _finMantenimiento;
    final motivo = _motivoMantenimiento.text.trim();
    final titulo = _tituloMantenimiento.text.trim();
    final mensaje = _mensajeMantenimiento.text.trim();
    if (fin == null ||
        (!_mantenimientoInmediato &&
            (inicio == null || !inicio.isAfter(ahora))) ||
        !fin.isAfter(inicio ?? ahora) ||
        (mensaje.isNotEmpty && mensaje.length < 5) ||
        motivo.length < 5) {
      showAppStatusSnackBar(
        context,
        type: AppStatusType.error,
        message: textoAyuda(
          'Indica una ventana futura válida y un motivo de al menos cinco caracteres.',
          'Enter a valid future window and a reason of at least five characters.',
        ),
      );
      return;
    }
    final espanol = textoAyuda('es', 'en') == 'es';
    final tituloPublico = titulo.isEmpty
        ? tituloMantenimiento(espanol)
        : titulo;
    final mensajePublico = mensaje.isEmpty
        ? descripcionMantenimiento(espanol)
        : mensaje;
    final confirmar = await formularioAyuda(
      context,
      titulo: inicio == null
          ? textoAyuda('Activar mantenimiento ahora', 'Enable maintenance now')
          : textoAyuda(
              'Confirmar mantenimiento programado',
              'Confirm scheduled maintenance',
            ),
      descripcion:
          '$tituloPublico\n${textoAyuda('Fin previsto', 'Expected restoration')} · ${fechaAyuda(context, fin)}',
      confirmar: textoAyuda('Confirmar mantenimiento', 'Confirm maintenance'),
      campos: const [],
    );
    if (!mounted || confirmar == null) return;
    await _accion(() async {
      await _ejecutarDirecta('mantenimiento.activar', {
        'titulo': tituloPublico,
        'mensaje': mensajePublico,
        'motivo': motivo,
        'inicio': inicio?.toUtc().toIso8601String(),
        'fin': fin.toUtc().toIso8601String(),
      });
      _motivoMantenimiento.clear();
      _tituloMantenimiento.clear();
      _mensajeMantenimiento.clear();
      _inicioMantenimiento = null;
      _finMantenimiento = null;
      _previsualizarMantenimiento = false;
      _historialMantenimiento = null;
      return inicio == null
          ? textoAyuda('Mantenimiento activado', 'Maintenance enabled')
          : textoAyuda('Mantenimiento programado', 'Maintenance scheduled');
    });
  }

  Widget _formularioMantenimientoTitular() => AppSurfaceCard(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            textoAyuda('Configurar mantenimiento', 'Set up maintenance'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text(textoAyuda('Inmediato', 'Immediately')),
                selected: _mantenimientoInmediato,
                onSelected: _ocupado
                    ? null
                    : (_) => setState(() => _mantenimientoInmediato = true),
              ),
              ChoiceChip(
                label: Text(textoAyuda('Programado', 'Scheduled')),
                selected: !_mantenimientoInmediato,
                onSelected: _ocupado
                    ? null
                    : (_) => setState(() => _mantenimientoInmediato = false),
              ),
            ],
          ),
          if (!_mantenimientoInmediato) _selectorMantenimiento(inicio: true),
          _selectorMantenimiento(inicio: false),
          const SizedBox(height: 6),
          TextField(
            controller: _tituloMantenimiento,
            enabled: !_ocupado,
            maxLength: 120,
            onChanged: (_) => setState(() {}),
            decoration: appFilledFieldDecoration(context).copyWith(
              labelText: textoAyuda(
                'Título para estudiantes',
                'Title for students',
              ),
              helperText: textoAyuda('Opcional', 'Optional'),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _mensajeMantenimiento,
            enabled: !_ocupado,
            minLines: 2,
            maxLines: 4,
            maxLength: 1000,
            onChanged: (_) => setState(() {}),
            decoration: appFilledFieldDecoration(context).copyWith(
              labelText: textoAyuda(
                'Mensaje para estudiantes',
                'Message for students',
              ),
              helperText: textoAyuda('Opcional', 'Optional'),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _motivoMantenimiento,
            enabled: !_ocupado,
            minLines: 2,
            maxLines: 3,
            maxLength: 2000,
            decoration: appFilledFieldDecoration(context).copyWith(
              labelText: textoAyuda('Motivo interno', 'Internal reason'),
              helperText: textoAyuda(
                'Visible para la administración',
                'Visible to administrators',
              ),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              textoAyuda('Vista previa estudiantil', 'Student preview'),
            ),
            value: _previsualizarMantenimiento,
            onChanged: (valor) =>
                setState(() => _previsualizarMantenimiento = valor),
          ),
          if (_previsualizarMantenimiento)
            MantenimientoEstudiantil(
              titulo: _tituloMantenimiento.text,
              descripcion: _mensajeMantenimiento.text,
              inicio: _mantenimientoInmediato
                  ? DateTime.now()
                  : _inicioMantenimiento,
              fin: _finMantenimiento,
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _ocupado ? null : _guardarMantenimientoTitular,
            child: Text(
              _mantenimientoInmediato
                  ? textoAyuda('Activar mantenimiento', 'Enable maintenance')
                  : textoAyuda(
                      'Programar mantenimiento',
                      'Schedule maintenance',
                    ),
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _programarMantenimiento() async {
    final directo = _titular != null;
    final valores = await formularioAyuda(
      context,
      titulo: textoAyuda('Configurar mantenimiento', 'Set up maintenance'),
      campos: [
        if (directo) ...[
          CampoAyuda(
            textoAyuda('Inicio', 'Start'),
            inicial: 'ahora',
            opciones: {
              'ahora': textoAyuda('Inmediato', 'Immediately'),
              'programado': textoAyuda('Programado', 'Scheduled'),
            },
          ),
          CampoAyuda(
            textoAyuda('Título visible', 'Visible title'),
            maximo: 120,
            inicial: textoAyuda(
              'EducFlow AI está en mantenimiento',
              'EducFlow AI is undergoing maintenance',
            ),
          ),
        ],
        CampoAyuda(
          textoAyuda(
            'Descripción para estudiantes',
            'Description for students',
          ),
          minimo: 5,
          maximo: 1000,
          lineas: 3,
        ),
        _motivo,
      ],
    );
    if (valores == null || !mounted) return;
    final inmediato = directo && valores[0] == 'ahora';
    final inicio = inmediato
        ? null
        : await _fechaHora(
            textoAyuda('Inicio · hora del dispositivo', 'Start · device time'),
          );
    if ((!inmediato && inicio == null) || !mounted) return;
    final fin = await _fechaHora(
      textoAyuda('Fin · hora del dispositivo', 'End · device time'),
    );
    if (fin == null || !mounted) return;
    if (!fin.isAfter(inicio ?? DateTime.now()) ||
        !fin.isAfter(DateTime.now())) {
      showAppStatusSnackBar(
        context,
        type: AppStatusType.error,
        message: textoAyuda(
          'El fin debe ser posterior al inicio y a la hora actual.',
          'End must be after the start and the current time.',
        ),
      );
      return;
    }
    final descripcion = valores[valores.length - 2];
    if (directo) {
      final ok = await _vistaPrevia(
        valores[1],
        descripcion,
        detalle: [
          if (inmediato)
            textoAyuda('Inicio inmediato', 'Starts now')
          else
            _fecha(context, inicio!.toIso8601String()),
          _fecha(context, fin.toIso8601String()),
        ].join(' · '),
        confirmar: inmediato
            ? textoAyuda('Activar', 'Enable')
            : textoAyuda('Programar', 'Schedule'),
      );
      if (!ok || !mounted) return;
    }
    await _accion(() async {
      if (directo) {
        await _ejecutarDirecta('mantenimiento.activar', {
          'titulo': valores[1],
          'mensaje': descripcion,
          'motivo': valores.last,
          'inicio': inicio?.toUtc().toIso8601String(),
          'fin': fin.toUtc().toIso8601String(),
        });
        return inmediato
            ? textoAyuda('Mantenimiento activado', 'Maintenance enabled')
            : textoAyuda('Mantenimiento programado', 'Maintenance scheduled');
      }
      await _repo.solicitarMantenimiento(
        descripcion,
        inicio!,
        fin,
        valores.last,
      );
      return textoAyuda(
        'Ventana pendiente de aprobación.',
        'Maintenance window awaiting approval.',
      );
    });
  }

  Future<void> _gestionarAdministrador(
    DatosRpc fila,
    String operacion,
    String titulo,
  ) async {
    final valores = await formularioAyuda(
      context,
      titulo: titulo,
      confirmar: titulo,
      descripcion: '${fila['nombre']} · ${_nombreRol('${fila['rol']}')}',
      contenidoAdicional: operacion == 'revocar'
          ? Text(
              textoAyuda(
                'Esta cuenta perderá el acceso al panel y a sus funciones administrativas.',
                'This account will lose access to the panel and all administrator functions.',
              ),
            )
          : null,
      campos: [
        if (operacion == 'cambiar_rol')
          CampoAyuda(
            textoAyuda('Nuevo rol', 'New role'),
            opciones: {
              for (final rol in _roles.entries)
                if (rol.key != fila['rol']) rol.key: _nombreRol(rol.key),
            },
          ),
        _motivo,
      ],
    );
    if (valores == null || !mounted) return;
    await _accion(() async {
      await _repo.gestionarAdministrador(
        fila['usuario_uid'] as String,
        operacion,
        valores.last,
        rol: operacion == 'cambiar_rol' ? valores.first : null,
      );
      return textoAyuda(
        'Registro administrativo actualizado',
        'Administrator record updated',
      );
    });
  }

  Future<void> _informacion() async {
    final valores = await formularioAyuda(
      context,
      titulo: textoAyuda('Solicitar información', 'Request information'),
      campos: [
        CampoAyuda(textoAyuda('Título', 'Title'), minimo: 5, maximo: 150),
        CampoAyuda(
          textoAyuda('Descripción', 'Description'),
          minimo: 5,
          maximo: 4000,
          lineas: 3,
        ),
        _motivo,
      ],
    );
    if (valores == null || !mounted) return;
    await _accion(() async {
      await _repo.solicitarInformacion(valores[0], valores[1], valores[2]);
      return textoAyuda(
        'Solicitud de información registrada',
        'Information request submitted',
      );
    });
  }

  Future<void> _solicitar(String codigo, String titulo, {String? uid}) async {
    if (_repo case final RepositorioSuspensionAdministrativa repositorio
        when codigo == 'usuarios.bloquear' && uid != null) {
      await _formularioSuspension(repositorio, uid);
      return;
    }
    if (codigo == 'mantenimiento.activar') {
      await _programarMantenimiento();
      return;
    }
    final masiva = codigo == 'notificaciones.masivas';
    final valores = await formularioAyuda(
      context,
      titulo: titulo,
      confirmar: masiva ? textoAyuda('Vista previa', 'Preview') : null,
      campos: [
        if (masiva) ...[
          CampoAyuda(textoAyuda('Título', 'Title'), maximo: 120),
          CampoAyuda(textoAyuda('Mensaje', 'Message'), maximo: 1000, lineas: 3),
        ],
        if (masiva)
          CampoAyuda(
            textoAyuda('Motivo interno', 'Internal reason'),
            minimo: 5,
            lineas: 2,
          )
        else
          _motivo,
      ],
    );
    if (valores == null || !mounted) return;
    if (masiva) {
      final avanzar = await _vistaPrevia(
        valores[0],
        valores[1],
        detalle: textoAyuda(
          'Notificación dentro de la aplicación',
          'In-app notification',
        ),
        confirmar: textoAyuda('Continuar', 'Continue'),
      );
      if (!mounted || !avanzar) return;
      if (_repo case final ConsultasTitular consultas when _titular != null) {
        int total;
        try {
          total = await consultas.alcanceNotificacionMasiva();
        } catch (_) {
          if (mounted) {
            showAppStatusSnackBar(
              context,
              type: AppStatusType.error,
              message: textoAyuda(
                'No se pudo verificar el alcance del envío.',
                'Could not verify the notification audience.',
              ),
            );
          }
          return;
        }
        if (!mounted) return;
        final confirmacion = await formularioAyuda(
          context,
          titulo: textoAyuda(
            'Confirmar notificación masiva',
            'Confirm bulk notification',
          ),
          descripcion: textoAyuda(
            'Cuentas estudiantiles registradas elegibles ahora · $total\nCanal dentro de la aplicación. La publicación quedará registrada en Auditoría.',
            'Eligible registered student accounts now · $total\nIn-app channel. The publication will be recorded in the audit log.',
          ),
          confirmar: textoAyuda('Publicar aviso masivo', 'Publish bulk notice'),
          campos: const [],
        );
        if (!mounted || confirmacion == null) return;
      }
    }
    await _accion(
      () async {
        if (_titular != null) {
          await _ejecutarDirecta(codigo, {
            'motivo': valores.last,
            'uid': uid,
            if (masiva) 'titulo': valores[0],
            if (masiva) 'mensaje': valores[1],
          });
          return masiva
              ? textoAyuda(
                  'Aviso masivo publicado dentro de la app.',
                  'Mass notice published in the app.',
                )
              : textoAyuda(
                  'Ejecución confirmada por el servidor',
                  'Execution confirmed by the server',
                );
        }
        await _repo.solicitarAccion(
          codigo,
          valores.last,
          uid: uid,
          titulo: masiva ? valores[0] : null,
          mensaje: masiva ? valores[1] : null,
        );
        return textoAyuda(
          'Solicitud pendiente de revisión',
          'Request awaiting review',
        );
      },
      procesamiento: codigo == 'usuarios.reactivar' && _titular != null
          ? textoAyuda('Procesando reactivación…', 'Reactivating account…')
          : null,
    );
  }

  Future<void> _formularioSuspension(
    RepositorioSuspensionAdministrativa repositorio,
    String uid, {
    DatosRpc? anterior,
  }) async {
    final valores = await formularioAyuda(
      context,
      titulo: anterior == null
          ? _titular != null
                ? textoAyuda('Suspender cuenta', 'Suspend account')
                : textoAyuda('Solicitar suspensión', 'Request suspension')
          : textoAyuda('Editar suspensión', 'Edit suspension'),
      confirmar: textoAyuda('Previsualizar', 'Preview'),
      campos: [
        CampoAyuda(
          textoAyuda('Motivo visible', 'Visible reason'),
          minimo: 5,
          maximo: 200,
          inicial: anterior?['motivo'] as String?,
          sugerencias: [
            textoAyuda(
              'Revisión del acceso a la cuenta',
              'Account access review',
            ),
            textoAyuda(
              'Incumplimiento de las condiciones de uso',
              'Breach of terms of use',
            ),
          ],
        ),
        CampoAyuda(
          textoAyuda('Mensaje para el estudiante', 'Message to the student'),
          maximo: 1000,
          lineas: 3,
          inicial: anterior?['mensaje'] as String?,
        ),
        CampoAyuda(
          textoAyuda('Observaciones internas', 'Internal notes'),
          minimo: 0,
          lineas: 2,
          inicial: anterior?['observaciones'] as String?,
        ),
      ],
    );
    if (valores == null || !mounted) return;
    final confirmado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (vista) => CuentaSuspendidaPage(
          encabezado: AppBar(
            title: Text(textoAyuda('Vista del estudiante', 'Student view')),
          ),
          suspension: SuspensionEstudiante(
            motivo: valores[0],
            mensaje: valores[1],
            fecha:
                DateTime.tryParse(
                  anterior?['suspendido_en'] as String? ?? '',
                ) ??
                DateTime.now(),
          ),
          abrirAyuda: () {},
          cerrarSesion: () async {},
          acciones: SafeArea(
            minimum: const EdgeInsets.all(12),
            child: OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(vista, false),
                  child: Text(textoAyuda('Cancelar', 'Cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(vista, true),
                  child: Text(
                    anterior != null
                        ? textoAyuda('Confirmar cambios', 'Confirm changes')
                        : _titular != null
                        ? textoAyuda('Suspender cuenta', 'Suspend account')
                        : textoAyuda(
                            'Enviar a aprobación',
                            'Submit for approval',
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmado != true || !mounted) return;
    await _accion(
      () async {
        if (anterior == null) {
          if (_titular != null) {
            await _ejecutarDirecta('usuarios.bloquear', {
              'uid': uid,
              'motivo': valores[0],
              'mensaje': valores[1],
              'observaciones': valores[2],
            });
            return textoAyuda(
              'Suspensión confirmada por el servidor',
              'Suspension confirmed by the server',
            );
          }
          await repositorio.solicitarSuspension(
            uid,
            valores[0],
            valores[1],
            valores[2],
          );
          return textoAyuda(
            'Suspensión pendiente de aprobación',
            'Suspension awaiting approval',
          );
        }
        await repositorio.editarSuspension(
          uid,
          anterior['id'] as String,
          valores[0],
          valores[1],
          valores[2],
        );
        return textoAyuda('Suspensión actualizada', 'Suspension updated');
      },
      procesamiento: anterior == null && _titular != null
          ? textoAyuda('Procesando suspensión…', 'Suspending account…')
          : null,
    );
  }

  Future<void> _historialSuspension(
    RepositorioSuspensionAdministrativa repositorio,
    String uid,
  ) async {
    late final DatosRpc datos;
    try {
      datos = await repositorio.historialSuspension(uid);
    } catch (_) {
      if (mounted) {
        showAppStatusSnackBar(
          context,
          type: AppStatusType.error,
          message: textoAyuda(
            'No se pudo cargar el historial.',
            'Could not load the history.',
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    final historia = filasRpc(datos['suspensiones']);
    final activa =
        datos['estado'] == 'bloqueado' || datos['estado'] == 'bloqueando';
    final editar = await showDialog<DatosRpc>(
      context: context,
      builder: (dialogo) => AlertDialog(
        title: Text(_tituloHistorialSuspension),
        scrollable: true,
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (historia.isEmpty)
                Text(
                  textoAyuda(
                    'Sin suspensiones registradas.',
                    'No suspensions recorded.',
                  ),
                ),
              for (final fila in historia)
                ExpansionTile(
                  title: Text(textoAyuda('Suspensión', 'Suspension')),
                  subtitle: Text(
                    '${_fechaSuspension(fila['suspendido_en'])} · '
                    '${_personaHistorial(fila['responsable'], fila['rol_suspension'], rolActual: fila['rol_actual_suspension'])}',
                  ),
                  children: [
                    _filaDetalle(
                      textoAyuda(
                        'Motivo original de suspensión',
                        'Original suspension reason',
                      ),
                      fila['motivo_original'] ?? fila['motivo'],
                    ),
                    _filaDetalle(
                      textoAyuda(
                        'Mensaje visible para el estudiante',
                        'Message visible to the student',
                      ),
                      fila['mensaje'],
                    ),
                    if (fila['reactivado_en'] case final String fecha)
                      ListTile(
                        title: Text(textoAyuda('Reactivación', 'Reactivation')),
                        subtitle: Text(
                          '${_fechaSuspension(fecha)} · '
                          '${_personaHistorial(fila['reactivado_por'], fila['rol_reactivacion'], rolActual: fila['rol_actual_reactivacion'])}',
                        ),
                      ),
                    if (fila['reactivado_en'] != null)
                      _filaDetalle(
                        textoAyuda(
                          'Motivo original de reactivación',
                          'Original reactivation reason',
                        ),
                        fila['motivo_reactivacion'],
                      ),
                    if (fila['sustituida_por'] != null)
                      ListTile(
                        title: Text(
                          textoAyuda(
                            'Registro sustituido por una suspensión posterior',
                            'Record superseded by a later suspension',
                          ),
                        ),
                      ),
                    if (fila['observaciones'] case final String notas)
                      ListTile(
                        title: Text(
                          textoAyuda(
                            'Observaciones internas',
                            'Internal notes',
                          ),
                        ),
                        subtitle: Text(notas),
                      ),
                    for (final revision in filasRpc(fila['revisiones']))
                      ListTile(
                        title: Text(
                          '${_fechaSuspension(revision['creado_en'])} · ${revision['responsable']}',
                        ),
                        subtitle: Text(
                          [
                            objetoRpc(revision['datos_anteriores'])['motivo'],
                            objetoRpc(revision['datos_anteriores'])['mensaje'],
                            objetoRpc(
                              revision['datos_anteriores'],
                            )['observaciones'],
                          ].whereType<String>().join('\n'),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo),
            child: Text(textoAyuda('Cerrar', 'Close')),
          ),
          if (activa &&
              historia.isNotEmpty &&
              _permite('usuarios.bloquear') &&
              _permite('solicitudes.criticas.resolver'))
            FilledButton(
              onPressed: () => Navigator.pop(dialogo, historia.first),
              child: Text(
                textoAyuda(
                  'Editar suspensión activa',
                  'Edit active suspension',
                ),
              ),
            ),
        ],
      ),
    );
    if (editar != null && mounted) {
      await _formularioSuspension(repositorio, uid, anterior: editar);
    }
  }

  String get _tituloHistorialSuspension => textoAyuda(
    'Historial de suspensiones y reactivaciones',
    'Suspension and reactivation history',
  );

  String _personaHistorial(
    Object? nombre,
    Object? rol, {
    Object? rolActual,
  }) => [
    if (nombre is String) nombre,
    if (rol is String)
      _nombreRol(rol)
    else if (rolActual is String)
      '${textoAyuda('Rol actual', 'Current role')} · ${_nombreRol(rolActual)}',
  ].join(' · ');

  Widget _filaDetalle(String titulo, Object? dato) => ListTile(
    dense: true,
    title: Text(titulo),
    subtitle: Text(dato?.toString() ?? textoAyuda('Sin registro', 'No record')),
  );

  String _fechaSuspension(Object? valor) {
    final fecha = valor is String ? DateTime.tryParse(valor)?.toLocal() : null;
    return fecha == null
        ? ''
        : '${MaterialLocalizations.of(context).formatFullDate(fecha)} · '
              '${TimeFormatService.instance.formatInstant(context, fecha)}';
  }

  Future<void> _decidir(DatosRpc fila, String decision, String titulo) async {
    if (decision == 'aprobada' && !_parametrosCompletos(fila)) return;
    final valores = await formularioAyuda(
      context,
      titulo: titulo,
      confirmar: titulo,
      descripcion: _criticas
          ? _nombreAccion(fila['accion'])
          : fila['titulo'] as String?,
      contenidoAdicional: _criticas
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: _parametrosSolicitud(fila),
            )
          : null,
      campos: [
        if (_criticas)
          _motivo
        else
          CampoAyuda(
            decision == 'rechazada'
                ? textoAyuda('Motivo de rechazo', 'Reason for rejection')
                : textoAyuda('Respuesta', 'Reply'),
            minimo: 5,
            maximo: 4000,
            lineas: 3,
          ),
      ],
    );
    if (valores == null || !mounted) return;
    final critica = _criticas;
    await _accion(() async {
      final resultado = await _repo.resolverSolicitud(
        fila['id'] as String,
        decision,
        valores.first,
        critica: critica,
      );
      return critica && resultado['ejecutada'] == false
          ? textoAyuda(
              'Decisión registrada. La acción sigue sin ejecutar.',
              'Decision recorded. The action has not run.',
            )
          : textoAyuda('Respuesta registrada', 'Reply recorded');
    });
  }

  Future<void> _ejecutar(DatosRpc fila) async {
    final accion = fila['accion'] as String;
    final eliminar = accion == 'usuarios.eliminar';
    final uid = fila['objetivo_uid'] as String?;
    if (!_parametrosCompletos(fila)) return;
    final titulo = _etiquetaEjecutar(accion);
    final confirmacion = await formularioAyuda(
      context,
      titulo: titulo,
      confirmar: titulo,
      contenidoAdicional: Column(
        mainAxisSize: MainAxisSize.min,
        children: _parametrosSolicitud(fila),
      ),
      campos: [
        if (eliminar)
          CampoAyuda(
            textoAyuda(
              'Escribe el UID exacto: $uid',
              'Enter the exact UID: $uid',
            ),
            maximo: 128,
          ),
      ],
    );
    if (confirmacion == null || !mounted) return;
    if (eliminar && (uid == null || confirmacion.first != uid)) {
      showAppStatusSnackBar(
        context,
        type: AppStatusType.error,
        message: textoAyuda(
          'El UID ingresado no coincide.',
          'The entered UID does not match.',
        ),
      );
      return;
    }
    await _accion(
      () async {
        final id = fila['id'] as String;
        if (accion.startsWith('usuarios.')) {
          await _repo.ejecutarIdentidad(
            id,
            'critica',
            confirmacion: eliminar ? uid : null,
          );
        } else {
          final resultado = await _repo.ejecutarSolicitud(id);
          if (resultado['ejecutada'] != true) {
            throw StateError('Ejecución sin confirmar.');
          }
        }
        return textoAyuda(
          'Ejecución confirmada por el servidor',
          'Execution confirmed by the server',
        );
      },
      procesamiento: switch (accion) {
        'usuarios.bloquear' => textoAyuda(
          'Procesando suspensión…',
          'Suspending account…',
        ),
        'usuarios.reactivar' => textoAyuda(
          'Procesando reactivación…',
          'Reactivating account…',
        ),
        _ => null,
      },
    );
  }

  String _etiquetaEjecutar(Object? accion) => switch (accion) {
    'mantenimiento.activar' => textoAyuda(
      'Ejecutar mantenimiento',
      'Run maintenance',
    ),
    'mantenimiento.desactivar' => textoAyuda(
      'Finalizar mantenimiento',
      'End maintenance',
    ),
    'usuarios.bloquear' => textoAyuda('Suspender cuenta', 'Suspend account'),
    'usuarios.reactivar' => textoAyuda(
      'Reactivar cuenta',
      'Reactivate account',
    ),
    'notificaciones.masivas' => textoAyuda(
      'Publicar aviso masivo',
      'Publish bulk notice',
    ),
    _ => textoAyuda('Ejecutar acción aprobada', 'Run approved action'),
  };

  bool _parametrosCompletos(DatosRpc fila) {
    bool presente(Object? valor) => valor is String && valor.trim().isNotEmpty;
    final ventana = _datosOpcionales(fila['ventana']);
    final suspension = _datosOpcionales(fila['suspension']);
    return presente(fila['motivo']) &&
        switch (fila['accion']) {
          'mantenimiento.activar' =>
            presente(ventana['mensaje']) &&
                DateTime.tryParse('${ventana['inicio']}') != null &&
                DateTime.tryParse('${ventana['fin']}') != null,
          'mantenimiento.desactivar' => true,
          'usuarios.bloquear' =>
            presente(fila['objetivo_uid']) && presente(suspension['mensaje']),
          'usuarios.reactivar' => presente(fila['objetivo_uid']),
          'notificaciones.masivas' =>
            presente(fila['titulo_notificacion']) &&
                presente(fila['mensaje_notificacion']),
          _ => false,
        };
  }

  List<Widget> _parametrosSolicitud(DatosRpc fila) => [
    if (fila['objetivo_uid'] case final String uid)
      _filaDetalle(
        textoAyuda('Cuenta afectada', 'Affected account'),
        [fila['objetivo_nombre'], uid].whereType<String>().join(' · '),
      ),
    if (fila['titulo_notificacion'] case final String titulo)
      _filaDetalle(textoAyuda('Título del aviso', 'Notice title'), titulo),
    if (fila['mensaje_notificacion'] case final String mensaje)
      _filaDetalle(textoAyuda('Mensaje del aviso', 'Notice message'), mensaje),
    if (fila['ventana'] case final Map ventana) ...[
      if (ventana['titulo'] case final String titulo)
        _filaDetalle(
          textoAyuda('Título de mantenimiento', 'Maintenance title'),
          titulo,
        ),
      _filaDetalle(
        textoAyuda('Inicio de la ventana', 'Window start'),
        _fechaSuspension(ventana['inicio']),
      ),
      _filaDetalle(
        textoAyuda('Fin de la ventana', 'Window end'),
        _fechaSuspension(ventana['fin']),
      ),
      _filaDetalle(
        textoAyuda(
          'Mensaje visible para el estudiante',
          'Message visible to the student',
        ),
        ventana['mensaje'],
      ),
    ],
    if (fila['suspension'] case final Map suspension) ...[
      _filaDetalle(
        textoAyuda(
          'Mensaje visible para el estudiante',
          'Message visible to the student',
        ),
        suspension['mensaje'],
      ),
      if (suspension['observaciones'] case final String notas)
        _filaDetalle(
          textoAyuda('Observaciones internas', 'Internal notes'),
          notas,
        ),
    ],
  ];

  Future<bool> _vistaPrevia(
    String titulo,
    String mensaje, {
    String? detalle,
    bool comunicado = false,
    required String confirmar,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => comunicado
            ? ComunicadoEstudiantilDialog(titulo: titulo, contenido: mensaje)
            : AlertDialog(
                title: Text(titulo),
                scrollable: true,
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(mensaje),
                    if (detalle != null) ...[
                      const SizedBox(height: 12),
                      Text(detalle),
                    ],
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(textoAyuda('Cancelar', 'Cancel')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(confirmar),
                  ),
                ],
              ),
      ) ??
      false;

  String _nombreEstudiante(DatosRpc fila) {
    final nombre = (fila['nombre'] as String?)?.trim();
    if (nombre?.isNotEmpty == true) return nombre!;
    final correo = (fila['correo_principal'] as String?)?.trim();
    return correo?.isNotEmpty == true
        ? correo!
        : textoAyuda('Estudiante sin nombre', 'Unnamed student');
  }

  Future<DatosRpc?> _seleccionarEstudiante() {
    final selector = _SelectorDestinatario(
      buscar: _repo.usuarios,
      nombre: _nombreEstudiante,
    );
    if (MediaQuery.sizeOf(context).width >= 640) {
      return showDialog<DatosRpc>(
        context: context,
        builder: (_) =>
            Dialog(child: SizedBox(width: 510, height: 490, child: selector)),
      );
    }
    return showModalBottomSheet<DatosRpc>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: FractionallySizedBox(heightFactor: .72, child: selector),
        ),
      ),
    );
  }

  Future<void> _publicar({
    String? uid,
    String? nombre,
    bool individual = false,
  }) async {
    if (individual && uid == null) {
      final estudiante = await _seleccionarEstudiante();
      if (estudiante == null || !mounted) return;
      uid = estudiante['uid'] as String;
      nombre = _nombreEstudiante(estudiante);
    }
    final usarVigencia = !individual && _titular != null;
    final valores = await formularioAyuda(
      context,
      titulo: individual
          ? textoAyuda('Notificación para $nombre', 'Notification for $nombre')
          : textoAyuda('Publicar comunicado', 'Publish announcement'),
      confirmar: textoAyuda('Vista previa', 'Preview'),
      campos: [
        CampoAyuda(textoAyuda('Título', 'Title'), maximo: 120),
        CampoAyuda(textoAyuda('Mensaje', 'Message'), maximo: 1000, lineas: 3),
        if (usarVigencia)
          CampoAyuda(
            textoAyuda('Vigencia', 'Expiry'),
            inicial: 'indefinida',
            opciones: {
              'indefinida': textoAyuda('Hasta retirarlo', 'Until withdrawn'),
              'fecha': textoAyuda('Hasta una fecha', 'Until a date'),
            },
          ),
      ],
    );
    if (valores == null || !mounted) return;
    DateTime? fin;
    if (usarVigencia && valores.last == 'fecha') {
      fin = await _fechaHora(textoAyuda('Fin de vigencia', 'Expiry'));
      if (fin == null || !mounted) return;
      if (!fin.isAfter(DateTime.now())) {
        showAppStatusSnackBar(
          context,
          type: AppStatusType.error,
          message: textoAyuda(
            'Selecciona una fecha futura.',
            'Select a future date.',
          ),
        );
        return;
      }
    }
    final ok = await _vistaPrevia(
      valores[0],
      valores[1],
      detalle: individual
          ? textoAyuda(
              'Aviso en la app para $nombre',
              'In-app notice for $nombre',
            )
          : fin == null
          ? null
          : _fecha(context, fin.toIso8601String()),
      comunicado: !individual,
      confirmar: individual
          ? textoAyuda('Enviar a la app', 'Send to the app')
          : textoAyuda('Publicar', 'Publish'),
    );
    if (!ok || !mounted) return;
    if (!individual) {
      final confirmar = await formularioAyuda(
        context,
        titulo: textoAyuda('Confirmar publicación', 'Confirm publication'),
        campos: const [],
        confirmar: textoAyuda('Publicar comunicado', 'Publish announcement'),
        contenidoAdicional: Text(
          fin == null
              ? textoAyuda('Visible hasta su retiro', 'Visible until withdrawn')
              : '${textoAyuda('Visible hasta', 'Visible until')} · ${fechaAyuda(context, fin)}',
        ),
      );
      if (!mounted || confirmar == null) return;
    }
    final contenido = (valores[0], valores[1], uid, fin);
    if (contenido != _borradorPublicacion) {
      _borradorPublicacion = contenido;
      _idPublicacion = idOperacionAdministrativa();
    }
    await _accion(() async {
      if (usarVigencia) {
        await _titular!.publicarMensajeVigente(
          _idPublicacion!,
          contenido.$1,
          contenido.$2,
          fin,
        );
      } else {
        await _repo.publicar(
          _idPublicacion!,
          contenido.$1,
          contenido.$2,
          destinatario: contenido.$3,
        );
      }
      _idPublicacion = null;
      _borradorPublicacion = null;
      return textoAyuda(
        'Publicación confirmada dentro de la app',
        'In-app publication confirmed',
      );
    });
  }

  Future<void> _retirar(String id) async {
    final ok = await formularioAyuda(
      context,
      titulo: textoAyuda('Retirar comunicado', 'Withdraw announcement'),
      campos: const [],
    );
    if (ok == null || !mounted) return;
    await _accion(() async {
      await _titular!.retirarMensaje(id);
      return textoAyuda('Comunicado retirado', 'Announcement withdrawn');
    });
  }

  bool _coincideBusqueda(DatosRpc fila, List<String> campos) {
    final consulta = _busqueda.text.trim().toLowerCase();
    return consulta.isEmpty ||
        campos.any(
          (campo) =>
              fila[campo]?.toString().toLowerCase().contains(consulta) == true,
        );
  }

  List<Widget> _administradores(DatosRpc resultado) {
    final visibles = filasRpc(resultado['filas']).where(
      (fila) =>
          _coincideBusqueda(fila, const ['nombre', 'correo']) &&
          (_filtroRol == null || fila['rol'] == _filtroRol) &&
          (_filtroEstado == null || fila['estado'] == _filtroEstado),
    );
    return [
      if (widget.contexto.esTitular && _permite('administradores.crear'))
        ListTile(
          leading: const Icon(Icons.person_add_disabled_outlined),
          title: Text(
            textoAyuda(
              'Alta de administradores temporalmente cerrada',
              'Administrator account creation is temporarily closed',
            ),
          ),
        ),
      Wrap(
        spacing: 10,
        children: [
          _chipSelector(textoAyuda('Rol', 'Role'), _filtroRol, {
            for (final rol in _roles.keys) rol: _nombreRol(rol),
          }, (valor) => setState(() => _filtroRol = valor)),
          _chipSelector(textoAyuda('Estado', 'Status'), _filtroEstado, {
            for (final estado in [
              'activo',
              'pendiente',
              'bloqueado',
              'revocado',
            ])
              estado: _estadoAdministrador(estado),
          }, (valor) => setState(() => _filtroEstado = valor)),
        ],
      ),
      if (resultado['altas_no_disponibles'] == true)
        Text(
          textoAyuda(
            'Las altas pendientes no están disponibles.',
            'Pending account requests are unavailable.',
          ),
        ),
      if (resultado['altas'] case final List altas)
        for (final fila in filasRpc(altas))
          if (fila['estado'] != 'completada' &&
              _coincideBusqueda(fila, const ['nombre', 'correo']))
            AppSurfaceCard(
              child: ListTile(
                title: Text(fila['nombre'] as String),
                subtitle: Text(
                  '${fila['correo']} · ${fila['rol']} · ${fila['estado']}',
                ),
              ),
            ),
      if (visibles.isEmpty)
        AppSurfaceCard(
          child: ListTile(
            leading: const Icon(Icons.person_search_outlined),
            title: Text(
              textoAyuda(
                'Sin administradores para esta búsqueda',
                'No administrators match this search',
              ),
            ),
          ),
        ),
      for (final fila in visibles)
        AppSurfaceCard(
          child: ExpansionTile(
            title: Text(fila['nombre'] as String),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            collapsedShape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            backgroundColor: fila['es_titular'] == true
                ? Theme.of(context).colorScheme.primaryContainer
                      .withValues(alpha: .24)
                : null,
            collapsedBackgroundColor: fila['es_titular'] == true
                ? Theme.of(context).colorScheme.primaryContainer
                      .withValues(alpha: .18)
                : null,
            leading: CircleAvatar(
              child: fila['es_titular'] == true
                  ? const Icon(Icons.verified_user_outlined)
                  : Text(
                      (fila['nombre'] as String).characters.firstOrNull
                              ?.toUpperCase() ??
                          '·',
                    ),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fila['es_titular'] == true
                      ? textoAyuda(
                          'Administrador Principal · Titular',
                          'Principal Administrator · Account holder',
                        )
                      : _nombreRol('${fila['rol']}'),
                ),
                if (fila['es_titular'] == true)
                  Text(textoAyuda('Acceso protegido', 'Protected access')),
                _etiquetaCuenta(
                  _estadoAdministrador(fila['estado']),
                  fila['estado'],
                ),
              ],
            ),
            children: [
              ListTile(title: SelectableText(fila['correo'] as String)),
              if (fila['es_titular'] != true && fila['estado'] != 'revocado')
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_permite('administradores.asignar_rol'))
                      _opcionUsuario(
                        Icons.manage_accounts_outlined,
                        textoAyuda('Cambiar rol', 'Change role'),
                        () => _gestionarAdministrador(
                          fila,
                          'cambiar_rol',
                          textoAyuda(
                            'Cambiar rol administrativo',
                            'Change administrator role',
                          ),
                        ),
                      ),
                    if (_permite('administradores.asignar_rol'))
                      _opcionUsuario(
                        Icons.shield_outlined,
                        textoAyuda('Permisos', 'Permissions'),
                        () => _permisos(fila),
                      ),
                    if (fila['estado'] == 'activo' &&
                        _permite('administradores.bloquear'))
                      _opcionUsuario(
                        Icons.block_outlined,
                        textoAyuda('Bloquear', 'Block'),
                        () => _gestionarAdministrador(
                          fila,
                          'bloquear',
                          textoAyuda(
                            'Bloquear acceso administrativo',
                            'Block administrator access',
                          ),
                        ),
                      ),
                    if (fila['estado'] == 'bloqueado' &&
                        _permite('administradores.reactivar'))
                      _opcionUsuario(
                        Icons.lock_open_outlined,
                        textoAyuda('Reactivar', 'Reactivate'),
                        () => _gestionarAdministrador(
                          fila,
                          'reactivar',
                          textoAyuda(
                            'Reactivar acceso administrativo',
                            'Reactivate administrator access',
                          ),
                        ),
                      ),
                    if (_permite('administradores.revocar'))
                      _opcionUsuario(
                        Icons.person_remove_outlined,
                        textoAyuda('Revocar', 'Revoke'),
                        () => _gestionarAdministrador(
                          fila,
                          'revocar',
                          textoAyuda(
                            'Revocar acceso administrativo',
                            'Revoke administrator access',
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _usuarios(DatosRpc resultado) {
    final filas = filasRpc(resultado['filas'])
        .where(
          (fila) => switch (_estadoUsuario) {
            'activas' =>
              fila['estado'] == 'activo' || fila['estado'] == 'reactivado',
            'suspendidas' => fila['estado'] == 'bloqueado',
            'transicion' =>
              fila['estado'] == 'bloqueando' || fila['estado'] == 'reactivando',
            _ => true,
          },
        )
        .toList();
    return [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final (codigo, etiqueta) in [
            ('todos', textoAyuda('Todas', 'All')),
            ('activas', textoAyuda('Activas', 'Active')),
            ('suspendidas', textoAyuda('Suspendidas', 'Suspended')),
            ('transicion', textoAyuda('En transición', 'In transition')),
          ])
            FilterChip(
              label: Text(etiqueta),
              selected: _estadoUsuario == codigo,
              onSelected: (_) => setState(() => _estadoUsuario = codigo),
            ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          filas.length == 1
              ? textoAyuda('1 resultado', '1 result')
              : textoAyuda(
                  '${filas.length} resultados',
                  '${filas.length} results',
                ),
        ),
      ),
      if (filas.isEmpty)
        AppSurfaceCard(
          child: ListTile(
            leading: const Icon(Icons.person_search_outlined),
            title: Text(textoAyuda('Sin coincidencias', 'No matches')),
          ),
        ),
      for (final fila in filas)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _fichaEstudiante(fila),
        ),
    ];
  }

  Widget _fichaEstudiante(DatosRpc fila) {
    final uid = fila['uid'] as String;
    final nombre = _nombreEstudiante(fila);
    final correo = (fila['correo_principal'] as String?)?.trim();
    final estado = fila['estado'];
    final activo = estado == 'activo' || estado == 'reactivado';
    final estadoVisible = switch (estado) {
      'activo' || 'reactivado' => textoAyuda('Cuenta activa', 'Active account'),
      'bloqueado' => textoAyuda('Cuenta suspendida', 'Suspended account'),
      'bloqueando' ||
      'reactivando' => textoAyuda('Cambio en curso', 'Change in progress'),
      'eliminado' => textoAyuda('Cuenta eliminada', 'Deleted account'),
      _ => textoAyuda('Estado no disponible', 'Status unavailable'),
    };
    return AppSurfaceCard(
      key: ValueKey(uid),
      child: ExpansionTile(
        leading: CircleAvatar(
          child: Text(
            nombre
                .split(RegExp(r'\s+'))
                .take(2)
                .map((parte) => parte.characters.first.toUpperCase())
                .join(),
          ),
        ),
        title: Text(nombre),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (correo == null || correo.isEmpty)
              Text(textoAyuda('Sin correo registrado', 'No registered email'))
            else if (correo != nombre)
              Text(correo),
            _etiquetaCuenta(estadoVisible, estado),
          ],
        ),
        children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.copy_outlined),
            label: Text(textoAyuda('Copiar UID', 'Copy UID')),
            onPressed: () => _copiarUid(uid),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _datoCuenta(textoAyuda('UID de la cuenta', 'Account UID'), uid),
                if (correo != null && correo.isNotEmpty)
                  _datoCuenta(
                    textoAyuda(
                      'Correo electrónico registrado',
                      'Registered email address',
                    ),
                    correo,
                  ),
              ],
            ),
          ),
          for (final (clave, etiqueta) in [
            ('registrado_en', textoAyuda('Registro', 'Registered')),
            (
              'ultima_actividad_en',
              textoAyuda('Última actividad', 'Last active'),
            ),
          ])
            if (fechaAyuda(context, fila[clave]).isNotEmpty)
              ListTile(
                dense: true,
                title: Text(etiqueta),
                subtitle: Text(fechaAyuda(context, fila[clave])),
              ),
          if (_permite('usuarios.consultar'))
            if (_repo
                case final RepositorioSuspensionAdministrativa repositorio)
              _opcionUsuario(
                Icons.history,
                _tituloHistorialSuspension,
                () => _historialSuspension(repositorio, uid),
              ),
          if (_permite('notificaciones.individuales') && estado != 'eliminado')
            _opcionUsuario(
              Icons.send_outlined,
              textoAyuda('Notificar', 'Notify'),
              () => _publicar(uid: uid, nombre: nombre, individual: true),
            ),
          if (_permite('usuarios.recuperacion') && estado != 'eliminado')
            _opcionUsuario(
              Icons.key_outlined,
              textoAyuda('Recuperar contraseña', 'Recover password'),
              () => _recuperar(uid, nombre, correo),
            ),
          if (activo &&
              _permite('solicitudes.criticas.crear') &&
              (_titular == null || _permite('usuarios.bloquear')))
            _opcionUsuario(
              Icons.block_flipped,
              _titular != null
                  ? textoAyuda('Suspender cuenta', 'Suspend account')
                  : textoAyuda('Solicitar suspensión', 'Request suspension'),
              () => _solicitar(
                'usuarios.bloquear',
                textoAyuda('Suspender estudiante', 'Suspend student'),
                uid: uid,
              ),
            ),
          if (estado == 'bloqueado' &&
              _permite('solicitudes.criticas.crear') &&
              (_titular == null || _permite('usuarios.reactivar')))
            _opcionUsuario(
              Icons.play_circle_outline,
              _titular != null
                  ? textoAyuda('Reactivar', 'Reactivate')
                  : textoAyuda(
                      'Solicitar reactivación',
                      'Request reactivation',
                    ),
              () => _solicitar(
                'usuarios.reactivar',
                textoAyuda('Reactivar estudiante', 'Reactivate student'),
                uid: uid,
              ),
            ),
        ],
      ),
    );
  }

  Widget _etiquetaCuenta(String etiqueta, Object? estado) {
    final tema = Theme.of(context);
    final oscuro = tema.brightness == Brightness.dark;
    final color = switch (estado) {
      'activo' || 'reactivado' =>
        oscuro ? Colors.greenAccent.shade100 : Colors.green.shade800,
      'bloqueado' => tema.colorScheme.error,
      'pendiente' ||
      'bloqueando' ||
      'reactivando' => oscuro ? Colors.amber.shade200 : Colors.brown.shade700,
      _ => tema.colorScheme.onSurfaceVariant,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: .13),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          child: Text(
            etiqueta,
            style: tema.textTheme.labelSmall?.copyWith(color: color),
          ),
        ),
      ),
    );
  }

  Widget _opcionUsuario(IconData icono, String texto, VoidCallback ejecutar) =>
      ListTile(
        dense: true,
        leading: Icon(icono),
        title: Text(texto),
        trailing: const Icon(Icons.chevron_right),
        onTap: _ocupado ? null : ejecutar,
      );

  bool _puedeEjecutar(Object? accion) => switch (accion) {
    'notificaciones.masivas' => _permite('notificaciones.masivas'),
    'usuarios.bloquear' => _permite('usuarios.bloquear'),
    'usuarios.reactivar' => _permite('usuarios.reactivar'),
    'usuarios.eliminar' => false,
    'mantenimiento.activar' ||
    'mantenimiento.desactivar' => _permite('mantenimiento.gestionar'),
    _ => false,
  };

  List<Widget> _solicitudes(DatosRpc resultado) {
    final filas = filasRpc(resultado['solicitudes']);
    bool aprobadaPendiente(DatosRpc fila) =>
        fila['estado'] == 'aprobada' &&
        fila['ejecutada'] != true &&
        fila['vencida'] != true;
    final opciones = <(String, String, bool Function(DatosRpc))>[
      ('todas', textoAyuda('Todas', 'All'), (_) => true),
      (
        'pendientes',
        textoAyuda('Pendientes', 'Pending'),
        (fila) => fila['estado'] == 'pendiente' && fila['vencida'] != true,
      ),
      if (_criticas)
        (
          'ejecucion',
          textoAyuda('Por ejecutar', 'To execute'),
          aprobadaPendiente,
        ),
      (
        'historial',
        textoAyuda('Historial', 'History'),
        (fila) =>
            (fila['estado'] != 'pendiente' || fila['vencida'] == true) &&
            !aprobadaPendiente(fila),
      ),
    ];
    final filtro = opciones.firstWhere(
      (opcion) => opcion.$1 == _filtroSolicitud,
      orElse: () => opciones.first,
    );
    final visibles = filas.where(filtro.$3).toList();
    if (_titular != null) {
      visibles.sort((a, b) {
        int prioridad(DatosRpc fila) => fila['id'] == widget.solicitudDestacada
            ? 0
            : fila['estado'] == 'pendiente'
            ? 1
            : aprobadaPendiente(fila)
            ? 2
            : 3;
        final orden = prioridad(a).compareTo(prioridad(b));
        return orden != 0
            ? orden
            : '${b['creado_en']}'.compareTo('${a['creado_en']}');
      });
    }
    return [
      if (_titular != null) ...[
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (codigo, etiqueta, acepta) in opciones)
              FilterChip(
                label: Text('$etiqueta · ${filas.where(acepta).length}'),
                selected: filtro.$1 == codigo,
                onSelected: (_) => setState(() => _filtroSolicitud = codigo),
              ),
          ],
        ),
        if (visibles.isEmpty)
          AppSurfaceCard(
            child: ListTile(
              leading: const Icon(Icons.inbox_outlined),
              title: Text(
                textoAyuda(
                  'Sin solicitudes en esta vista',
                  'No requests in this view',
                ),
              ),
            ),
          ),
      ],
      if (_criticas &&
          _titular == null &&
          _permite('solicitudes.criticas.crear'))
        Wrap(
          spacing: 8,
          children: [
            _boton(
              textoAyuda('Solicitar mantenimiento', 'Request maintenance'),
              () => _solicitar(
                'mantenimiento.activar',
                textoAyuda(
                  'Solicitar activación de mantenimiento',
                  'Request maintenance activation',
                ),
              ),
            ),
            _boton(
              textoAyuda(
                'Solicitar fin de mantenimiento',
                'Request end of maintenance',
              ),
              () => _solicitar(
                'mantenimiento.desactivar',
                textoAyuda(
                  'Solicitar fin de mantenimiento',
                  'Request end of maintenance',
                ),
              ),
            ),
          ],
        ),
      if (!_criticas &&
          _titular == null &&
          _permite('solicitudes.informacion.crear'))
        _boton(
          textoAyuda('Solicitar información', 'Request information'),
          _informacion,
        ),
      for (final fila in visibles)
        AppSurfaceCard(
          child: ExpansionTile(
            key: ValueKey(fila['id']),
            initiallyExpanded: fila['id'] == widget.solicitudDestacada,
            leading: Icon(
              fila['estado'] == 'pendiente'
                  ? Icons.pending_actions
                  : Icons.fact_check_outlined,
            ),
            title: Text(
              (fila['titulo'] as String?) ?? _nombreAccion(fila['accion']),
            ),
            subtitle: Text(
              [
                if (fila['solicitante_nombre'] case final String solicitante)
                  _personaHistorial(
                    solicitante,
                    fila['rol_solicitante'],
                    rolActual: fila['solicitante_rol_actual'],
                  ),
                _fechaSuspension(fila['creado_en']),
                if (fila['ejecutada'] == true)
                  textoAyuda('Ejecutada', 'Executed')
                else if (fila['vencida'] == true)
                  textoAyuda('Vencida', 'Expired')
                else if (aprobadaPendiente(fila))
                  textoAyuda('Aprobada · Por ejecutar', 'Approved · To execute')
                else
                  _estadoSolicitud(fila['estado']),
              ].where((valor) => valor.isNotEmpty).join(' · '),
            ),
            children: [
              if (fila['descripcion'] case final String descripcion)
                _filaDetalle(
                  textoAyuda('Descripción original', 'Original description'),
                  descripcion,
                ),
              if (fila['motivo'] case final String motivo
                  when motivo.trim().isNotEmpty)
                ListTile(
                  title: Text(textoAyuda('Motivo original', 'Original reason')),
                  subtitle: Text(motivo),
                ),
              if ((fila['respuesta'] ?? fila['motivo_resolucion'])
                  case final String respuesta when respuesta.trim().isNotEmpty)
                ListTile(
                  title: Text(
                    textoAyuda('Respuesta o decisión', 'Response or decision'),
                  ),
                  subtitle: Text(respuesta),
                ),
              if (fila['resuelto_en'] != null)
                _filaDetalle(
                  switch (fila['estado']) {
                    'aprobada' => textoAyuda('Aprobada por', 'Approved by'),
                    'rechazada' => textoAyuda('Rechazada por', 'Rejected by'),
                    _ => textoAyuda('Respondida por', 'Answered by'),
                  },
                  [
                    fila['resuelto_por_nombre'] ?? fila['resuelto_por_uid'],
                    _fechaSuspension(fila['resuelto_en']),
                  ].whereType<String>().join(' · '),
                ),
              if (_criticas) ..._parametrosSolicitud(fila),
              if (fila['ejecucion'] case final Map ejecucion)
                _filaDetalle(
                  textoAyuda('Ejecución confirmada', 'Execution confirmed'),
                  [
                    if (ejecucion['automatica'] == true)
                      textoAyuda(
                        'Automática · Autorizada por',
                        'Automatic · Authorized by',
                      ),
                    ejecucion['nombre'] ?? ejecucion['uid'],
                    _fechaSuspension(fila['ejecutado_en']),
                  ].whereType<String>().join(' · '),
                ),
              if (fila['vencida'] != true &&
                  fila['estado'] == 'pendiente' &&
                  _permite(
                    _criticas
                        ? 'solicitudes.criticas.resolver'
                        : 'solicitudes.informacion.gestionar',
                  ))
                Wrap(
                  spacing: 8,
                  children: [
                    if (!_criticas || _parametrosCompletos(fila))
                      _boton(
                        _criticas
                            ? textoAyuda('Aprobar', 'Approve')
                            : textoAyuda('Responder', 'Reply'),
                        () => _decidir(
                          fila,
                          _criticas ? 'aprobada' : 'respondida',
                          _criticas
                              ? textoAyuda(
                                  'Aprobar solicitud',
                                  'Approve request',
                                )
                              : textoAyuda(
                                  'Responder solicitud',
                                  'Reply to request',
                                ),
                        ),
                      ),
                    if (_criticas && !_parametrosCompletos(fila))
                      Text(
                        textoAyuda(
                          'Aprobación no disponible. Faltan parámetros para revisar.',
                          'Approval unavailable. Required parameters are missing.',
                        ),
                      ),
                    _boton(
                      textoAyuda('Rechazar', 'Reject'),
                      () => _decidir(
                        fila,
                        'rechazada',
                        textoAyuda('Rechazar solicitud', 'Reject request'),
                      ),
                    ),
                  ],
                ),
              if (_criticas &&
                  fila['vencida'] != true &&
                  fila['estado'] == 'aprobada' &&
                  fila['ejecutada'] != true)
                if (_parametrosCompletos(fila) &&
                    _puedeEjecutar(fila['accion']) &&
                    resultado['hay_ejecutor_operativo'] == true)
                  _boton(
                    _etiquetaEjecutar(fila['accion']),
                    () => _ejecutar(fila),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      textoAyuda(
                        'Aprobación registrada. Ejecución no confirmada.',
                        'Approval recorded. Execution not confirmed.',
                      ),
                    ),
                  ),
            ],
          ),
        ),
    ];
  }

  String _estadoAdministrador(Object? estado) => switch (estado) {
    'activo' => textoAyuda('Activo', 'Active'),
    'bloqueado' => textoAyuda('Bloqueado', 'Blocked'),
    'revocado' => textoAyuda('Revocado', 'Revoked'),
    'pendiente' => textoAyuda('Pendiente', 'Pending'),
    _ => textoAyuda('Estado no disponible', 'Status unavailable'),
  };

  String _nombreRol(String rol) => switch (rol) {
    'AP' => textoAyuda('Administrador Principal', 'Principal Administrator'),
    'AS' => textoAyuda('Administrador Secundario', 'Secondary Administrator'),
    'AN' => textoAyuda('Analista', 'Analyst'),
    _ => rol,
  };

  String _estadoSolicitud(Object? estado) => switch (estado) {
    'pendiente' => textoAyuda('Pendiente', 'Pending'),
    'aprobada' => textoAyuda('Aprobada', 'Approved'),
    'respondida' => textoAyuda('Respondida', 'Answered'),
    'rechazada' => textoAyuda('Rechazada', 'Declined'),
    _ => '',
  };

  String _nombreAccion(Object? codigo) => switch (codigo) {
    'ayuda.resolucion' => textoAyuda(
      'Propuesta de solución enviada',
      'Solution proposal sent',
    ),
    'ayuda.reapertura' => textoAyuda(
      'Reapertura de reporte',
      'Report reopening',
    ),
    'ayuda.reapertura_rechazada' => textoAyuda(
      'Reapertura de reporte rechazada',
      'Report reopening declined',
    ),
    'ayuda.cierre' => textoAyuda('Cierre de reporte', 'Report closure'),
    'configurar_panel' => textoAyuda(
      'Configuración del panel administrativo',
      'Administrative panel settings',
    ),
    'gemini.cierre_directo' => textoAyuda(
      'Desactivación del acceso directo a Gemini',
      'Direct Gemini access disabled',
    ),
    'revocar' => textoAyuda(
      'Revocación de permisos administrativos',
      'Administrative permissions revoked',
    ),
    'cambiar_rol' => textoAyuda(
      'Asignación de rol administrativo',
      'Administrator role assigned',
    ),
    'bloquear' => textoAyuda(
      'Bloqueo de acceso administrativo',
      'Administrator access blocked',
    ),
    'reactivar' => textoAyuda(
      'Reactivación de acceso administrativo',
      'Administrator access restored',
    ),
    'administradores.permiso' => textoAyuda(
      'Cambio de permiso administrativo',
      'Administrator permission change',
    ),
    'solicitud_informacion_creada' => textoAyuda(
      'Solicitud de información registrada',
      'Information request submitted',
    ),
    'solicitud_informacion_respondida' => textoAyuda(
      'Respuesta a solicitud de información',
      'Information request answered',
    ),
    'solicitud_informacion_rechazada' => textoAyuda(
      'Rechazo de solicitud de información',
      'Information request declined',
    ),
    'solicitud_critica_creada' => textoAyuda(
      'Solicitud crítica registrada',
      'Critical request submitted',
    ),
    'solicitud_critica_aprobada' => textoAyuda(
      'Aprobación de solicitud crítica',
      'Critical request approved',
    ),
    'solicitud_critica_rechazada' => textoAyuda(
      'Rechazo de solicitud crítica',
      'Critical request declined',
    ),
    'usuarios.bloquear' || 'identidad.bloquear' => textoAyuda(
      'Suspensión estudiantil',
      'Student suspension',
    ),
    'usuarios.reactivar' || 'identidad.reactivar' => textoAyuda(
      'Reactivación estudiantil',
      'Student reactivation',
    ),
    'identidad.recuperar' => textoAyuda(
      'Recuperación de contraseña',
      'Password reset',
    ),
    'identidad.preparar' => textoAyuda(
      'Preparación de operación de identidad',
      'Identity operation prepared',
    ),
    'identidad.envio_iniciado' => textoAyuda(
      'Solicitud de correo iniciada',
      'Email request started',
    ),
    'configurar_ejecutor' => textoAyuda(
      'Configuración del ejecutor de identidad',
      'Identity worker settings',
    ),
    'mantenimiento.activar' => textoAyuda(
      'Activación de mantenimiento',
      'Maintenance activation',
    ),
    'mantenimiento.desactivar' => textoAyuda(
      'Finalización de mantenimiento',
      'Maintenance ended',
    ),
    'mantenimiento.activar_automatico' => textoAyuda(
      'Inicio automático de mantenimiento',
      'Automatic maintenance start',
    ),
    'mantenimiento.finalizar_automatico' => textoAyuda(
      'Finalización automática de mantenimiento',
      'Automatic maintenance end',
    ),
    'mantenimiento.expirar' => textoAyuda(
      'Vencimiento de la solicitud de mantenimiento',
      'Maintenance request expired',
    ),
    'mantenimiento.revertir' => textoAyuda(
      'Reversión de mantenimiento',
      'Maintenance reverted',
    ),
    'notificaciones.masivas' => textoAyuda(
      'Notificación masiva',
      'Mass notification',
    ),
    'notificaciones.individuales' => textoAyuda(
      'Notificación individual enviada',
      'Individual notification sent',
    ),
    'mensajes.publicar' => textoAyuda(
      'Comunicado publicado',
      'Announcement published',
    ),
    'mensajes.retirar' => textoAyuda(
      'Comunicado retirado',
      'Announcement withdrawn',
    ),
    final String codigo when codigo.isNotEmpty => codigo,
    _ => textoAyuda('Acción sin código registrado', 'No action code recorded'),
  };

  String _tituloAuditoria(DatosRpc fila) {
    final accion = fila['accion'];
    final datos = _datosOpcionales(fila['datos_nuevos']);
    if (accion == 'administradores.permiso') {
      return switch (datos['habilitado']) {
        true => textoAyuda(
          'Restauración de permiso administrativo',
          'Administrator permission restored',
        ),
        false => textoAyuda(
          'Suspensión de permiso administrativo',
          'Administrator permission suspended',
        ),
        _ => _nombreAccion(accion),
      };
    }
    final solicitada = datos['accion_solicitada'] ?? datos['accion'];
    return [
      _nombreAccion(accion),
      if (accion is String &&
          accion.startsWith('solicitud_critica_') &&
          solicitada is String)
        _nombreAccion(solicitada),
    ].join(' · ');
  }

  String? _resultadoAuditoria(DatosRpc fila) {
    if (fila['resultado'] case final String resultado) return resultado;
    final nuevos = fila['datos_nuevos'];
    if (nuevos is! Map) return null;
    if (nuevos['exito'] == true ||
        nuevos['ejecutado'] == true ||
        nuevos['ejecutada'] == true) {
      return 'confirmado';
    }
    if (nuevos['exito'] == false || nuevos['error'] is String) return 'error';
    return switch (nuevos['estado']) {
      'aprobada' || 'rechazada' || 'respondida' => nuevos['estado'] as String,
      _ => null,
    };
  }

  String _etiquetaResultado(String codigo) => switch (codigo) {
    'confirmado' => textoAyuda('Confirmado', 'Confirmed'),
    'error' => textoAyuda('Error registrado', 'Recorded error'),
    'solicitado' => textoAyuda('Solicitado', 'Requested'),
    'bloqueado' => textoAyuda('Bloqueado', 'Blocked'),
    'no_confirmado' => textoAyuda('Sin confirmación', 'Unconfirmed'),
    _ => _estadoSolicitud(codigo),
  };

  List<Widget> _auditoria(DatosRpc resultado) {
    final registros = filasRpc(resultado['registros']);
    final acciones = {
      for (final accion
          in (resultado['acciones'] as List? ?? const []).whereType<String>())
        accion: _nombreAccion(accion),
    };
    final responsables = {
      for (final fila in filasRpc(resultado['responsables'] ?? const []))
        fila['uid'] as String: _responsableAuditoria(
          fila['uid'] as String,
          fila['nombre'],
          fila['rol'],
          fila['es_titular'],
          fila['origen'],
        ),
    };
    final etiquetasRepetidas = <String, int>{};
    for (final etiqueta in responsables.values) {
      etiquetasRepetidas.update(
        etiqueta,
        (cantidad) => cantidad + 1,
        ifAbsent: () => 1,
      );
    }
    final opcionesResponsables = {
      for (final entrada in responsables.entries)
        entrada.key: etiquetasRepetidas[entrada.value] == 1
            ? entrada.value
            : '${entrada.value} · ${entrada.key}',
    };
    final resultados = {
      for (final codigo in [
        'confirmado',
        'error',
        'bloqueado',
        'no_confirmado',
        'solicitado',
        'aprobada',
        'rechazada',
        'respondida',
      ])
        codigo: _etiquetaResultado(codigo),
    };
    final dias = <DateTime?, List<DatosRpc>>{};
    for (final fila in registros) {
      final fecha = DateTime.tryParse('${fila['creado_en']}')?.toLocal();
      dias
          .putIfAbsent(
            fecha == null ? null : DateUtils.dateOnly(fecha),
            () => [],
          )
          .add(fila);
    }
    return [
      if (resultado.containsKey('acciones')) ...[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _chipSelector(
              textoAyuda('Acción', 'Action'),
              _auditoriaAccion,
              acciones,
              (v) {
                _auditoriaAccion = v;
                _cargar(reiniciar: true);
              },
            ),
            _chipSelector(
              textoAyuda('Responsable', 'Staff member'),
              _auditoriaActor,
              opcionesResponsables,
              (v) {
                _auditoriaActor = v;
                _cargar(reiniciar: true);
              },
            ),
            _chipSelector(
              textoAyuda('Resultado', 'Outcome'),
              _auditoriaResultado,
              resultados,
              (v) {
                _auditoriaResultado = v;
                _cargar(reiniciar: true);
              },
            ),
            ActionChip(
              label: Text(
                _auditoriaPeriodo == null
                    ? textoAyuda('Período', 'Date range')
                    : '${MaterialLocalizations.of(context).formatShortDate(_auditoriaPeriodo!.start)} – ${MaterialLocalizations.of(context).formatShortDate(_auditoriaPeriodo!.end)}',
              ),
              avatar: const Icon(Icons.calendar_month_outlined, size: 16),
              onPressed: () async {
                final hoy = DateUtils.dateOnly(DateTime.now());
                final fechaMasAntigua = DateTime.tryParse(
                  '${resultado['fecha_mas_antigua']}',
                )?.toLocal();
                final primerDia = fechaMasAntigua == null
                    ? DateTime(2020)
                    : DateUtils.dateOnly(fechaMasAntigua);
                final limite = primerDia.isAfter(hoy) ? hoy : primerDia;
                final periodo = await seleccionarPeriodoAuditoria(
                  context,
                  primeraFecha: limite,
                  ultimaFecha: hoy,
                  actual: _auditoriaPeriodo,
                );
                if (mounted && periodo != null) {
                  _auditoriaPeriodo = periodo;
                  _cargar(reiniciar: true);
                }
              },
            ),
            if (_auditoriaPeriodo != null)
              ActionChip(
                label: Text(textoAyuda('Quitar período', 'Clear dates')),
                onPressed: () {
                  _auditoriaPeriodo = null;
                  _cargar(reiniciar: true);
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
      ],
      if (dias.isEmpty)
        ListTile(
          title: Text(
            textoAyuda(
              'Sin registros para estos filtros',
              'No records match these filters',
            ),
          ),
        ),
      for (final entrada in dias.entries) ...[
        if (entrada.key case final dia?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              MaterialLocalizations.of(context).formatFullDate(dia),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        for (final fila in entrada.value)
          AppSurfaceCard(
            child: ExpansionTile(
              leading: Icon(switch ('${fila['accion']}'.split('.').first) {
                'notificaciones' || 'mensajes' => Icons.campaign_outlined,
                'mantenimiento' => Icons.construction_outlined,
                'ayuda' => Icons.support_agent,
                'usuarios' || 'revocar' => Icons.manage_accounts_outlined,
                _ => Icons.fact_check_outlined,
              }),
              title: Text(_tituloAuditoria(fila)),
              subtitle: Text(
                [
                  _responsableAuditoria(
                    '${fila['actor_uid'] ?? ''}',
                    fila['actor_nombre'],
                    fila['rol_en_evento'] ?? fila['actor_rol'],
                    fila['actor_es_titular'],
                    fila['actor_origen'],
                  ),
                  if (fila['reporte_numero'] case final Object numero)
                    '#${numero.toString().padLeft(6, '0')}',
                  if (DateTime.tryParse('${fila['creado_en']}')
                      case final fecha?)
                    TimeFormatService.instance.formatInstant(context, fecha),
                  if ((fila['objetivo_nombre'] ?? fila['objetivo_uid'])
                      case final String objetivo)
                    objetivo,
                  if (_resultadoAuditoria(fila) case final codigo?)
                    _etiquetaResultado(codigo),
                ].join(' · '),
              ),
              children: [
                if (fila['rol_en_evento'] == null &&
                    fila['actor_rol'] is String)
                  _filaDetalle(
                    textoAyuda(
                      'Rol actual del responsable',
                      'Staff member’s current role',
                    ),
                    _nombreRol(fila['actor_rol'] as String),
                  ),
                if (fila['motivo_original'] case final String original)
                  _filaDetalle(
                    textoAyuda('Motivo original', 'Original reason'),
                    original,
                  ),
                if (fila['respuesta_registrada'] case final String respuesta)
                  _filaDetalle(
                    textoAyuda(
                      'Respuesta o motivo de rechazo',
                      'Response or reason for rejection',
                    ),
                    respuesta,
                  ),
                if (fila['motivo'] case final String motivo
                    when motivo.isNotEmpty && motivo != fila['motivo_original'])
                  ListTile(
                    title: Text(
                      textoAyuda('Motivo registrado', 'Recorded reason'),
                    ),
                    subtitle: Text(motivo),
                  ),
                if (fila['datos_anteriores'] case {
                  'estado': final String anterior,
                })
                  if (fila['datos_nuevos'] case {'estado': final String nuevo}
                      when anterior != nuevo)
                    ListTile(
                      leading: const Icon(Icons.swap_horiz_rounded),
                      title: Text(
                        textoAyuda('Cambio de estado', 'Status change'),
                      ),
                      subtitle: Text(
                        '${_estadoAuditoria(anterior, datos: objetoRpc(fila['datos_anteriores']), historico: fila['confirmacion_historica'] as bool?)} → '
                        '${_estadoAuditoria(nuevo, datos: objetoRpc(fila['datos_nuevos']))}',
                      ),
                    ),
                if (fila['estado_administrativo_nuevo']
                    case final String posterior)
                  _filaDetalle(
                    textoAyuda(
                      'Estado administrativo',
                      'Administrative status',
                    ),
                    '${fila['estado_administrativo_anterior'] is String ? _estadoIdentidad(fila['estado_administrativo_anterior'] as String) : textoAyuda('Anterior sin registro', 'Previous status unrecorded')} → ${_estadoIdentidad(posterior)}',
                  ),
                if (_datosOpcionales(fila['datos_nuevos'])['fase']
                    case final String fase)
                  _filaDetalle(
                    textoAyuda('Fase técnica', 'Technical phase'),
                    [
                      _datosOpcionales(fila['datos_anteriores'])['fase'],
                      fase,
                    ].whereType<String>().join(' → '),
                  ),
                if (_datosOpcionales(fila['datos_nuevos'])['correo'] ==
                    'solicitud_aceptada')
                  _filaDetalle(
                    textoAyuda('Correo de Firebase', 'Firebase email'),
                    textoAyuda(
                      'Solicitud aceptada · Entrega sin confirmar',
                      'Request accepted · Delivery unconfirmed',
                    ),
                  ),
                if (_datosOpcionales(fila['datos_anteriores'])['rol']
                    case final String anterior)
                  if (_datosOpcionales(fila['datos_nuevos'])['rol']
                      case final String nuevo when nuevo != anterior)
                    _filaDetalle(
                      textoAyuda('Cambio de rol', 'Role change'),
                      '${_nombreRol(anterior)} → ${_nombreRol(nuevo)}',
                    ),
                if (_datosOpcionales(fila['datos_nuevos'])['codigo']
                    case final String codigo
                    when fila['accion'] == 'administradores.permiso')
                  _filaDetalle(
                    textoAyuda('Permiso afectado', 'Affected permission'),
                    nombrePermisoAdministrativo(codigo),
                  ),
                ExpansionTile(
                  leading: const Icon(Icons.code_rounded),
                  title: Text(
                    textoAyuda('Información técnica', 'Technical information'),
                  ),
                  children: [_detalleTecnicoAuditoria(fila)],
                ),
              ],
            ),
          ),
      ],
    ];
  }

  String _estadoIdentidad(String estado) => switch (estado) {
    'bloqueado' => textoAyuda('Cuenta suspendida', 'Suspended account'),
    'reactivado' || 'activo' => textoAyuda('Cuenta activa', 'Active account'),
    _ => estado,
  };

  String _responsableAuditoria(
    String uid,
    Object? nombre,
    Object? rol,
    Object? titular,
    Object? origen,
  ) {
    if (nombre is String && nombre.trim().isNotEmpty) {
      final cargo = rol is String
          ? titular == true && rol == 'AP'
                ? textoAyuda(
                    'Administrador Principal titular',
                    'Principal Administrator (account holder)',
                  )
                : _nombreRol(rol)
          : null;
      return [nombre, ?cargo].join(' · ');
    }
    return switch (origen) {
      'sistema' => textoAyuda(
        'Operación automatizada · $uid',
        'Automated operation · $uid',
      ),
      'interno' => textoAyuda(
        'Operación interna · $uid',
        'Internal operation · $uid',
      ),
      _ => textoAyuda(
        'Responsable histórico · $uid',
        'Historical staff member · $uid',
      ),
    };
  }

  String _estadoAuditoria(
    String codigo, {
    required DatosRpc datos,
    bool? historico,
  }) {
    for (final estado in EstadoReporte.values) {
      if (estado.codigo != codigo) continue;
      if (estado == EstadoReporte.resuelto) {
        if (historico == null && !datos.containsKey('confirmacion_solucion')) {
          return textoAyuda('Resuelto', 'Resolved');
        }
        return etiquetaEstadoReporte(
          estado,
          confirmado:
              datos['confirmacion_solucion'] == true || historico == true,
        );
      }
      return etiquetaEstadoReporte(estado);
    }
    final solicitud = _estadoSolicitud(codigo);
    if (solicitud.isNotEmpty) return solicitud;
    return _estadoAdministrador(codigo);
  }

  Widget _detalleTecnicoAuditoria(DatosRpc fila) {
    final json = const JsonEncoder.withIndent('  ').convert({
      for (final campo in [
        'id',
        'accion',
        'actor_uid',
        'objetivo_uid',
        'datos_anteriores',
        'datos_nuevos',
      ])
        campo: _datosTecnicosVisibles(fila[campo]),
    });
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: json));
                if (mounted) {
                  showAppStatusSnackBar(
                    context,
                    message: textoAyuda(
                      'Información copiada',
                      'Information copied',
                    ),
                  );
                }
              },
              icon: const Icon(Icons.copy_rounded),
              label: Text(
                textoAyuda(
                  'Copiar información técnica',
                  'Copy technical information',
                ),
              ),
            ),
          ),
          SelectableText(
            json,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(fontFamily: 'monospace', height: 1.35),
          ),
        ],
      ),
    );
  }

  Object? _datosTecnicosVisibles(Object? valor) => switch (valor) {
    final Map datos => {
      for (final entrada in datos.entries)
        if (entrada.key is String &&
            !_claveSensible.hasMatch(entrada.key as String))
          entrada.key as String: _datosTecnicosVisibles(entrada.value),
    },
    final List filas => filas.map(_datosTecnicosVisibles).toList(),
    _ => valor,
  };

  static final _claveSensible = RegExp(
    r'password|contrase|secret|clave_privada|private.?key|^token$|(?:auth|access|refresh|id|debug).?token|token.?(?:auth|access|refresh|id|debug)|authorization|oob|(?:recovery|reset).?(?:url|link)|enlace|api.?key',
    caseSensitive: false,
  );

  Widget _chipSelector(
    String etiqueta,
    String? seleccionado,
    Map<String, String> opciones,
    void Function(String?) elegir,
  ) => ActionChip(
    avatar: const Icon(Icons.expand_more_rounded, size: 16),
    label: Text(opciones[seleccionado] ?? etiqueta),
    onPressed: () async {
      final valor = await seleccionarOpcionAyuda(
        context,
        titulo: etiqueta,
        actual: seleccionado ?? '',
        opciones: {'': textoAyuda('Todos', 'All'), ...opciones},
      );
      if (!mounted || valor == null) return;
      elegir(valor.isEmpty ? null : valor);
    },
  );

  List<Widget> _operaciones(DatosRpc resultado) {
    final modulo = widget.modulo;
    if (modulo == ModuloAdministrativo.mantenimiento) {
      final activo = resultado['mantenimiento_activo'] == true;
      final programado = resultado['programado'] == true;
      final pendiente = resultado['pendiente_ejecucion'] == true;
      final sincronizacionPendiente =
          resultado['sincronizacion_pendiente'] == true;
      final tieneVentana = activo || programado;
      return [
        AppSurfaceCard(
          child: ListTile(
            title: Text(
              sincronizacionPendiente
                  ? textoAyuda(
                      'Sincronización de mantenimiento pendiente',
                      'Maintenance sync pending',
                    )
                  : activo
                  ? textoAyuda('Mantenimiento activo', 'Maintenance enabled')
                  : pendiente
                  ? textoAyuda(
                      'Mantenimiento aprobado por ejecutar',
                      'Approved maintenance pending execution',
                    )
                  : programado
                  ? textoAyuda(
                      'Mantenimiento programado',
                      'Maintenance scheduled',
                    )
                  : textoAyuda('Servicio disponible', 'Service available'),
            ),
            leading: Icon(
              activo
                  ? Icons.build_outlined
                  : programado
                  ? Icons.event_outlined
                  : Icons.check_circle_outline,
            ),
            subtitle: tieneVentana
                ? Text(
                    [
                      if (resultado['titulo'] case final String titulo) titulo,
                      if (resultado['descripcion']
                          case final String descripcion)
                        descripcion,
                      for (final clave in ['inicio', 'fin'])
                        if (DateTime.tryParse('${resultado[clave]}')?.toLocal()
                            case final DateTime hora)
                          '${MaterialLocalizations.of(context).formatCompactDate(hora)} ${TimeOfDay.fromDateTime(hora).format(context)}',
                    ].join(' · '),
                  )
                : null,
          ),
        ),
        if (_titular != null && _permite('mantenimiento.gestionar')) ...[
          const SizedBox(height: 12),
          if (sincronizacionPendiente)
            _boton(
              textoAyuda('Reanudar sincronización', 'Resume sync'),
              () => _accion(() async {
                await _ejecutarDirecta('mantenimiento.reanudar', const {});
                return textoAyuda(
                  'Sincronización confirmada.',
                  'Sync confirmed.',
                );
              }),
            ),
          if (!tieneVentana)
            _formularioMantenimientoTitular()
          else if (pendiente)
            Text(
              textoAyuda(
                'La ejecución manual está disponible en Solicitudes críticas.',
                'Manual execution is available in Critical requests.',
              ),
            )
          else
            OutlinedButton.icon(
              icon: const Icon(Icons.stop_circle_outlined),
              onPressed: _ocupado
                  ? null
                  : () => _solicitar(
                      'mantenimiento.desactivar',
                      textoAyuda('Finalizar mantenimiento', 'End maintenance'),
                    ),
              label: Text(textoAyuda('Finalizar anticipadamente', 'End early')),
            ),
          if (_permite('auditoria.consultar'))
            AppSurfaceCard(
              child: ExpansionTile(
                leading: const Icon(Icons.history),
                title: Text(
                  textoAyuda(
                    'Cambios recientes de mantenimiento',
                    'Recent maintenance changes',
                  ),
                ),
                onExpansionChanged: (abierto) {
                  if (abierto && _historialMantenimiento == null) {
                    setState(() => _historialMantenimiento = _repo.auditoria());
                  }
                },
                children: [
                  if (_historialMantenimiento case final historial?)
                    FutureBuilder<DatosRpc>(
                      future: historial,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return TextButton(
                            onPressed: () => setState(
                              () => _historialMantenimiento = _repo.auditoria(),
                            ),
                            child: Text(textoAyuda('Reintentar', 'Retry')),
                          );
                        }
                        if (!snapshot.hasData) {
                          return const LinearProgressIndicator();
                        }
                        final registros = filasRpc(snapshot.data!['registros'])
                            .where(
                              (fila) => '${fila['accion']}'.startsWith(
                                'mantenimiento.',
                              ),
                            )
                            .toList();
                        return Column(
                          children: [
                            if (registros.isEmpty)
                              ListTile(
                                title: Text(
                                  textoAyuda(
                                    'Sin cambios en los registros recientes',
                                    'No recent changes recorded',
                                  ),
                                ),
                              ),
                            for (final fila in registros)
                              ListTile(
                                dense: true,
                                title: Text(_nombreAccion(fila['accion'])),
                                subtitle: Text(
                                  fechaAyuda(context, fila['creado_en']),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                ],
              ),
            ),
        ],
      ];
    }
    final mensajes = modulo == ModuloAdministrativo.mensajes;
    String vigencia(DatosRpc fila) {
      if (fila['retirada_en'] != null) return 'retiradas';
      final fin = DateTime.tryParse('${fila['vigente_hasta']}');
      return fin != null && !fin.isAfter(DateTime.now())
          ? 'vencidas'
          : 'activas';
    }

    final publicaciones = filasRpc(resultado['comunicaciones']).where((fila) {
      if ((fila['tipo'] == 'mensaje') != mensajes) return false;
      if (!_coincideBusqueda(fila, const [
        'titulo',
        'cuerpo',
        'destinatario_nombre',
      ])) {
        return false;
      }
      if (_filtroComunicacion == 'todas') return true;
      if (mensajes) return vigencia(fila) == _filtroComunicacion;
      return fila['tipo'] == _filtroComunicacion;
    }).toList();
    final categorias = mensajes
        ? [
            ('activas', textoAyuda('Activos', 'Active')),
            ('retiradas', textoAyuda('Retirados', 'Withdrawn')),
            ('vencidas', textoAyuda('Vencidos', 'Expired')),
          ]
        : [
            (
              'notificacion_individual',
              textoAyuda('Individuales', 'Individual'),
            ),
            ('notificacion_masiva', textoAyuda('Masivas', 'Mass')),
          ];
    return [
      FilledButton.icon(
        icon: Icon(mensajes ? Icons.edit_outlined : Icons.person_outline),
        label: Text(
          mensajes
              ? textoAyuda('Publicar comunicado', 'Publish announcement')
              : textoAyuda('Notificar a un estudiante', 'Notify a student'),
        ),
        onPressed: _ocupado ? null : () => _publicar(individual: !mensajes),
      ),
      if (!mensajes &&
          _permite('solicitudes.criticas.crear') &&
          (_titular == null || _permite('notificaciones.masivas')))
        FilledButton.tonalIcon(
          icon: const Icon(Icons.campaign_outlined),
          label: Text(
            _titular != null
                ? textoAyuda(
                    'Enviar notificación masiva',
                    'Send mass notification',
                  )
                : textoAyuda(
                    'Solicitar notificación masiva',
                    'Request mass notification',
                  ),
          ),
          onPressed: _ocupado
              ? null
              : () => _solicitar(
                  'notificaciones.masivas',
                  textoAyuda('Notificación masiva', 'Mass notification'),
                ),
        ),
      if (!mensajes && _titular != null)
        Text(
          textoAyuda(
            'Envíos internos · Push no disponible',
            'In-app delivery · Push unavailable',
          ),
        ),
      if (_titular != null)
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (codigo, etiqueta) in [
              ('todas', textoAyuda('Todas', 'All')),
              ...categorias,
            ])
              FilterChip(
                label: Text(etiqueta),
                selected: codigo == _filtroComunicacion,
                onSelected: (_) => setState(() => _filtroComunicacion = codigo),
              ),
          ],
        ),
      if (publicaciones.isEmpty)
        ListTile(
          title: Text(textoAyuda('Sin publicaciones', 'No publications')),
        ),
      for (final fila in publicaciones)
        AppSurfaceCard(
          child: ListTile(
            title: Text(fila['titulo'] as String),
            subtitle: Text(
              [
                '${fila['cuerpo']}',
                _fecha(context, fila['creado_en']),
                if (fila['autor_nombre'] case final String autor) autor,
                if (!mensajes) ...[
                  textoAyuda('Publicada dentro de la app', 'Published in-app'),
                  if (fila['tipo'] == 'notificacion_masiva')
                    textoAyuda('Estudiantes habilitados', 'Eligible students')
                  else if (fila['destinatario_nombre']
                      case final String destinatario)
                    destinatario,
                ],
                if (fila['vigente_hasta'] != null)
                  '${textoAyuda('Vigente hasta', 'Expires')} · ${_fecha(context, fila['vigente_hasta'])}',
                if (mensajes)
                  switch (vigencia(fila)) {
                    'retiradas' => textoAyuda('Retirado', 'Withdrawn'),
                    'vencidas' => textoAyuda('Vencido', 'Expired'),
                    _ => textoAyuda('Activo', 'Active'),
                  },
              ].join('\n'),
            ),
            trailing:
                mensajes && _titular != null && vigencia(fila) == 'activas'
                ? IconButton(
                    tooltip: textoAyuda(
                      'Retirar comunicado',
                      'Withdraw announcement',
                    ),
                    icon: const Icon(Icons.visibility_off_outlined),
                    onPressed: _ocupado
                        ? null
                        : () => _retirar(fila['id'] as String),
                  )
                : null,
          ),
        ),
    ];
  }

  Widget _boton(String texto, VoidCallback ejecutar) =>
      TextButton(onPressed: _ocupado ? null : ejecutar, child: Text(texto));

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.modulo == ModuloAdministrativo.usuarios ||
          (widget.contexto.esTitular &&
              [
                ModuloAdministrativo.administradores,
                ModuloAdministrativo.auditoria,
                ModuloAdministrativo.mensajes,
                ModuloAdministrativo.notificaciones,
              ].contains(widget.modulo)))
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: AppSearchField(
            controller: _busqueda,
            label: switch (widget.modulo) {
              ModuloAdministrativo.usuarios => textoAyuda(
                'Buscar por nombre, correo o UID',
                'Search by name, email or UID',
              ),
              ModuloAdministrativo.administradores => textoAyuda(
                'Buscar por nombre o correo',
                'Search by name or email',
              ),
              ModuloAdministrativo.auditoria => textoAyuda(
                'Buscar en auditoría',
                'Search audit log',
              ),
              _ => textoAyuda(
                'Buscar por título o contenido',
                'Search by title or content',
              ),
            },
            clearLabel: textoAyuda('Limpiar búsqueda', 'Clear search'),
            onChanged: (_) {
              if (widget.modulo == ModuloAdministrativo.usuarios ||
                  widget.modulo == ModuloAdministrativo.auditoria) {
                _demoraBusqueda?.cancel();
                _demoraBusqueda = Timer(
                  const Duration(milliseconds: 280),
                  () => _cargar(reiniciar: true),
                );
              } else {
                setState(() {});
              }
            },
            onSubmitted:
                widget.modulo == ModuloAdministrativo.usuarios ||
                    widget.modulo == ModuloAdministrativo.auditoria
                ? (_) => _cargar(reiniciar: true)
                : null,
          ),
        ),
      if (widget.modulo == ModuloAdministrativo.auditoria &&
          widget.contexto.esTitular)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            textoAyuda(
              'Busca por número de reporte, responsable, motivo, entidad o identificador interno.',
              'Search by report number, staff member, reason, entity or internal ID.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      if (widget.modulo == ModuloAdministrativo.solicitudes &&
          _permite('solicitudes.criticas.crear'))
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(
                value: false,
                label: Text(textoAyuda('Información', 'Information')),
              ),
              ButtonSegment(
                value: true,
                label: Text(textoAyuda('Críticas', 'Critical')),
              ),
            ],
            selected: {_criticas},
            onSelectionChanged: _ocupado
                ? null
                : (seleccion) {
                    _criticas = seleccion.single;
                    _cargar(reiniciar: true);
                  },
          ),
        ),
      FutureBuilder<DatosRpc>(
        future: _datos,
        builder: (context, snapshot) {
          if (_mantenimientoSincronizado == null &&
              snapshot.connectionState != ConnectionState.done &&
              (snapshot.data == null ||
                  widget.modulo != ModuloAdministrativo.usuarios)) {
            return const LinearProgressIndicator();
          }
          final resultado = _mantenimientoSincronizado ?? snapshot.data;
          if (resultado == null) {
            return _boton(
              textoAyuda(
                'No se cargó el módulo. Reintentar',
                'Module could not be loaded. Retry',
              ),
              () => _cargar(cursor: _cursorActual),
            );
          }
          final contenido = switch (widget.modulo) {
            ModuloAdministrativo.administradores => _administradores(resultado),
            ModuloAdministrativo.usuarios => _usuarios(resultado),
            ModuloAdministrativo.solicitudes => _solicitudes(resultado),
            ModuloAdministrativo.auditoria => _auditoria(resultado),
            _ => _operaciones(resultado),
          };
          final siguiente = cursorRpc(resultado);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (contenido.isEmpty)
                Text(textoAyuda('Sin registros.', 'No records.')),
              for (final campo in contenido)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: campo,
                ),
              if (siguiente != null || _cursorPrevio.isNotEmpty)
                Wrap(
                  children: [
                    if (_cursorPrevio.isNotEmpty)
                      _boton(
                        textoAyuda('Anterior', 'Previous'),
                        () => _cargar(cursor: _cursorPrevio.removeLast()),
                      ),
                    if (siguiente != null)
                      _boton(textoAyuda('Siguiente', 'Next'), () {
                        _cursorPrevio.add(_cursorActual);
                        _cargar(cursor: siguiente);
                      }),
                  ],
                ),
            ],
          );
        },
      ),
    ],
  );
}

String _fecha(BuildContext context, Object? valor) =>
    fechaAyuda(context, valor);

DatosRpc _datosOpcionales(Object? valor) =>
    valor is Map ? objetoRpc(valor) : const {};

class _SelectorDestinatario extends StatefulWidget {
  const _SelectorDestinatario({required this.buscar, required this.nombre});

  final Future<List<DatosRpc>> Function(String) buscar;
  final String Function(DatosRpc) nombre;

  @override
  State<_SelectorDestinatario> createState() => _SelectorDestinatarioState();
}

class _SelectorDestinatarioState extends State<_SelectorDestinatario> {
  final _busqueda = TextEditingController();
  Future<List<DatosRpc>>? _resultados;
  Timer? _espera;

  @override
  void dispose() {
    _espera?.cancel();
    _busqueda.dispose();
    super.dispose();
  }

  void _buscar(String valor) {
    _espera?.cancel();
    final consulta = valor.trim();
    final resultados = consulta.isEmpty ? null : widget.buscar(consulta);
    setState(() => _resultados = resultados);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionHeading(
          title: textoAyuda('Seleccionar destinatario', 'Select recipient'),
        ),
        const SizedBox(height: 12),
        AppSearchField(
          controller: _busqueda,
          label: textoAyuda('Nombre, correo o UID', 'Name, email or UID'),
          clearLabel: textoAyuda('Limpiar búsqueda', 'Clear search'),
          onChanged: (valor) {
            _espera?.cancel();
            _espera = Timer(
              const Duration(milliseconds: 300),
              () => _buscar(valor),
            );
          },
          onSubmitted: _buscar,
        ),
        const SizedBox(height: 8),
        Expanded(
          child: FutureBuilder<List<DatosRpc>>(
            future: _resultados,
            builder: (context, snapshot) {
              if (_resultados == null) return const SizedBox.shrink();
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final filas = snapshot.data;
              if (filas == null) {
                return Center(
                  child: TextButton.icon(
                    onPressed: () => _buscar(_busqueda.text),
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      textoAyuda(
                        'No se pudo buscar. Reintentar',
                        'Search failed. Retry',
                      ),
                    ),
                  ),
                );
              }
              if (filas.isEmpty) {
                return Center(
                  child: Text(textoAyuda('Sin coincidencias', 'No matches')),
                );
              }
              return ListView.separated(
                itemCount: filas.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, i) {
                  final fila = filas[i];
                  final correo = (fila['correo_principal'] as String?)?.trim();
                  return AppSurfaceCard(
                    child: ListTile(
                      leading: const Icon(Icons.person_outline),
                      title: Text(widget.nombre(fila)),
                      subtitle: Text(
                        correo == null || correo.isEmpty
                            ? textoAyuda(
                                'Sin correo registrado',
                                'No registered email',
                              )
                            : correo,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.pop(context, fila),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}
