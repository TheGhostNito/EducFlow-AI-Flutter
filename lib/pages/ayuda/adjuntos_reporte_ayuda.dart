import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../services/repositorio_panel_administrativo.dart';
import '../../services/sincronizacion_ayuda.dart';
import '../../services/time_format_service.dart';
import '../../widgets/app_status_snackbar.dart';
import '../../widgets/app_surface_card.dart';
import '../../widgets/app_transparent_app_bar.dart';
import '../ocr/widgets/ocr_pdf_preview.dart';
import 'formulario_ayuda.dart';

typedef ArchivoAyudaLocal = ({String nombre, String mime, Uint8List datos});

Future<ArchivoAyudaLocal?> elegirAdjuntoAyuda() async {
  final seleccion = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: AdjuntosAyudaSupabase.mimePorExtension.keys.toList(),
    withReadStream: true,
  );
  if (seleccion == null) return null;
  final archivo = seleccion.files.single;
  final mime =
      AdjuntosAyudaSupabase.mimePorExtension[archivo.extension?.toLowerCase()];
  if (mime == null ||
      archivo.size <= 0 ||
      archivo.size > AdjuntosAyudaSupabase.maxBytes) {
    throw const FormatException();
  }
  final acumulador = BytesBuilder(copy: false);
  final bloques = archivo.readStream ?? archivo.xFile.openRead();
  await for (final bloque in bloques) {
    if (acumulador.length + bloque.length > AdjuntosAyudaSupabase.maxBytes) {
      throw const FormatException();
    }
    acumulador.add(bloque);
  }
  final datos = acumulador.takeBytes();
  if (!AdjuntosAyudaSupabase.formatoValido(datos, mime)) {
    throw const FormatException();
  }
  return (nombre: archivo.name, mime: mime, datos: datos);
}

String fechaAyuda(BuildContext context, Object? valor) {
  final instante = valor is DateTime ? valor : DateTime.tryParse('$valor');
  if (instante == null) return '';
  final fecha = instante.toLocal();
  final fechaVisible = MaterialLocalizations.of(context)
      .formatMediumDate(fecha);
  return '$fechaVisible · ${TimeFormatService.instance.formatInstant(context, instante)}';
}

