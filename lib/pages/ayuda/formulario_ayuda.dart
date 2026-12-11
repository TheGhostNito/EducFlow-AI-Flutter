import 'package:flutter/material.dart';

import '../../services/translation_service.dart';
import '../../widgets/app_search_field.dart';
import '../../widgets/app_section_heading.dart';
import '../../widgets/app_surface_card.dart';

String textoAyuda(String es, String en) =>
    TranslationService.instance.isSpanish ? es : en;

class CampoAyuda {
  const CampoAyuda(
    this.titulo, {
    this.minimo = 1,
    this.maximo = 2000,
    this.lineas = 1,
    this.opciones,
    this.sugerencias,
    this.inicial,
    this.iconos,
  });

  final String titulo;
  final int minimo;
  final int maximo;
  final int lineas;
  final Map<String, String>? opciones;
  final List<String>? sugerencias;
  final String? inicial;
  final Map<String, IconData>? iconos;
}

Future<List<String>?> formularioAyuda(
  BuildContext context, {
  required String titulo,
  required List<CampoAyuda> campos,
  String? confirmar,
  Widget? contenidoAdicional,
  String? descripcion,
  bool adaptable = true,
}) {
  final formulario = _FormularioAyuda(
    titulo: titulo,
    campos: campos,
    confirmar: confirmar,
    contenidoAdicional: contenidoAdicional,
    descripcion: descripcion,
    adaptable: adaptable,
  );
  if (adaptable && MediaQuery.sizeOf(context).width < 640) {
    return showModalBottomSheet<List<String>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(top: false, child: formulario),
      ),
    );
  }
  return showDialog<List<String>>(
    context: context,
    builder: (_) => adaptable
        ? Dialog(
            backgroundColor: Colors.transparent,
            child: SizedBox(
              width: 500,
              child: AppSurfaceCard(child: formulario),
            ),
          )
        : formulario,
  );
}

Future<T?> seleccionarOpcionAyuda<T extends Object>(
  BuildContext context, {
  required String titulo,
  required Map<T, String> opciones,
  T? actual,
  Map<T, IconData>? iconos,
}) {
  Widget lista(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.all(16),
    children: [
      AppSectionHeading(title: titulo),
      const SizedBox(height: 8),
      for (final opcion in opciones.entries)
        ListTile(
          leading: iconos?[opcion.key] == null
              ? null
              : Icon(iconos![opcion.key]),
          title: Text(opcion.value),
          selected: opcion.key == actual,
          trailing: opcion.key == actual
              ? const Icon(Icons.check_rounded)
              : null,
          onTap: () => Navigator.pop(context, opcion.key),
        ),
    ],
  );
  if (MediaQuery.sizeOf(context).width >= 640) {
    return showDialog<T>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 540),
          child: lista(context),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => SafeArea(top: false, child: lista(context)),
  );
}

class _FormularioAyuda extends StatefulWidget {
  const _FormularioAyuda({
    required this.titulo,
    required this.campos,
    this.confirmar,
    this.contenidoAdicional,
    this.descripcion,
    required this.adaptable,
  });
  final String titulo;
  final List<CampoAyuda> campos;
  final String? confirmar;
  final Widget? contenidoAdicional;
  final String? descripcion;
  final bool adaptable;

  @override
  State<_FormularioAyuda> createState() => _FormularioAyudaState();
}

class _FormularioAyudaState extends State<_FormularioAyuda> {
  final _form = GlobalKey<FormState>();
  late final _entradas = widget.campos
      .map((campo) => TextEditingController(text: campo.inicial))
      .toList();

  bool get _completo => widget.campos.indexed.every((entrada) {
    final (indice, campo) = entrada;
    return _entradas[indice].text.trim().length >= campo.minimo;
  });

  @override
  void dispose() {
    for (final entrada in _entradas) {
      entrada.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final campos = Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (indice, campo) in widget.campos.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: campo.opciones == null
                  ? TextFormField(
                      controller: _entradas[indice],
                      onChanged: (_) => setState(() {}),
                      decoration: appFilledFieldDecoration(context).copyWith(
                        labelText: campo.titulo,
                        helperText: campo.minimo == 0
                            ? textoAyuda('Opcional', 'Optional')
                            : null,
                        suffixIcon: campo.sugerencias == null
                            ? null
                            : PopupMenuButton<String>(
                                tooltip: textoAyuda(
                                  'Motivos sugeridos',
                                  'Suggested reasons',
                                ),
                                onSelected: (valor) => setState(
                                  () => _entradas[indice].text = valor,
                                ),
                                itemBuilder: (_) => [
                                  for (final valor in campo.sugerencias!)
                                    PopupMenuItem(
                                      value: valor,
                                      child: Text(valor),
                                    ),
                                ],
                              ),
                      ),
                      maxLength: campo.maximo,
                      minLines: campo.lineas,
                      maxLines: campo.lineas + 1,
                      validator: (valor) =>
                          (valor?.trim().length ?? 0) < campo.minimo
                          ? textoAyuda(
                              'Mínimo ${campo.minimo} caracteres',
                              'At least ${campo.minimo} characters',
                            )
                          : null,
                    )
                  : FormField<String>(
                      initialValue: campo.inicial,
                      validator: (valor) => valor == null
                          ? textoAyuda(
                              'Selecciona una opción',
                              'Select an option',
                            )
                          : null,
                      builder: (campoForm) => InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () async {
                          final eleccion = await seleccionarOpcionAyuda(
                            context,
                            titulo: campo.titulo,
                            opciones: campo.opciones!,
                            actual: campoForm.value,
                            iconos: campo.iconos,
                          );
                          if (eleccion != null && campoForm.mounted) {
                            campoForm.didChange(eleccion);
                            setState(() => _entradas[indice].text = eleccion);
                          }
                        },
                        child: InputDecorator(
                          decoration: appFilledFieldDecoration(context)
                              .copyWith(
                                labelText: campo.titulo,
                                errorText: campoForm.errorText,
                                suffixIcon: const Icon(
                                  Icons.expand_more_rounded,
                                ),
                              ),
                          isEmpty: campoForm.value == null,
                          child: Text(campo.opciones![campoForm.value] ?? ''),
                        ),
                      ),
                    ),
            ),
          ?widget.contenidoAdicional,
        ],
      ),
    );
    final acciones = [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(textoAyuda('Cancelar', 'Cancel')),
      ),
      FilledButton(
        onPressed: !_completo
            ? null
            : () {
                if (_form.currentState!.validate()) {
                  Navigator.pop(
                    context,
                    _entradas.map((control) => control.text.trim()).toList(),
                  );
                }
              },
        child: Text(widget.confirmar ?? textoAyuda('Confirmar', 'Confirm')),
      ),
    ];
    if (!widget.adaptable) {
      return AlertDialog(
        title: Text(widget.titulo),
        scrollable: true,
        content: SizedBox(width: 380, child: campos),
        actions: acciones,
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionHeading(title: widget.titulo, subtitle: widget.descripcion),
          const SizedBox(height: 16),
          campos,
          const SizedBox(height: 12),
          acciones.last,
          acciones.first,
        ],
      ),
    );
  }
}
