import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_environment_config.dart';
import '../../models/contexto_administrativo.dart';
import '../../services/theme_service.dart';
import '../../services/time_format_service.dart';
import '../../services/translation_service.dart';
import '../../widgets/app_home_header.dart';
import '../../widgets/app_status_snackbar.dart';
import '../../widgets/app_surface_card.dart';
import '../../widgets/app_transparent_app_bar.dart';
import '../../widgets/language_selector.dart';
import '../../widgets/selector_formato_hora.dart';
import '../ayuda/formulario_ayuda.dart';
import 'permisos_administrativos.dart';

class PreferenciasAdministrativas {
  PreferenciasAdministrativas(String uid)
    : _prefijo = 'administracion.preferencias.$uid.';

  final String _prefijo;
  late final _almacen = SharedPreferencesAsync();

  Future<void> cargar({required bool Function() vigente}) async {
    final valores = await Future.wait([
      _almacen.getString('${_prefijo}tema'),
      _almacen.getString('${_prefijo}idioma'),
      _almacen.getString('${_prefijo}hora'),
    ]);
    if (!vigente()) return;
    if (valores[0] case final tema?) {
      ThemeService.instance.applyUserPreference(tema);
    }
    if (valores[1] case final idioma?) {
      TranslationService.instance.applyUserPreference(idioma);
    }
    if (valores[2] case final hora?) {
      TimeFormatService.instance.applyUserPreference(hora);
    }
  }

  Future<void> guardar(String campo, String valor) =>
      _almacen.setString('$_prefijo$campo', valor);

  Future<List<String>> alertasLeidas() async =>
      await _almacen.getStringList('${_prefijo}alertas_leidas') ?? const [];

  Future<void> guardarAlertasLeidas(List<String> ids) =>
      _almacen.setStringList('${_prefijo}alertas_leidas', ids);

  Future<bool> mostrarInsignia() async =>
      await _almacen.getBool('${_prefijo}insignia') ?? true;

  Future<void> cambiarInsignia(bool valor) =>
      _almacen.setBool('${_prefijo}insignia', valor);
}

class PerfilAdministrativoPage extends StatefulWidget {
  const PerfilAdministrativoPage({
    super.key,
    required this.contexto,
    required this.rol,
    this.uid,
    this.correo,
    this.correoVerificado,
    this.cerrarSesion,
  });

  final ContextoAdministrativo contexto;
  final String rol;
  final String? uid;
  final String? correo;
  final bool? correoVerificado;
  final Future<void> Function()? cerrarSesion;

  @override
  State<PerfilAdministrativoPage> createState() =>
      _PerfilAdministrativoPageState();
}

class _PerfilAdministrativoPageState extends State<PerfilAdministrativoPage> {
  late final _compilacion = AppEnvironmentConfig.consultarCompilacion();
  PreferenciasAdministrativas? get _preferencias =>
      widget.uid == null ? null : PreferenciasAdministrativas(widget.uid!);
  bool _ocupado = false;
  late final Future<bool> _insignia =
      _preferencias?.mostrarInsignia() ?? Future.value(true);
  bool? _insigniaEditada;

