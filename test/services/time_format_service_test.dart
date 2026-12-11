import 'package:eduflow_ai/services/time_format_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

void main() {
  for (final (locale, morning, evening) in [
    (const Locale('es', 'CL'), 'a.m.', 'p.m.'),
    (const Locale('en', 'US'), 'AM', 'PM'),
  ]) {
    testWidgets('12 y 24 horas se actualizan en $locale', (tester) async {
      final persisted = <String>[];
      final service = TimeFormatService.forTesting((value) async {
        persisted.add(value);
      });
      addTearDown(service.dispose);
      service.applyUserPreference('24h');
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: [locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (_, child) => service.applyToMediaQuery(child!),
          home: Builder(
            builder: (context) => Column(
              children: [
                for (final value in ['00:05', '12:00', '17:30'])
                  Text(service.formatStoredTime(context, value)),
              ],
            ),
          ),
        ),
      );
      expect(find.text('00:05'), findsOneWidget);
      expect(find.text('12:00'), findsOneWidget);
      expect(find.text('17:30'), findsOneWidget);

      await service.setPreference(TimeFormatPreference.h12);
      await tester.pump();
      expect(find.text('12:05 $morning'), findsOneWidget);
      expect(find.text('12:00 $evening'), findsOneWidget);
      expect(find.text('5:30 $evening'), findsOneWidget);

      await service.setPreference(TimeFormatPreference.h24);
      await tester.pump();
      expect(find.text('17:30'), findsOneWidget);
      expect(persisted, ['12h', '24h']);
    });
  }

  testWidgets('selector chileno ofrece AM/PM y conserva la hora interna', (
    tester,
  ) async {
    final service = TimeFormatService.forTesting((_) async {});
    addTearDown(service.dispose);
    service.applyUserPreference('12h');
    TimeOfDay? selected;
    const initial = TimeOfDay(hour: 14, minute: 30);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es', 'CL'),
        supportedLocales: const [Locale('es', 'CL')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await service.pickTime(
                context: context,
                initialTime: initial,
                confirmText: 'Guardar hora',
              );
            },
            child: const Text('Abrir selector'),
          ),
        ),
      ),
    );
    for (final (preference, expected) in [
      (TimeFormatPreference.h12, '2:30 p.m.'),
      (TimeFormatPreference.h24, '14:30'),
    ]) {
      await service.setPreference(preference);
      await tester.tap(find.text('Abrir selector'));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(TimePickerDialog));
      expect(
        MaterialLocalizations.of(context).formatTimeOfDay(
          initial,
          alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
        ),
        expected,
      );
      await tester.tap(find.text('Guardar hora'));
      await tester.pumpAndSettle();
      expect(selected, initial);
    }
  });

  testWidgets('un instante se convierte a la zona local una sola vez', (
    tester,
  ) async {
    final service = TimeFormatService.forTesting((_) async {});
    addTearDown(service.dispose);
    service.applyUserPreference('24h');
    final utc = DateTime.utc(2025, 9, 7, 3, 5);
    final offset = DateTime.parse('2025-09-06T23:05:00-04:00');
    final local = DateTime.fromMillisecondsSinceEpoch(
      utc.millisecondsSinceEpoch,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            final expected = service.formatTime(
              context,
              TimeOfDay(hour: local.hour, minute: local.minute),
            );
            expect(service.formatInstant(context, utc), expected);
            expect(service.formatInstant(context, offset), expected);
            expect(service.formatInstant(context, local), expected);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  });

  test('zonas y cambios estacionales conservan el instante y el día local', () {
    zones.initializeTimeZones();
    final santiago = tz.getLocation('America/Santiago');
    final madrid = tz.getLocation('Europe/Madrid');
    for (final (month, location, day, hour) in [
      (1, santiago, 14, 23),
      (7, santiago, 14, 22),
      (1, madrid, 15, 3),
      (7, madrid, 15, 4),
    ]) {
      final instant = DateTime.utc(2025, month, 15, 2, 30);
      final wallTime = tz.TZDateTime.from(instant, location);
      expect(wallTime.millisecondsSinceEpoch, instant.millisecondsSinceEpoch);
      expect((wallTime.day, wallTime.hour, wallTime.minute), (day, hour, 30));
    }
  });
}
