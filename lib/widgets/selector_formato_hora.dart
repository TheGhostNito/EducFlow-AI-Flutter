import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/time_format_service.dart';
import 'app_pressable.dart';

Future<TimeFormatPreference?> mostrarSelectorFormatoHora(
  BuildContext context, {
  required bool espanol,
}) => _SelectorFormatoHora(context, espanol).abrir();

class _SelectorFormatoHora {
  const _SelectorFormatoHora(this.context, this._espanol);

  final BuildContext context;
  final bool _espanol;
  static const _primaryColor = Color(0xFF5B5FEF);

  TimeFormatService get _timeFormatService => TimeFormatService.instance;

  String _nombreFormatoHora(TimeFormatPreference preference) {
    switch (preference) {
      case TimeFormatPreference.system:
        return _espanol ? 'Según el dispositivo' : 'Device setting';

      case TimeFormatPreference.h24:
        return _espanol ? '24 horas' : '24-hour';

      case TimeFormatPreference.h12:
        return _espanol ? '12 horas (AM/PM)' : '12-hour (AM/PM)';
    }
  }

  String _ejemploFormatoHora(TimeFormatPreference preference) {
    return _timeFormatService.formatTime(
      context,
      const TimeOfDay(hour: 14, minute: 30),
      preference: preference,
    );
  }

  Future<TimeFormatPreference?> abrir() {
    HapticFeedback.selectionClick();

    return showModalBottomSheet<TimeFormatPreference>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (sheetContext) {
        final bool oscuro =
            Theme.of(sheetContext).brightness == Brightness.dark;

        final TimeFormatPreference actual = _timeFormatService.preference;

        return Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 22),
          decoration: BoxDecoration(
            color: oscuro ? const Color(0xFF18181D) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border(
              top: BorderSide(
                color: oscuro
                    ? const Color(0xFF303038)
                    : const Color(0xFFE7EAF0),
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: oscuro
                        ? const Color(0xFF4B4B53)
                        : const Color(0xFFD5D9E0),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),

              const SizedBox(height: 20),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _espanol ? 'FORMATO DE HORA' : 'TIME FORMAT',
                            style: const TextStyle(
                              color: _primaryColor,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1,
                            ),
                          ),

                          const SizedBox(height: 5),

                          Text(
                            _espanol
                                ? 'Cómo mostrar la hora'
                                : 'How time is displayed',
                            style: TextStyle(
                              color: oscuro
                                  ? const Color(0xFFF8FAFC)
                                  : const Color(0xFF111827),
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),

                          const SizedBox(height: 5),

                          Text(
                            _espanol
                                ? 'Esto solo cambia cómo ves las horas. Tus datos se guardan de la misma forma.'
                                : 'This only changes how times are displayed. Your data is stored the same way.',
                            style: TextStyle(
                              color: oscuro
                                  ? const Color(0xFFA9B1BF)
                                  : const Color(0xFF6B7280),
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),

                    IconButton(
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                      },
                      style: IconButton.styleFrom(
                        backgroundColor: oscuro
                            ? const Color(0xFF24242A)
                            : const Color(0xFFF3F4F7),
                      ),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              for (final TimeFormatPreference preference
                  in TimeFormatPreference.values) ...[
                _buildTimeFormatOption(
                  context: sheetContext,
                  oscuro: oscuro,
                  preference: preference,
                  selected: preference == actual,
                ),

                if (preference != TimeFormatPreference.values.last)
                  const SizedBox(height: 9),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildTimeFormatOption({
    required BuildContext context,
    required bool oscuro,
    required TimeFormatPreference preference,
    required bool selected,
  }) {
    return AppPressable(
      scale: 0.985,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();

          Navigator.of(context).pop(preference);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
          decoration: BoxDecoration(
            color: selected
                ? (oscuro ? const Color(0xFF292936) : const Color(0xFFEEF0FF))
                : (oscuro ? const Color(0xFF222229) : const Color(0xFFFAFBFC)),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: selected
                  ? _primaryColor
                  : (oscuro
                        ? const Color(0xFF34343C)
                        : const Color(0xFFE7EAF0)),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: oscuro
                      ? const Color(0xFF292936)
                      : const Color(0xFFEEF0FF),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  preference == TimeFormatPreference.system
                      ? Icons.phone_android_rounded
                      : Icons.schedule_rounded,
                  color: _primaryColor,
                  size: 20,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            _nombreFormatoHora(preference),
                            style: TextStyle(
                              color: oscuro
                                  ? const Color(0xFFF8FAFC)
                                  : const Color(0xFF1F2937),
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),

                        if (preference == TimeFormatPreference.system) ...[
                          const SizedBox(width: 7),

                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: _primaryColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              _espanol ? 'Recomendado' : 'Recommended',
                              style: const TextStyle(
                                color: _primaryColor,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),

                    const SizedBox(height: 4),

                    Text(
                      preference == TimeFormatPreference.system
                          ? (_espanol
                                ? 'Usa la configuración actual de tu dispositivo.'
                                : 'Uses your device\'s current setting.')
                          : (_espanol
                                ? 'Ejemplo: ${_ejemploFormatoHora(preference)}'
                                : 'Example: ${_ejemploFormatoHora(preference)}'),
                      style: TextStyle(
                        color: oscuro
                            ? const Color(0xFFA9B1BF)
                            : const Color(0xFF6B7280),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 10),

              if (selected)
                const Icon(
                  Icons.check_circle_rounded,
                  color: _primaryColor,
                  size: 22,
                )
              else
                Icon(
                  Icons.chevron_right_rounded,
                  color: oscuro
                      ? const Color(0xFF7F899A)
                      : const Color(0xFF9CA3AF),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
