import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'user_preferences_service.dart';

enum TimeFormatPreference { system, h24, h12 }

class TimeFormatService extends ChangeNotifier with WidgetsBindingObserver {
  TimeFormatService._()
    : _preferencesOverride = null,
      _persistTimeFormat = _persistProductionTimeFormat;

  @visibleForTesting
  TimeFormatService.forTesting(
    Future<void> Function(String timeFormat) persistTimeFormat, {
    UserPreferencesService? preferencesService,
  }) : _preferencesOverride = preferencesService,
       _persistTimeFormat = persistTimeFormat;

  static final TimeFormatService instance = TimeFormatService._();

  final UserPreferencesService? _preferencesOverride;
  UserPreferencesService get _userPreferencesService =>
      _preferencesOverride ?? UserPreferencesService.instance;
  final Future<void> Function(String timeFormat) _persistTimeFormat;

  static Future<void> _persistProductionTimeFormat(String timeFormat) {
    return UserPreferencesService.instance.setTimeFormat(timeFormat);
  }

  static const MethodChannel _channel = MethodChannel('educflow/time_format');

  TimeFormatPreference _preference = TimeFormatPreference.system;

  bool _systemUses24Hours = false;

  bool _observerRegistrado = false;
  bool _savingPreference = false;
  int _stateVersion = 0;

  TimeFormatPreference get preference => _preference;

  // =========================================================
  // INICIALIZACIÓN
  // =========================================================

  Future<void> initialize() async {
    if (!_observerRegistrado) {
      WidgetsBinding.instance.addObserver(this);

      _observerRegistrado = true;
    }

    await _actualizarFormatoSistema(notificar: false);

    await loadCurrentUserPreferences(forceRefresh: false, notify: false);
  }

  // =========================================================
  // CARGAR CUENTA ACTUAL
  // =========================================================

  Future<void> loadCurrentUserPreferences({
    bool forceRefresh = false,
    bool notify = true,
  }) async {
    final String? uid = _userPreferencesService.currentUid;

    // Sin sesión usamos la configuración
    // del dispositivo como opción pública.
    if (uid == null) {
      final bool changed = _preference != TimeFormatPreference.system;

      _preference = TimeFormatPreference.system;

      await _actualizarFormatoSistema(notificar: false);

      if (notify && changed) {
        notifyListeners();
      }

      return;
    }

    final UserPreferences preferences = await _userPreferencesService
        .getPreferencesForUser(uid, forceRefresh: forceRefresh);

    applyUserPreference(preferences.timeFormat, notify: notify);
  }

  void applyUserPreference(String timeFormat, {bool notify = true}) {
    final TimeFormatPreference newPreference = _fromStorage(timeFormat);
    final bool changed = _preference != newPreference;
    _stateVersion += 1;
    _savingPreference = false;
    _preference = newPreference;
    if (notify && changed) {
      notifyListeners();
    }
  }

  // =========================================================
  // CAMBIAR PREFERENCIA
  // =========================================================

  Future<void> setPreference(TimeFormatPreference preference) async {
    if (_preference == preference || _savingPreference) {
      return;
    }

    final TimeFormatPreference previousPreference = _preference;
    _savingPreference = true;
    final int operationVersion = ++_stateVersion;

    _preference = preference;

    if (preference == TimeFormatPreference.system) {
      await _actualizarFormatoSistema(notificar: false);
    }

    notifyListeners();

    final String value = switch (preference) {
      TimeFormatPreference.system => 'system',
      TimeFormatPreference.h24 => '24h',
      TimeFormatPreference.h12 => '12h',
    };

    try {
      await _persistTimeFormat(value);
    } catch (_) {
      if (_stateVersion == operationVersion) {
        _preference = previousPreference;
        if (_preference == TimeFormatPreference.system) {
          await _actualizarFormatoSistema(notificar: false);
        }
        notifyListeners();
      }
      rethrow;
    } finally {
      if (_stateVersion == operationVersion) {
        _savingPreference = false;
      }
    }
  }

  // =========================================================
  // CONFIGURACIÓN DEL DISPOSITIVO
  // =========================================================

  Future<void> _actualizarFormatoSistema({bool notificar = true}) async {
    bool nuevoValor;

    try {
      final bool? respuesta = await _channel.invokeMethod<bool>(
        'uses24HourFormat',
      );

      nuevoValor =
          respuesta ??
          WidgetsBinding.instance.platformDispatcher.alwaysUse24HourFormat;
    } on MissingPluginException {
      nuevoValor =
          WidgetsBinding.instance.platformDispatcher.alwaysUse24HourFormat;
    } on PlatformException {
      nuevoValor =
          WidgetsBinding.instance.platformDispatcher.alwaysUse24HourFormat;
    }

    final bool cambio = nuevoValor != _systemUses24Hours;

    _systemUses24Hours = nuevoValor;

    if (notificar && cambio && _preference == TimeFormatPreference.system) {
      notifyListeners();
    }
  }

