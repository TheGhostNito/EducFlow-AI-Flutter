import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/repositorio_panel_administrativo.dart';
import '../../services/sincronizacion_ayuda.dart';
import '../../widgets/app_status_snackbar.dart';
import '../../widgets/app_chat_style.dart';
import '../../widgets/app_surface_card.dart';
import '../../services/time_format_service.dart';
import '../../widgets/app_transparent_app_bar.dart';
import 'adjuntos_reporte_ayuda.dart';
import 'formulario_ayuda.dart';
import 'detalle_reporte_ayuda.dart';
import 'lectura_chat_ayuda.dart';

class ConversacionReporteAyuda extends StatefulWidget {
  const ConversacionReporteAyuda({
    super.key,
    required this.id,
    required this.repositorio,
    this.adjuntos,
    required this.soporte,
  });

  final String id;
  final RepositorioConversacionAyuda repositorio;
  final AdjuntosAyudaSupabase? adjuntos;
  final bool soporte;

  @override
  State<ConversacionReporteAyuda> createState() =>
      _ConversacionReporteAyudaState();
}

class _ConversacionReporteAyudaState extends State<ConversacionReporteAyuda> {
  final _entrada = TextEditingController();
  final _foco = FocusNode();
  final _scroll = ScrollController();
  final _avisoActual = GlobalKey();
  late Future<DetalleReporteAyuda> _futuro = _consultar();
  final _anteriores = <MensajeAyuda>[];
  DatosRpc? _cursor;
  bool _pagino = false;
  bool _cargando = false;
  bool _enviando = false;
  bool _subiendoArchivo = false;
  bool _consultandoAdjuntos = false;
  List<AdjuntoAyuda> _adjuntosChat = const [];
  bool _cambiandoSolucion = false;
  bool _sincronizando = false;
  Timer? _timerEscritura;
  DateTime? _ultimaEdicion;
  String _textoAnterior = '';
  bool _escrituraDisponible = true;
  bool _consultandoEscritura = false;
  bool _escrituraEnviada = false;
  bool _interlocutorEscribe = false;
  bool _permiteEscribir = false;
  String? _ultimaLectura;
  bool _registrandoLectura = false;
  DateTime? _propuestaRespondida;
  bool? _respuesta;

  Future<DetalleReporteAyuda> _consultar() =>
      widget.repositorio.detalle(widget.id);

