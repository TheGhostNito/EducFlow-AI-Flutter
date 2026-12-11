import 'package:flutter/material.dart';

import '../ayuda/formulario_ayuda.dart';

Future<DateTimeRange?> seleccionarPeriodoAuditoria(
  BuildContext context, {
  required DateTime primeraFecha,
  required DateTime ultimaFecha,
  DateTimeRange? actual,
}) {
  DateTime limitar(DateTime fecha) {
    if (fecha.isBefore(primeraFecha)) return primeraFecha;
    if (fecha.isAfter(ultimaFecha)) return ultimaFecha;
    return fecha;
  }

  final fin = limitar(actual?.end ?? ultimaFecha);
  final semana = DateTime(fin.year, fin.month, fin.day - 6);
  final inicio = limitar(actual?.start ?? semana);
  return showDialog<DateTimeRange>(
    context: context,
    builder: (_) => _SelectorPeriodoAuditoria(
      primeraFecha: primeraFecha,
      ultimaFecha: ultimaFecha,
      inicio: inicio,
      fin: fin,
    ),
  );
}

class _SelectorPeriodoAuditoria extends StatefulWidget {
  const _SelectorPeriodoAuditoria({
    required this.primeraFecha,
    required this.ultimaFecha,
    required this.inicio,
    required this.fin,
  });

  final DateTime primeraFecha;
  final DateTime ultimaFecha;
  final DateTime inicio;
  final DateTime fin;

  @override
  State<_SelectorPeriodoAuditoria> createState() =>
      _SelectorPeriodoAuditoriaState();
}

class _SelectorPeriodoAuditoriaState extends State<_SelectorPeriodoAuditoria> {
  late DateTime _inicio = widget.inicio;
  late DateTime _fin = widget.fin;
  bool _editandoInicio = true;

  void _seleccionar(DateTime fecha) {
    setState(() {
      if (_editandoInicio) {
        _inicio = fecha;
        if (_fin.isBefore(fecha)) _fin = fecha;
      } else {
        _fin = fecha;
        if (_inicio.isAfter(fecha)) _inicio = fecha;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final local = MaterialLocalizations.of(context);
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      contentPadding: const EdgeInsets.fromLTRB(10, 12, 10, 0),
      scrollable: true,
      title: Text(textoAyuda('Período de auditoría', 'Audit date range')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  label: Text(
                    '${textoAyuda('Desde', 'From')} ${local.formatCompactDate(_inicio)}',
                  ),
                  selected: _editandoInicio,
                  onSelected: (_) => setState(() => _editandoInicio = true),
                ),
                ChoiceChip(
                  label: Text(
                    '${textoAyuda('Hasta', 'To')} ${local.formatCompactDate(_fin)}',
                  ),
                  selected: !_editandoInicio,
                  onSelected: (_) => setState(() => _editandoInicio = false),
                ),
              ],
            ),
            CalendarDatePicker(
              key: ValueKey(_editandoInicio),
              initialDate: _editandoInicio ? _inicio : _fin,
              firstDate: widget.primeraFecha,
              lastDate: widget.ultimaFecha,
              onDateChanged: _seleccionar,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(textoAyuda('Cancelar', 'Cancel')),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, DateTimeRange(start: _inicio, end: _fin)),
          child: Text(textoAyuda('Aplicar período', 'Apply date range')),
        ),
      ],
    );
  }
}