  // =========================================================
  // FORMATO ACTUAL
  // =========================================================

  static TimeFormatPreference _fromStorage(String value) => switch (value) {
    '24h' => TimeFormatPreference.h24,
    '12h' => TimeFormatPreference.h12,
    _ => TimeFormatPreference.system,
  };

  bool _uses24Hours(TimeFormatPreference preference) => switch (preference) {
    TimeFormatPreference.h24 => true,
    TimeFormatPreference.h12 => false,
    TimeFormatPreference.system => _systemUses24Hours,
  };

  Widget applyToMediaQuery(Widget child) => ListenableBuilder(
    listenable: this,
    child: child,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(alwaysUse24HourFormat: _uses24Hours(_preference)),
      child: child!,
    ),
  );

  // =========================================================
  // MOSTRAR HH:mm
  // =========================================================

  String formatStoredTime(BuildContext context, String value) {
    final time = _parseStoredTime(value);
    return time == null ? value : formatTime(context, time);
  }

  String formatTime(
    BuildContext context,
    TimeOfDay time, {
    TimeFormatPreference? preference,
  }) {
    // Los textos dependen del formato efectivo publicado por la aplicación.
    MediaQuery.maybeAlwaysUse24HourFormatOf(context);
    return _formatClock(
      time,
      use24Hours: _uses24Hours(preference ?? _preference),
      spanish: Localizations.localeOf(context).languageCode == 'es',
    );
  }

  String formatInstant(BuildContext context, DateTime instant) =>
      formatTime(context, TimeOfDay.fromDateTime(instant.toLocal()));

  String formatReminderTime(
    String value,
    String preference, {
    required bool spanish,
  }) {
    final time = _parseStoredTime(value);
    return time == null
        ? value
        : _formatClock(
            time,
            use24Hours: _uses24Hours(_fromStorage(preference)),
            spanish: spanish,
          );
  }

  static String _formatClock(
    TimeOfDay time, {
    required bool use24Hours,
    required bool spanish,
  }) {
    final minute = time.minute.toString().padLeft(2, '0');
    if (use24Hours) return '${time.hour.toString().padLeft(2, '0')}:$minute';
    final hour = time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod;
    final period = switch ((spanish, time.period)) {
      (true, DayPeriod.am) => 'a.m.',
      (true, DayPeriod.pm) => 'p.m.',
      (false, DayPeriod.am) => 'AM',
      (false, DayPeriod.pm) => 'PM',
    };
    return '$hour:$minute $period';
  }

  Future<TimeOfDay?> pickTime({
    required BuildContext context,
    required TimeOfDay initialTime,
    String? helpText,
    String? cancelText,
    String? confirmText,
  }) {
    final use24Hours = _uses24Hours(_preference);
    return showTimePicker(
      context: context,
      initialTime: initialTime,
      helpText: helpText,
      cancelText: cancelText,
      confirmText: confirmText,
      builder: (context, child) {
        final picker = MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(alwaysUse24HourFormat: use24Hours),
          child: child!,
        );
        final locale = Localizations.localeOf(context);
        // El selector usa el patrón regional cuando el indicador vale false.
        // La variante es_US ofrece AM/PM con controles en español.
        if (!use24Hours && locale.languageCode == 'es') {
          return Localizations.override(
            context: context,
            locale: const Locale('es', 'US'),
            delegates: GlobalMaterialLocalizations.delegates,
            child: picker,
          );
        }
        return picker;
      },
    );
  }

  // =========================================================
  // PARSEAR FORMATO INTERNO
  // =========================================================

  TimeOfDay? _parseStoredTime(String value) {
    final List<String> parts = value.trim().split(':');

    if (parts.length != 2) {
      return null;
    }

    final int? hour = int.tryParse(parts[0]);

    final int? minute = int.tryParse(parts[1]);

    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      return null;
    }

    return TimeOfDay(hour: hour, minute: minute);
  }

  // =========================================================
  // VOLVER DESDE AJUSTES DEL DISPOSITIVO
  // =========================================================

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _actualizarFormatoSistema();
    }
  }

  // =========================================================
  // CERRAR SESIÓN
  // =========================================================

  Future<void> resetForSignedOutUser() async {
    _stateVersion += 1;
    _savingPreference = false;
    final bool changed = _preference != TimeFormatPreference.system;

    _preference = TimeFormatPreference.system;

    await _actualizarFormatoSistema(notificar: false);

    if (changed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_observerRegistrado) {
      WidgetsBinding.instance.removeObserver(this);
    }

    super.dispose();
  }
}