  bool get _aplicacionVisible =>
      switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };

  Future<void> _registrarLecturaVisible(DetalleReporteAyuda detalle) async {
    final fase = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        _registrandoLectura ||
        ModalRoute.of(context)?.isCurrent != true ||
        !_scroll.hasClients ||
        (fase != null && fase != AppLifecycleState.resumed)) {
      return;
    }
    final ultimoAviso = detalle.reporte.ultimoAvisoAyudaId;
    final id =
        ultimoAviso ??
        detalle.mensajes.reversed
            .where(
              (mensaje) =>
                  !mensaje.propio && !mensaje.automatico && mensaje.id != null,
            )
            .firstOrNull
            ?.id;
    if (id == null ||
        id == _ultimaLectura ||
        detalle.reporte.mensajesSinLeer == 0) {
      return;
    }
    if (ultimoAviso == null ? _scroll.offset > 80 : !_avisoEnPantalla()) {
      return;
    }
    _registrandoLectura = true;
    try {
      final repo = widget.repositorio;
      if (detalle.reporte.mensajesSinLeer != null &&
          repo is LecturaConversacionAyuda) {
        await (repo as LecturaConversacionAyuda).registrarLectura(
          widget.id,
          id,
        );
      } else if (!widget.soporte) {
        await registrarLecturaChat(widget.id, detalle.mensajes);
      }
      _ultimaLectura = id;
    } catch (_) {
      // El siguiente refresco reconcilia la lectura con el servidor.
    } finally {
      _registrandoLectura = false;
    }
  }

  bool _avisoEnPantalla() {
    final aviso = _avisoActual.currentContext?.findRenderObject();
    if (aviso is! RenderBox || !aviso.hasSize || !aviso.attached) return false;
    final Object? vista = RenderAbstractViewport.maybeOf(aviso);
    if (vista is! RenderBox || !vista.hasSize) return false;
    final posicion = aviso.localToGlobal(Offset.zero, ancestor: vista);
    return (posicion & aviso.size).overlaps(Offset.zero & vista.size);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_cargarAdjuntos());
    SincronizacionAyuda.instance.addListener(_actualizar);
    if (widget.repositorio is LecturaConversacionAyuda) {
      _entrada.addListener(_escucharEscritura);
      _timerEscritura = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _sincronizarEscritura(),
      );
    }
  }

  void _escucharEscritura() {
    final texto = _entrada.text;
    if (texto == _textoAnterior) return;
    _textoAnterior = texto;
    _ultimaEdicion = texto.trim().isEmpty ? null : DateTime.now();
    if (_ultimaEdicion == null || !_escrituraEnviada) {
      unawaited(_sincronizarEscritura());
    }
  }

  Future<void> _sincronizarEscritura() async {
    final repo = widget.repositorio;
    if (!_escrituraDisponible ||
        _consultandoEscritura ||
        !mounted ||
        repo is! LecturaConversacionAyuda) {
      return;
    }
    final visible =
        ModalRoute.of(context)?.isCurrent == true && _aplicacionVisible;
    if ((!visible || !_permiteEscribir) && !_escrituraEnviada) return;
    final edicion = _ultimaEdicion;
    final escribe =
        visible &&
        _permiteEscribir &&
        !_enviando &&
        edicion != null &&
        DateTime.now().difference(edicion) < const Duration(seconds: 4);
    _consultandoEscritura = true;
    try {
      final activo = await (repo as LecturaConversacionAyuda).estadoEscritura(
        widget.id,
        escribiendo: escribe
            ? true
            : _escrituraEnviada
            ? false
            : null,
      );
      _escrituraEnviada = escribe;
      if (mounted && activo != _interlocutorEscribe) {
        setState(() => _interlocutorEscribe = activo);
      }
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202') _escrituraDisponible = false;
      if (mounted && _interlocutorEscribe) {
        setState(() => _interlocutorEscribe = false);
      }
    } catch (_) {
      if (mounted && _interlocutorEscribe) {
        setState(() => _interlocutorEscribe = false);
      }
    } finally {
      _consultandoEscritura = false;
    }
  }

  Future<void> _actualizar() async {
    if (!mounted ||
        _sincronizando ||
        _enviando ||
        _cambiandoSolucion ||
        _cargando ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final consulta = _futuro;
    _sincronizando = true;
    try {
      final actual = await _consultar();
      if (mounted &&
          !_enviando &&
          !_cambiandoSolucion &&
          !_cargando &&
          identical(consulta, _futuro)) {
        setState(() {
          _futuro = Future.value(actual);
        });
        await _cargarAdjuntos();
      }
    } catch (_) {
      // La vista mantiene los últimos datos confirmados para lectura.
    } finally {
      _sincronizando = false;
    }
  }

  bool _solicitarRespuesta = false;
  ({String contenido, bool solicita, String id})? _pendiente;

  @override
  void dispose() {
    SincronizacionAyuda.instance.removeListener(_actualizar);
    _timerEscritura?.cancel();
    final repo = widget.repositorio;
    if (_escrituraEnviada && repo is LecturaConversacionAyuda) {
      unawaited(
        (repo as LecturaConversacionAyuda)
            .estadoEscritura(widget.id, escribiendo: false)
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
    _entrada.dispose();
    _foco.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _refrescar() => setState(() {
    _anteriores.clear();
    _pagino = false;
    _cursor = null;
    _futuro = _consultar();
  });

  Future<void> _cargarAnteriores(DatosRpc cursor) async {
    if (_cargando) return;
    setState(() => _cargando = true);
    final consulta = _futuro;
    try {
      final pagina = await widget.repositorio.detalle(
        widget.id,
        cursor: cursor,
      );
      if (!mounted || consulta != _futuro) return;
      setState(() {
        _anteriores.insertAll(0, pagina.mensajes);
        _cursor = pagina.mensajesAnteriores;
        _pagino = true;
      });
    } catch (_) {
      if (mounted) {
        _error(
          textoAyuda(
            'No se cargó el historial.',
            'History could not be loaded.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  void _error(String mensaje) => showAppStatusSnackBar(
    context,
    type: AppStatusType.error,
    message: mensaje,
  );

  Future<void> _enviar(bool solicita) async {
    final contenido = _entrada.text.trim();
    if (_enviando || contenido.isEmpty || contenido.length > 5000) return;
    if (_pendiente?.contenido != contenido ||
        _pendiente?.solicita != solicita) {
      _pendiente = (
        contenido: contenido,
        solicita: solicita,
        id: idOperacionAdministrativa(),
      );
    }
    setState(() => _enviando = true);
    unawaited(_sincronizarEscritura());
    try {
      await widget.repositorio.enviarMensaje(
        widget.id,
        contenido,
        _pendiente!.id,
        solicitaRespuesta: solicita,
      );
      if (!mounted) return;
      _entrada.clear();
      _pendiente = null;
      _solicitarRespuesta = false;
      _refrescar();
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (error) {
      if (!mounted) return;
      _error(
        error is PostgrestException && error.code == 'PT429'
            ? textoAyuda(
                'Alcanzaste el límite temporal. Espera un minuto antes de intentarlo nuevamente.',
                'You reached the rate limit. Wait one minute and try again.',
              )
            : textoAyuda(
                'No se confirmó el envío. Actualiza la conversación y vuelve a intentarlo.',
                'Delivery could not be confirmed. Refresh the conversation and try again.',
              ),
      );
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  Future<void> _mostrarArchivos(bool puedeAdjuntar) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: ArchivosReporteAyuda(
          id: widget.id,
          adjuntos: widget.adjuntos!,
          puedeAdjuntar: puedeAdjuntar,
        ),
      ),
    );
    if (mounted) await _cargarAdjuntos();
  }

  Future<void> _cargarAdjuntos() async {
    final adjuntos = widget.adjuntos;
    if (adjuntos == null || _consultandoAdjuntos) return;
    _consultandoAdjuntos = true;
    try {
      final archivos = await adjuntos.listar(widget.id);
      if (mounted && !mismosAdjuntosAyuda(archivos, _adjuntosChat)) {
        setState(() => _adjuntosChat = archivos);
      }
    } catch (_) {
      // El visor de archivos permite consultar el error y volver a intentar.
    } finally {
      _consultandoAdjuntos = false;
    }
  }

  Widget _opcionConversacion(
    IconData icono,
    String titulo, {
    bool activa = false,
  }) => Row(
    children: [
      Icon(
        icono,
        size: 20,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: 12),
      Flexible(child: Text(titulo)),
      if (activa) ...[
        const SizedBox(width: 10),
        const Icon(Icons.check, size: 18),
      ],
    ],
  );

  Widget _avisoSolicitudRespuesta() {
    final colores = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
      decoration: BoxDecoration(
        color: colores.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            Icons.mark_chat_unread_outlined,
            size: 20,
            color: colores.onSecondaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                textoAyuda(
                  'El próximo mensaje solicitará una respuesta.',
                  'The next message will request a reply.',
                ),
                style: TextStyle(color: colores.onSecondaryContainer),
              ),
            ),
          ),
          TextButton(
            onPressed: _enviando
                ? null
                : () => setState(() => _solicitarRespuesta = false),
            child: Text(textoAyuda('Cancelar', 'Cancel')),
          ),
        ],
      ),
    );
  }

  Future<void> _abrirArchivo(AdjuntoAyuda archivo) async {
    try {
      final bytes = await widget.adjuntos!.descargar(widget.id, archivo);
      if (mounted) {
        await mostrarArchivoAyuda(
          context,
          nombre: archivo.nombre,
          bytes: bytes,
          esPdf: archivo.ext == 'pdf',
          descargar: true,
        );
      }
    } catch (_) {
      if (mounted) {
        _error(textoAyuda('Archivo no disponible', 'File unavailable'));
      }
    }
  }

  Widget _tarjetaArchivo(AdjuntoAyuda archivo) => AppSurfaceCard(
    child: ListTile(
      dense: true,
      leading: Icon(
        archivo.ext == 'pdf'
            ? Icons.picture_as_pdf_outlined
            : Icons.image_outlined,
      ),
      title: Text(archivo.nombre),
      trailing: const Icon(Icons.visibility_outlined),
      onTap: () => _abrirArchivo(archivo),
    ),
  );

  Future<void> _adjuntar() async {
    if (_subiendoArchivo) return;
    setState(() => _subiendoArchivo = true);
    try {
      final archivo = await elegirAdjuntoAyuda();
      if (archivo == null || !mounted) return;
      await widget.adjuntos!.subir(widget.id, archivo.datos, archivo.mime);
      if (!mounted) return;
      unawaited(_cargarAdjuntos());
      showAppStatusSnackBar(
        context,
        message: textoAyuda('Archivo adjuntado', 'File attached'),
        type: AppStatusType.success,
      );
    } catch (_) {
      if (mounted) {
        _error(
          textoAyuda(
            'No se pudo adjuntar el archivo.',
            'The file could not be attached.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _subiendoArchivo = false);
    }
  }

  Future<void> _operarSolucion(Future<void> Function() llamada) async {
    if (_cambiandoSolucion || !mounted) return;
    setState(() => _cambiandoSolucion = true);
    try {
      await llamada();
    } catch (_) {
      if (mounted) {
        _error(
          textoAyuda(
            'No se confirmó la operación. Revisa la conversación.',
            'The action was not confirmed. Check the conversation.',
          ),
        );
      }
    } finally {
      if (mounted) {
        _refrescar();
        setState(() => _cambiandoSolucion = false);
      }
    }
  }

  Future<void> _comunicarSolucion(ReporteAyuda reporte) async {
    final datos = await formularioAyuda(
      context,
      titulo: textoAyuda('Comunicar solución', 'Share resolution'),
      descripcion:
          '${reporte.numeroVisible ?? reporte.titulo}\n${textoAyuda('El estudiante podrá confirmar si funcionó. El reporte seguirá abierto hasta el cierre administrativo.', 'The student can confirm whether it worked. The report will stay open until support closes it.')}',
      confirmar: textoAyuda(
        'Enviar propuesta de solución',
        'Send proposed resolution',
      ),
      adaptable: true,
      campos: [
        CampoAyuda(
          textoAyuda('Solución', 'Resolution'),
          minimo: 5,
          maximo: 5000,
          lineas: 4,
        ),
      ],
    );
    if (datos == null || !mounted) return;
    await _operarSolucion(
      () => widget.repositorio.cambiarEstado(
        widget.id,
        'resolver',
        detalle: datos.single,
      ),
    );
    if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
  }

  void _responder(DateTime propuesta, bool confirmar) {
    final repositorio = widget.repositorio;
    if (repositorio is! RepositorioPropuestaAyuda) return;
    unawaited(
      _operarSolucion(() async {
        await (repositorio as RepositorioPropuestaAyuda).responderPropuesta(
          widget.id,
          propuesta,
          confirmar,
        );
        _propuestaRespondida = propuesta;
        _respuesta = confirmar;
      }),
    );
  }

  List<DatosRpc> _propuestas(DetalleReporteAyuda detalle) {
    final datos = detalle.datos;
    final version = datos['resuelto_en'];
    final propuestas = filasRpc(datos['propuestas_chat'] ?? const []).toList();
    final vigente = DateTime.tryParse('$version');
    if (vigente == null || detalle.reporte.estado != EstadoReporte.resuelto) {
      return propuestas;
    }
    final coincide = propuestas.indexWhere(
      (fila) =>
          DateTime.tryParse('${fila['fecha']}')?.isAtSameMomentAs(vigente) ==
          true,
    );
    if (coincide == -1) {
      propuestas.add({
        'fecha': version,
        'contenido': datos['solucion_propuesta'],
        'estado': detalle.reporte.confirmacionSolucion
            ? 'confirmada'
            : 'pendiente',
      });
    } else if (propuestas[coincide]['contenido'] == null) {
      propuestas[coincide] = {
        ...propuestas[coincide],
        'contenido': datos['solucion_propuesta'],
      };
    }
    return propuestas;
  }

  Widget _tarjetaSolucion(DatosRpc fila, DetalleReporteAyuda detalle) {
    final version = DateTime.tryParse('${fila['fecha']}');
    final propuesta = fila['contenido'] as String?;
    final respondida =
        version != null &&
        _propuestaRespondida?.isAtSameMomentAs(version) == true;
    final estado = respondida
        ? (_respuesta == true ? 'confirmada' : 'rechazada')
        : fila['estado'];
    final puedeResponder =
        !widget.soporte &&
        estado == 'pendiente' &&
        version != null &&
        detalle.reporte.estado == EstadoReporte.resuelto &&
        DateTime.tryParse('${detalle.datos['resuelto_en']}')
                ?.isAtSameMomentAs(version) ==
            true &&
        widget.repositorio is RepositorioPropuestaAyuda;
    final etiqueta = switch (estado) {
      'pendiente' => textoAyuda(
        'Pendiente de confirmación',
        'Awaiting confirmation',
      ),
      'confirmada' when detalle.reporte.estado == EstadoReporte.resuelto =>
        etiquetaEstadoReporte(EstadoReporte.resuelto, confirmado: true),
      'confirmada' => textoAyuda('Confirmada', 'Confirmed'),
      'rechazada' => textoAyuda('Rechazada', 'Rejected'),
      'sustituida' => textoAyuda('Sustituida', 'Superseded'),
      _ => textoAyuda('Invalidada', 'Invalidated'),
    };
    return AppSurfaceCard(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.task_alt_outlined),
              title: Text(
                textoAyuda('Propuesta de solución', 'Proposed resolution'),
              ),
              subtitle: Text(
                [
                  textoAyuda('Enviada por Soporte', 'Sent by Support'),
                  if (version != null) fechaAyuda(context, version),
                ].join(' · '),
              ),
            ),
            const SizedBox(height: 5),
            Text(etiqueta, style: Theme.of(context).textTheme.labelLarge),
            if (propuesta != null) ...[
              const SizedBox(height: 8),
              SelectableText(propuesta),
            ] else
              Text(
                textoAyuda(
                  'El texto de esta propuesta no está disponible en el historial.',
                  'The text of this proposal is unavailable in the history.',
                ),
              ),
            if (puedeResponder) ...[
              const SizedBox(height: 8),
              Text(
                textoAyuda(
                  '¿La solución resolvió tu problema?',
                  'Did this resolve your issue?',
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton(
                    onPressed: _cambiandoSolucion
                        ? null
                        : () => _responder(version, true),
                    child: Text(textoAyuda('Sí, funcionó', 'Yes, it worked')),
                  ),
                  OutlinedButton(
                    onPressed: _cambiandoSolucion
                        ? null
                        : () => _responder(version, false),
                    child: Text(
                      textoAyuda(
                        'No, sigo teniendo el problema',
                        'No, I still have the issue',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _burbuja(BuildContext context, MensajeAyuda mensaje) {
    final tema = Theme.of(context);
    final colores = tema.colorScheme;
    final colorTexto = mensaje.automatico
        ? colores.onSurfaceVariant
        : mensaje.propio
        ? Colors.white
        : colores.onSurface;
    final hora = mensaje.fecha == null
        ? null
        : TimeFormatService.instance.formatInstant(context, mensaje.fecha!);
    if (mensaje.automatico) {
      final contenido = mensaje.contenido.replaceFirst(
        ' Confirma el resultado desde el detalle.',
        '',
      );
      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: colores.surfaceContainer,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.history_rounded,
                size: 14,
                color: colores.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  [contenido, ?hora].join(' · '),
                  textAlign: TextAlign.center,
                  style: tema.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Align(
      alignment: mensaje.automatico
          ? Alignment.center
          : mensaje.propio
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: mensaje.automatico ? 0.9 : 0.85,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          decoration: mensaje.propio
              ? appChatOwnBubbleDecoration
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: colores.outlineVariant),
                  color: mensaje.automatico
                      ? colores.surfaceContainer
                      : colores.surface,
                ),
          child: Column(
            crossAxisAlignment: mensaje.automatico
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              if (!mensaje.propio && !mensaje.automatico) ...[
                Text(
                  mensaje.autor,
                  style: tema.textTheme.labelLarge?.copyWith(
                    color: colores.primary,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              if (mensaje.automatico)
                Icon(
                  Icons.history_rounded,
                  size: 15,
                  color: colores.onSurfaceVariant,
                ),
              SelectableText(
                mensaje.contenido,
                style: TextStyle(
                  color: colorTexto,
                  fontSize: mensaje.automatico ? 12 : 14,
                ),
                textAlign: mensaje.automatico
                    ? TextAlign.center
                    : TextAlign.start,
              ),
              if (hora != null)
                Align(
                  alignment: mensaje.automatico
                      ? Alignment.center
                      : Alignment.centerRight,
                  child: Text(
                    hora,
                    style: tema.textTheme.labelSmall?.copyWith(
                      color: mensaje.propio
                          ? Colors.white70
                          : colores.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<DetalleReporteAyuda>(
    future: _futuro,
    builder: (context, snapshot) {
      final detalle = snapshot.data;
      final reporte = detalle?.reporte;
      final estado = reporte?.estado;
      final puedeEscribir =
          estado != null &&
          estado != EstadoReporte.cerrado &&
          (!widget.soporte || estado != EstadoReporte.abierto);
      final datosActuales = !snapshot.hasError;
      _permiteEscribir = puedeEscribir && datosActuales;
      final puedeAdjuntar =
          datosActuales && puedeEscribir && estado != EstadoReporte.resuelto;
      final recientes =
          detalle?.mensajes.map((m) => m.id).whereType<String>().toSet() ?? {};

      final mensajes = [
        ..._anteriores.where((m) => !recientes.contains(m.id)),
        ...?detalle?.mensajes,
      ].reversed.toList(growable: false);
      if (detalle != null && datosActuales) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_registrarLecturaVisible(detalle));
        });
      }
      final cursor = _pagino ? _cursor : detalle?.mensajesAnteriores;
      final archivos = widget.adjuntos;
      final propuestas = detalle == null
          ? const <DatosRpc>[]
          : _propuestas(detalle);
      final idsPropuestas = propuestas
          .map((fila) => fila['mensaje_id'])
          .whereType<String>()
          .toSet();
      final primeraFecha = mensajes.lastOrNull?.fecha;
      final elementos =
          <({String? id, DateTime? fecha, Widget Function() construir})>[
            for (final mensaje in mensajes)
              if (!idsPropuestas.contains(mensaje.id))
                (
                  id: mensaje.id,
                  fecha: mensaje.fecha,
                  construir: () => _burbuja(context, mensaje),
                ),
            for (final archivo in _adjuntosChat)
              if (archivo.fecha case final fecha?)
                if (cursor == null ||
                    primeraFecha == null ||
                    !fecha.isBefore(primeraFecha))
                  (
                    id: null,
                    fecha: fecha,
                    construir: () => _tarjetaArchivo(archivo),
                  ),
            if (detalle != null)
              for (final propuesta in propuestas)
                if (DateTime.tryParse('${propuesta['fecha']}')
                    case final fecha?)
                  if (propuesta['estado'] == 'pendiente' ||
                      cursor == null ||
                      primeraFecha == null ||
                      !fecha.isBefore(primeraFecha))
                    (
                      id: propuesta['mensaje_id'] as String?,
                      fecha: fecha,
                      construir: () => _tarjetaSolucion(propuesta, detalle),
                    ),
          ]..sort((a, b) {
            return (b.fecha?.microsecondsSinceEpoch ?? 0).compareTo(
              a.fecha?.microsecondsSinceEpoch ?? 0,
            );
          });
      final puedeGestionar =
          widget.soporte &&
          datosActuales &&
          (estado == EstadoReporte.enRevision ||
              estado == EstadoReporte.esperandoRespuesta);
      final solicitaRespuesta = puedeGestionar && _solicitarRespuesta;
      return Scaffold(
        appBar: AppTransparentAppBar(
          title: [
            textoAyuda('Conversación', 'Conversation'),
            ?reporte?.numeroVisible,
          ].join(' '),
          subtitle: reporte == null
              ? null
              : etiquetaEstadoReporte(
                  reporte.estado,
                  confirmado: reporte.confirmacionSolucion,
                ),
          avatar: reporte == null
              ? null
              : CircleAvatar(
                  radius: 15,
                  child: Icon(
                    widget.soporte ? Icons.person_outline : Icons.support_agent,
                    size: 17,
                  ),
                ),
          actions: [
            PopupMenuButton<String>(
              position: PopupMenuPosition.under,
              offset: const Offset(0, 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              color: Theme.of(context).colorScheme.surfaceContainer,
              tooltip: textoAyuda(
                'Opciones de conversación',
                'Conversation options',
              ),
              onSelected: (opcion) {
                switch (opcion) {
                  case 'archivos':
                    _mostrarArchivos(puedeAdjuntar);
                  case 'solucion':
                    if (reporte != null) unawaited(_comunicarSolucion(reporte));
                  case 'respuesta':
                    setState(() => _solicitarRespuesta = !solicitaRespuesta);
                    _foco.requestFocus();
                  case 'actualizar':
                    _refrescar();
                }
              },
              itemBuilder: (context) => [
                if (archivos != null && detalle != null)
                  PopupMenuItem(
                    value: 'archivos',
                    child: _opcionConversacion(
                      Icons.folder_open_outlined,
                      textoAyuda(
                        'Archivos de la conversación',
                        'Conversation files',
                      ),
                    ),
                  ),
                if (puedeGestionar) ...[
                  PopupMenuItem(
                    value: 'solucion',
                    enabled: !_enviando && !_cambiandoSolucion,
                    child: _opcionConversacion(
                      Icons.task_alt_outlined,
                      textoAyuda('Comunicar solución', 'Share resolution'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'respuesta',
                    enabled: !_enviando,
                    child: _opcionConversacion(
                      Icons.mark_chat_unread_outlined,
                      textoAyuda('Solicitar respuesta', 'Request a reply'),
                      activa: solicitaRespuesta,
                    ),
                  ),
                ],
                PopupMenuItem(
                  value: 'actualizar',
                  enabled: !_enviando,
                  child: _opcionConversacion(
                    Icons.refresh_rounded,
                    textoAyuda('Actualizar', 'Refresh'),
                  ),
                ),
              ],
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                children: [
                  if (snapshot.connectionState != ConnectionState.done &&
                      detalle == null)
                    const LinearProgressIndicator(),
                  Expanded(
                    child: snapshot.hasError
                        ? Center(
                            child: TextButton(
                              onPressed: _refrescar,
                              child: Text(
                                textoAyuda('Reintentar carga', 'Retry loading'),
                              ),
                            ),
                          )
                        : elementos.isEmpty && cursor == null
                        ? Center(
                            child: Text(
                              textoAyuda(
                                'Todavía no hay mensajes.',
                                'There are no messages yet.',
                              ),
                            ),
                          )
                        : NotificationListener<ScrollUpdateNotification>(
                            onNotification: (_) {
                              if (detalle?.reporte.ultimoAvisoAyudaId != null) {
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  unawaited(_registrarLecturaVisible(detalle!));
                                });
                              }
                              return false;
                            },
                            child: ListView.separated(
                              reverse: true,
                              controller: _scroll,
                              padding: const EdgeInsets.all(16),
                              itemCount:
                                  elementos.length + (cursor == null ? 0 : 1),
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (context, indice) {
                                if (indice == elementos.length) {
                                  return TextButton(
                                    onPressed: _cargando
                                        ? null
                                        : () => _cargarAnteriores(cursor!),
                                    child: Text(
                                      textoAyuda(
                                        'Mensajes anteriores',
                                        'Older messages',
                                      ),
                                    ),
                                  );
                                }
                                final elemento = elementos[indice];
                                final fecha = elemento.fecha?.toLocal();
                                final anterior = elementos
                                    .elementAtOrNull(indice + 1)
                                    ?.fecha
                                    ?.toLocal();
                                final separador =
                                    fecha != null &&
                                    !DateUtils.isSameDay(fecha, anterior);
                                return Column(
                                  children: [
                                    if (separador)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 10,
                                        ),
                                        child: Text(
                                          MaterialLocalizations.of(context)
                                              .formatMediumDate(fecha),
                                        ),
                                      ),
                                    if (elemento.id != null &&
                                        elemento.id ==
                                            detalle?.reporte.ultimoAvisoAyudaId)
                                      KeyedSubtree(
                                        key: _avisoActual,
                                        child: elemento.construir(),
                                      )
                                    else
                                      elemento.construir(),
                                  ],
                                );
                              },
                            ),
                          ),
                  ),
                  if (_permiteEscribir && _interlocutorEscribe)
                    _AvisoEscritura(soporte: widget.soporte),
                  if (solicitaRespuesta) _avisoSolicitudRespuesta(),
                  if (puedeEscribir && datosActuales)
                    AppChatComposer(
                      controller: _entrada,
                      focusNode: _foco,
                      placeholder: solicitaRespuesta
                          ? textoAyuda(
                              'Escribe qué necesitas que responda…',
                              'Write what you need them to answer…',
                            )
                          : textoAyuda(
                              'Escribe un mensaje…',
                              'Write a message…',
                            ),
                      sendLabel: textoAyuda('Enviar mensaje', 'Send message'),
                      onSend: () => _enviar(solicitaRespuesta),
                      enabled: !_enviando,
                      maxLength: 5000,
                      attachment: puedeAdjuntar && archivos != null
                          ? IconButton(
                              tooltip: textoAyuda('Adjuntar', 'Attach'),
                              icon: const Icon(Icons.attach_file),
                              onPressed: _subiendoArchivo ? null : _adjuntar,
                            )
                          : null,
                    )
                  else if (estado == EstadoReporte.cerrado)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: AppSurfaceCard(
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.lock_outline),
                          title: Text(
                            textoAyuda(
                              'Conversación cerrada · Solo lectura',
                              'Closed conversation · Read-only',
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _AvisoEscritura extends StatefulWidget {
  const _AvisoEscritura({required this.soporte});

  final bool soporte;

  @override
  State<_AvisoEscritura> createState() => _AvisoEscrituraState();
}

class _AvisoEscrituraState extends State<_AvisoEscritura>
    with SingleTickerProviderStateMixin {
  late final _animacion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _animacion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final etiqueta = widget.soporte
        ? textoAyuda('Estudiante está escribiendo', 'Student is typing')
        : textoAyuda('Soporte está escribiendo', 'Support is typing');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Row(
        children: [
          Flexible(child: Text(etiqueta, style: tema.textTheme.bodySmall)),
          const SizedBox(width: 5),
          AnimatedBuilder(
            animation: _animacion,
            builder: (_, _) => Row(
              children: [
                for (var punto = 0; punto < 3; punto++)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Icon(
                      Icons.circle,
                      size: 4,
                      color: tema.colorScheme.primary.withValues(
                        alpha: (_animacion.value * 3).floor() == punto
                            ? 1
                            : .42,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