  Future<void> _guardar(Future<void> Function() accion) async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      await accion();
    } catch (_) {
      if (mounted) {
        showAppStatusSnackBar(
          context,
          message: textoAyuda(
            'No se guardó tu preferencia.',
            'Your preference could not be saved.',
          ),
          type: AppStatusType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Widget _selector<T extends Object>({
    required String etiqueta,
    required IconData icono,
    required T valor,
    required Map<T, String> opciones,
    required Future<void> Function(T) cambiar,
  }) => ListTile(
    leading: Icon(icono),
    title: Text(etiqueta),
    subtitle: Text(opciones[valor] ?? ''),
    trailing: const Icon(Icons.chevron_right),
    enabled: !_ocupado && _preferencias != null,
    onTap: () async {
      final actual = await seleccionarOpcionAyuda<T>(
        context,
        titulo: etiqueta,
        opciones: opciones,
        actual: valor,
      );
      if (mounted && actual != null && actual != valor) {
        await _guardar(() => cambiar(actual));
      }
    },
  );

  @override
  Widget build(BuildContext context) {
    final nombre = widget.contexto.nombre?.trim();
    return Scaffold(
      appBar: AppTransparentAppBar(
        title: textoAyuda('Perfil administrativo', 'Administrator profile'),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 590),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                AppHomeHeader(
                  saludo: nombre == null || nombre.isEmpty
                      ? widget.rol
                      : nombre,
                  subtitulo: widget.rol,
                  acciones: AppHomeAvatar(
                    iniciales: (nombre ?? '')
                        .split(RegExp(r'\s+'))
                        .where((parte) => parte.isNotEmpty)
                        .take(2)
                        .map((parte) => parte.characters.first.toUpperCase())
                        .join(),
                  ),
                ),
                const SizedBox(height: 16),
                AppSurfaceCard(
                  child: Column(
                    children: [
                      if (widget.contexto.esTitular)
                        ListTile(
                          leading: const Icon(Icons.verified_user_outlined),
                          title: Text(
                            textoAyuda(
                              'Titular · Acceso protegido',
                              'Account holder · Protected access',
                            ),
                          ),
                        ),
                      if (widget.correo case final correo?)
                        ListTile(
                          leading: const Icon(Icons.alternate_email),
                          title: Text(
                            textoAyuda('Correo de la cuenta', 'Account email'),
                          ),
                          subtitle: SelectableText(correo),
                        ),
                      if (widget.correoVerificado case final verificado?)
                        ListTile(
                          leading: Icon(
                            verificado
                                ? Icons.verified_outlined
                                : Icons.lock_outline,
                          ),
                          title: Text(
                            textoAyuda(
                              'Seguridad de la cuenta',
                              'Account security',
                            ),
                          ),
                          subtitle: Text(
                            verificado
                                ? textoAyuda(
                                    'Correo verificado',
                                    'Verified email',
                                  )
                                : textoAyuda(
                                    'Correo pendiente de verificación',
                                    'Email verification pending',
                                  ),
                          ),
                        ),
                      ExpansionTile(
                        leading: const Icon(Icons.shield_outlined),
                        title: Text(
                          textoAyuda(
                            'Permisos efectivos',
                            'Effective permissions',
                          ),
                        ),
                        children: [
                          for (final grupo in agruparPermisosAdministrativos(
                            widget.contexto.permisos,
                          ).entries)
                            ExpansionTile(
                              leading: Icon(grupo.key.$1),
                              title: Text(grupo.key.$2),
                              children: [
                                for (final permiso in grupo.value)
                                  ListTile(
                                    dense: true,
                                    title: Text(
                                      nombrePermisoAdministrativo(permiso),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                AppSurfaceCard(
                  child: Column(
                    children: [
                      _selector(
                        etiqueta: textoAyuda('Apariencia', 'Appearance'),
                        icono: Icons.contrast,
                        valor: ThemeService.instance.themeMode,
                        opciones: {
                          ThemeMode.system: textoAyuda('Automático', 'System'),
                          ThemeMode.light: textoAyuda('Claro', 'Light'),
                          ThemeMode.dark: textoAyuda('Oscuro', 'Dark'),
                        },
                        cambiar: (ThemeMode valor) async {
                          await _preferencias!.guardar('tema', valor.name);
                          if (mounted) {
                            ThemeService.instance.applyUserPreference(
                              valor.name,
                            );
                          }
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.language),
                        title: Text(textoAyuda('Idioma', 'Language')),
                        trailing: LanguageSelector(
                          disabled: _ocupado || _preferencias == null,
                          cambiarIdioma: (valor) => _guardar(() async {
                            await _preferencias!.guardar('idioma', valor.name);
                            if (mounted) {
                              TranslationService.instance.applyUserPreference(
                                valor.name,
                              );
                            }
                          }),
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.schedule_outlined),
                        title: Text(
                          textoAyuda('Formato horario', 'Time format'),
                        ),
                        subtitle: Text(
                          switch (TimeFormatService.instance.preference) {
                            TimeFormatPreference.system => textoAyuda(
                              'Automático',
                              'System',
                            ),
                            TimeFormatPreference.h24 => '24 h',
                            TimeFormatPreference.h12 => '12 h',
                          },
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        enabled: !_ocupado && _preferencias != null,
                        onTap: () async {
                          final valor = await mostrarSelectorFormatoHora(
                            context,
                            espanol: TranslationService.instance.isSpanish,
                          );
                          if (!mounted ||
                              valor == null ||
                              valor == TimeFormatService.instance.preference) {
                            return;
                          }
                          final formato = switch (valor) {
                            TimeFormatPreference.system => 'system',
                            TimeFormatPreference.h12 => '12h',
                            TimeFormatPreference.h24 => '24h',
                          };
                          await _guardar(() async {
                            await _preferencias!.guardar('hora', formato);
                            if (mounted) {
                              TimeFormatService.instance.applyUserPreference(
                                formato,
                              );
                            }
                          });
                        },
                      ),
                      FutureBuilder<bool>(
                        future: _insignia,
                        builder: (context, snapshot) => SwitchListTile(
                          secondary: const Icon(Icons.notifications_outlined),
                          title: Text(
                            textoAyuda(
                              'Contador de alertas nuevas',
                              'New alert badge',
                            ),
                          ),
                          value: _insigniaEditada ?? snapshot.data ?? true,
                          onChanged: _ocupado || _preferencias == null
                              ? null
                              : (valor) {
                                  _guardar(() async {
                                    await _preferencias!.cambiarInsignia(valor);
                                    if (mounted) {
                                      setState(() => _insigniaEditada = valor);
                                    }
                                  });
                                },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                AppSurfaceCard(
                  child: Column(
                    children: [
                      if (widget.cerrarSesion case final cerrar?)
                        ListTile(
                          leading: const Icon(Icons.logout),
                          title: Text(textoAyuda('Cerrar sesión', 'Sign out')),
                          onTap: _ocupado ? null : () => _guardar(cerrar),
                        ),
                      ListTile(
                        leading: const Icon(Icons.info_outline),
                        title: Text(
                          textoAyuda(
                            'Versión de EducFlow AI',
                            'EducFlow AI version',
                          ),
                        ),
                        subtitle:
                            FutureBuilder<
                              ({String version, String compilacion})?
                            >(
                              future: _compilacion,
                              builder: (context, snapshot) => Text(
                                [
                                  if (snapshot.data case final datos?)
                                    '${datos.version} · ${textoAyuda('Compilación', 'Build')} ${datos.compilacion}',
                                  if (snapshot.hasError ||
                                      (snapshot.connectionState ==
                                              ConnectionState.done &&
                                          snapshot.data == null))
                                    textoAyuda(
                                      'Versión no disponible',
                                      'Version unavailable',
                                    ),
                                  AppEnvironmentConfig.environment ==
                                          EducFlowEnvironment.testing
                                      ? 'Testing'
                                      : textoAyuda('Producción', 'Production'),
                                ].join(' · '),
                              ),
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