Future<void> mostrarArchivoAyuda(
  BuildContext context, {
  required String nombre,
  required Uint8List bytes,
  required bool esPdf,
  bool descargar = false,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) => Scaffold(
        appBar: AppTransparentAppBar(
          title: nombre,
          actions: [
            if (descargar)
              IconButton(
                tooltip: textoAyuda('Descargar', 'Download'),
                icon: const Icon(Icons.download_outlined),
                onPressed: () async {
                  try {
                    await FilePicker.platform.saveFile(
                      fileName: nombre,
                      bytes: bytes,
                    );
                  } catch (_) {
                    if (context.mounted) {
                      showAppStatusSnackBar(
                        context,
                        type: AppStatusType.error,
                        message: textoAyuda(
                          'No se pudo guardar el archivo.',
                          'The file could not be saved.',
                        ),
                      );
                    }
                  }
                },
              ),
          ],
        ),
        body: SafeArea(
          child: esPdf
              ? LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: OcrPdfPreview(
                      bytes: bytes,
                      sourceName: nombre,
                      spanish: textoAyuda('es', 'en') == 'es',
                      height: (constraints.maxHeight - 110)
                          .clamp(180, 1400)
                          .toDouble(),
                      errorMessage: textoAyuda(
                        'No se pudo mostrar el PDF. Comprueba si el archivo está dañado o protegido.',
                        'The PDF could not be displayed. Check whether the file is damaged or protected.',
                      ),
                    ),
                  ),
                )
              : InteractiveViewer(
                  child: SizedBox.expand(
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, trace) => Center(
                        child: Text(
                          textoAyuda(
                            'Imagen no disponible',
                            'Image unavailable',
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    ),
  );
}

class SelectorAdjuntosReporte extends StatefulWidget {
  const SelectorAdjuntosReporte({super.key, required this.archivos});
  final List<ArchivoAyudaLocal> archivos;

  @override
  State<SelectorAdjuntosReporte> createState() =>
      _SelectorAdjuntosReporteState();
}

class _SelectorAdjuntosReporteState extends State<SelectorAdjuntosReporte> {
  bool _seleccionando = false;
  bool _error = false;

  Future<void> _elegir() async {
    setState(() {
      _seleccionando = true;
      _error = false;
    });
    try {
      final archivo = await elegirAdjuntoAyuda();
      if (mounted && archivo != null) widget.archivos.add(archivo);
    } catch (_) {
      _error = true;
    } finally {
      if (mounted) setState(() => _seleccionando = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final archivo in widget.archivos)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            archivo.mime == 'application/pdf'
                ? Icons.picture_as_pdf_outlined
                : Icons.image_outlined,
          ),
          onTap: () => mostrarArchivoAyuda(
            context,
            nombre: archivo.nombre,
            bytes: archivo.datos,
            esPdf: archivo.mime == 'application/pdf',
          ),
          title: Text(
            archivo.nombre,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton(
            tooltip: textoAyuda('Quitar archivo', 'Remove file'),
            icon: const Icon(Icons.close),
            onPressed: () => setState(() => widget.archivos.remove(archivo)),
          ),
        ),
      if (widget.archivos.length < 5)
        OutlinedButton.icon(
          onPressed: _seleccionando ? null : _elegir,
          icon: const Icon(Icons.attach_file),
          label: Text(
            textoAyuda(
              'Adjuntar PDF o imagen (opcional)',
              'Attach PDF or image (optional)',
            ),
          ),
        ),
      if (_error)
        Text(
          textoAyuda(
            'Usa PDF, JPG o PNG de hasta 5 MB.',
            'Use PDF, JPG or PNG up to 5 MB.',
          ),
        ),
    ],
  );
}

class ArchivosReporteAyuda extends StatefulWidget {
  const ArchivosReporteAyuda({
    super.key,
    required this.id,
    required this.adjuntos,
    this.puedeAdjuntar = false,
  });

  final String id;
  final AdjuntosAyudaSupabase adjuntos;
  final bool puedeAdjuntar;

  @override
  State<ArchivosReporteAyuda> createState() => _ArchivosReporteAyudaState();
}

class _ArchivosReporteAyudaState extends State<ArchivosReporteAyuda> {
  List<AdjuntoAyuda>? _confirmados;
  bool _errorCarga = false;
  bool _ocupado = false;
  bool _consultando = false;

  @override
  void initState() {
    super.initState();
    SincronizacionAyuda.instance.addListener(_refrescar);
    _refrescar(manual: true);
  }

  @override
  void dispose() {
    SincronizacionAyuda.instance.removeListener(_refrescar);
    super.dispose();
  }

  Future<void> _refrescar({bool manual = false}) async {
    if (_consultando ||
        (!manual &&
            (ModalRoute.of(context)?.isCurrent != true ||
                _confirmados == null))) {
      return;
    }
    _consultando = true;
    if (_errorCarga) setState(() => _errorCarga = false);
    try {
      final lista = await widget.adjuntos.listar(widget.id);
      final anterior = _confirmados;
      if (mounted &&
          (anterior == null || !mismosAdjuntosAyuda(lista, anterior))) {
        setState(() => _confirmados = lista);
      }
    } catch (_) {
      if (mounted && _confirmados == null) setState(() => _errorCarga = true);
    } finally {
      _consultando = false;
    }
  }

  Future<void> _operar(Future<void> Function() accion) async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      await accion();
    } catch (_) {
      if (mounted) {
        showAppStatusSnackBar(
          context,
          type: AppStatusType.error,
          message: textoAyuda(
            'No se pudo acceder al archivo. Usa PDF, JPG o PNG de hasta 5 MB e inténtalo nuevamente.',
            'The file could not be opened. Use a PDF, JPG or PNG up to 5 MB and try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _subir() => _operar(() async {
    final archivo = await elegirAdjuntoAyuda();
    if (archivo == null || !mounted) return;
    await widget.adjuntos.subir(widget.id, archivo.datos, archivo.mime);
    if (mounted) await _refrescar(manual: true);
  });

  Future<void> _abrir(AdjuntoAyuda archivo) => _operar(() async {
    final bytes = await widget.adjuntos.descargar(widget.id, archivo);
    if (!mounted) return;
    await mostrarArchivoAyuda(
      context,
      nombre: archivo.nombre,
      bytes: bytes,
      esPdf: archivo.ext == 'pdf',
      descargar: true,
    );
  });

  @override
  Widget build(BuildContext context) {
    if (_errorCarga) {
      return TextButton.icon(
        onPressed: () => _refrescar(manual: true),
        icon: const Icon(Icons.refresh),
        label: Text(
          textoAyuda('Volver a cargar adjuntos', 'Reload attachments'),
        ),
      );
    }
    final archivos = _confirmados;
    if (archivos == null) return const LinearProgressIndicator();
    return AppSurfaceCard(
      child: Column(
        children: [
          if (archivos.isEmpty)
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: Text(textoAyuda('Sin adjuntos', 'No attachments')),
            ),
          for (final archivo in archivos)
            ListTile(
              leading: Icon(
                archivo.ext == 'pdf'
                    ? Icons.picture_as_pdf_outlined
                    : Icons.image_outlined,
              ),
              title: Text(archivo.nombre),
              trailing: const Icon(Icons.visibility_outlined),
              onTap: _ocupado ? null : () => _abrir(archivo),
            ),
          if (widget.puedeAdjuntar && archivos.length < 5)
            TextButton.icon(
              onPressed: _ocupado ? null : _subir,
              icon: const Icon(Icons.attach_file),
              label: Text(textoAyuda('Adjuntar archivo', 'Attach file')),
            ),
        ],
      ),
    );
  }
}

bool mismosAdjuntosAyuda(
  List<AdjuntoAyuda> actuales,
  List<AdjuntoAyuda> anteriores,
) {
  if (actuales.length != anteriores.length) return false;
  for (var i = 0; i < actuales.length; i++) {
    final actual = actuales[i];
    final anterior = anteriores[i];
    if (actual.numero != anterior.numero ||
        actual.mime != anterior.mime ||
        actual.fecha != anterior.fecha) {
      return false;
    }
  }
  return true;
}
