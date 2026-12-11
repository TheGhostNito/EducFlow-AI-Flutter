import 'package:eduflow_ai/services/comunicaciones_estudiantiles_service.dart';
import 'package:eduflow_ai/services/repositorio_panel_administrativo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('las comunicaciones agrupan las respuestas sin repetir la notificación individual', () async {
    final consultas = <String>[];
    final servicio = ComunicacionesEstudiantiles((nombre, _) async {
      consultas.add(nombre);
      return switch (nombre) {
        'app_consultar_comunicaciones' => [
          {
            'id': 'aviso-1',
            'tipo': 'notificacion',
            'titulo': 'Aviso individual',
            'cuerpo': 'Contenido del aviso.',
            'creado_en': '2026-12-06T18:00:00Z',
          },
        ],
        'ayuda_avisos_estudiante' => {
          'total': 3,
          'avisos': [
            {
              'reporte_id': 'reporte-1',
              'numero': 1,
              'titulo': 'Cuenta',
              'fecha': '2026-12-06T19:00:00Z',
              'cantidad': 3,
            },
          ],
        },
        _ => throw StateError(nombre),
      };
    });
    final feed = await servicio.consultarConConteoAyuda(
      ahora: DateTime.utc(2026, 12, 6),
    );
    expect(
      consultas,
      unorderedEquals([
        'ayuda_avisos_estudiante',
        'app_consultar_comunicaciones',
      ]),
    );
    expect(feed.actividadesAyuda, 3);
    expect(feed.avisos.map((aviso) => aviso.id), [
      'comunicacion-ayuda-reporte-1',
      'comunicacion-aviso-1',
    ]);
    expect(feed.avisos.first.referenciaId, 'reporte-1');
    expect(feed.avisos.first.mensaje, contains('#000001'));
    expect(
      ComunicacionesEstudiantiles.contarNoLeidas(
        feed.avisos,
        feed.actividadesAyuda,
      ),
      4,
    );
  });

  test(
    'la campana muestra el tipo de actividad más reciente del reporte',
    () async {
      const titulos = {
        'mensaje': 'Nueva respuesta de Soporte',
        'solicitud_respuesta': 'Soporte solicitó una respuesta',
        'resolucion': 'Soporte propuso una solución',
        'cierre': 'Reporte cerrado',
        'reapertura': 'Reapertura aprobada',
        'reapertura_rechazada': 'Reapertura rechazada',
      };
      final servicio = ComunicacionesEstudiantiles((nombre, _) async {
        if (nombre == 'app_consultar_comunicaciones') return [];
        return {
          'total': titulos.length,
          'avisos': [
            for (final (indice, tipo) in titulos.keys.indexed)
              {
                'reporte_id': 'reporte-$indice',
                'numero': indice + 1,
                'titulo': 'Consulta',
                'fecha': '2026-12-06T19:00:00Z',
                'tipo': tipo,
              },
          ],
        };
      });
      final feed = await servicio.consultarConConteoAyuda();
      expect(feed.avisos.map((aviso) => aviso.titulo), titulos.values);
      expect(
        feed.avisos.map((aviso) => aviso.referenciaId).toSet(),
        hasLength(6),
      );
      final ingles = await servicio.consultar(espanol: false);
      expect(ingles[4].titulo, 'Reopening approved');
      expect(ingles[5].titulo, 'Reopening declined');
    },
  );

  test('una recuperación bloqueada no llama al ejecutor y el reintento conserva el ID remoto', () async {
    var disponible = false;
    final llamadas = <DatosRpc>[];
    final repo = PanelAdministrativoRpc(
      (nombre, argumentos) async {
        expect(nombre, 'admin_iniciar_recuperacion_cuenta');
        expect(argumentos['p_uid'], 'alumno');
        return disponible
            ? {'exito': true, 'id': 'operacion-previa'}
            : {'exito': false, 'codigo': 'ejecutor_cerrado'};
      },
      identidad: (datos) async {
        llamadas.add(datos);
        return {
          'exito': true,
          'ejecutada': true,
          'id': datos['id'],
          'correo': 'solicitud_aceptada',
        };
      },
    );
    await expectLater(
      repo.ejecutarIdentidad('otro-id', 'recuperar', uid: 'alumno'),
      throwsA(
        isA<OperacionIdentidadException>().having(
          (e) => e.codigo,
          'código',
          'ejecutor_cerrado',
        ),
      ),
    );
    expect(llamadas, isEmpty);
    disponible = true;
    await repo.ejecutarIdentidad('otro-id', 'recuperar', uid: 'alumno');
    expect(llamadas.single['id'], 'operacion-previa');
  });

  test('los filtros del panel viajan con el cursor y conservan la ficha del reporte', () async {
    final repositorio = PanelAdministrativoRpc((nombre, argumentos) async {
      expect(nombre, 'admin_ayuda_consultar_reportes');
      expect(argumentos, {
        'p_limite': 20,
        'p_antes_en': '2040-01-01T00:00:00Z',
        'p_antes_id': 'previo',
        'p_estado': 'abierto',
        'p_categoria': 'cuenta_acceso',
        'p_prioridad': 'alta',
        'p_asignacion': 'mios',
      });
      return {
        'reportes': [
          {
            'id': 'reporte',
            'titulo': 'Acceso',
            'estado': 'abierto',
            'categoria': 'cuenta_acceso',
            'prioridad': 'alta',
            'asignado_a_nombre': 'Soporte aprobado',
            'creado_en': '2026-12-02T18:00:00Z',
          },
        ],
      };
    });
    final pagina = await repositorio.reportes(
      cursor: {'antes_en': '2040-01-01T00:00:00Z', 'antes_id': 'previo'},
      filtros: const FiltrosReportes(
        estado: 'abierto',
        categoria: 'cuenta_acceso',
        prioridad: 'alta',
        asignacion: 'mios',
      ),
    );
    final reporte = pagina.reportes.single;
    expect(reporte.responsable, 'Soporte aprobado');
    expect(reporte.creadoEn, DateTime.utc(2026, 12, 2, 18));
  });

  test('una solicitud aprobada no se muestra como operación de identidad ejecutada', () async {
    final repositorio = PanelAdministrativoRpc(
      (_, _) async => throw StateError('Debe usar la función de identidad'),
      identidad: (datos) async {
        expect(datos, {
          'id': 'solicitud',
          'tipo': 'critica',
          'confirmacion': 'uid-exacto',
        });
        return {'exito': true, 'ejecutada': false, 'id': 'solicitud'};
      },
    );
    await expectLater(
      repositorio.ejecutarIdentidad(
        'solicitud',
        'critica',
        confirmacion: 'uid-exacto',
      ),
      throwsA(isA<OperacionIdentidadException>()),
    );
  });

  test('Mantenimiento Testing usa Edge y exige confirmación', () async {
    final llamadas = <Map<String, Object?>>[];
    final repositorio = PanelAdministrativoRpc(
      (_, _) async => throw StateError('Mantenimiento debe pasar por Edge'),
      ejecutarMantenimiento: (datos) async {
        llamadas.add(datos);
        return {'exito': datos['accion'] != 'mantenimiento.desactivar'};
      },
    );
    const datos = {'motivo': 'Prueba local', 'inicio': null};
    await repositorio.ejecutarComoTitular(
      'operacion',
      'mantenimiento.activar',
      datos,
    );
    expect(llamadas.single, {
      'tipo': 'mantenimiento',
      'id': 'operacion',
      'accion': 'mantenimiento.activar',
      'datos': datos,
    });
    await expectLater(
      repositorio.ejecutarComoTitular(
        'cierre',
        'mantenimiento.desactivar',
        const {},
      ),
      throwsA(isA<OperacionIdentidadException>()),
    );
    await repositorio.ejecutarComoTitular(
      'reanudacion',
      'mantenimiento.reanudar',
      const {},
    );
    expect(llamadas.last['accion'], 'mantenimiento.reanudar');
  });
}
