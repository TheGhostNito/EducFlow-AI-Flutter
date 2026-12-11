import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../core/config/app_environment_config.dart';
import '../core/config/backend_config.dart';

enum OperacionGemini { chat, horario, malla }

const modeloGeminiPiloto = 'gemini-3.5-flash-lite';
const geminiPiloto = bool.fromEnvironment('EDUFLOW_DIFFERENTIATED_SESSION');
const geminiChatPrivado = bool.fromEnvironment('EDUFLOW_GEMINI_CHAT_PRIVADO');
const limiteBytesGeminiChat = 3600;
final _identificadoresGeminiChat = RegExp(
  r'[\w.%+-]+\s*@\s*[\w.-]+\.[a-z]{2,}|\b\d{1,2}(?:\.\d{3}){2}\s*-\s*[\dk]\b|\b\d{7,8}\s*-\s*[\dk]\b|\b9[\s.-]*\d{4}[\s.-]*\d{4}\b|(?:https?://|www\.)\S+',
  caseSensitive: false,
  unicode: true,
);

bool geminiTextoCompartible(String texto) =>
    !_identificadoresGeminiChat.hasMatch(texto);

const huellasDocumentosGeminiPiloto = {
  OperacionGemini.horario:
      '95a39a4888863eb29473fa1a21f944c977b2ad79eca46ab409e5cf00bdd767dc',
  OperacionGemini.malla:
      '2e7ec2f7f6b38afaa4f61ebb268021d873deada2b7f9ef4a8c31ad1777f65a76',
};

bool esDocumentoGeminiPiloto(OperacionGemini operacion, List<int> bytes) =>
    sha256.convert(bytes).toString() ==
    huellasDocumentosGeminiPiloto[operacion];

enum CasoChatGemini {
  consulta('consulta', 'Practicar tablas de verdad', 'Practice truth tables'),
  plan('plan', 'Generar plan sintético', 'Generate a sample study plan'),
  ajuste(
    'ajustar_plan',
    'Acortar el plan a 30 minutos',
    'Shorten the plan to 30 minutes',
  );

  const CasoChatGemini(this.id, this.es, this.en);

  final String id;
  final String es;
  final String en;

  String prompt(bool espanol) => espanol ? es : en;

  static CasoChatGemini? desdeConsulta(String texto) {
    for (final caso in values) {
      if (texto == caso.es || texto == caso.en) return caso;
    }
    return null;
  }
}

final _redGemini = http.Client();

GenerativeModel crearModeloGemini({
  required String model,
  required OperacionGemini operacion,
  GenerationConfig? generationConfig,
  Content? systemInstruction,
  List<Tool>? tools,
  ToolConfig? toolConfig,
  String? uid,
  bool chatPrivado = false,
  List<List<int>>? documentoAcademico,
}) {
  final auth = FirebaseAuth.instance;
  final usuario = uid ?? auth.currentUser?.uid;
  return FirebaseAI.googleAI().generativeModel(
    model: model,
    generationConfig: generationConfig,
    systemInstruction: systemInstruction,
    tools: tools,
    toolConfig: toolConfig,
    httpClient: TransporteGeminiAutorizado(
      cliente: _redGemini,
      destino: Uri.parse(BackendConfig.supabaseUrl)
          .resolve('/functions/v1/gemini-academico'),
      proyectoFirebase: AppEnvironmentConfig.firebaseOptions.projectId,
      clavePublica: BackendConfig.supabasePublishableKey,
      modelo: model,
      operacion: operacion,
      sesionVigente: () => usuario != null && auth.currentUser?.uid == usuario,
      chatPrivado: chatPrivado,
      documentoAcademico: documentoAcademico,
    ),
  );
}

/// Usa el SDK únicamente para serializar las solicitudes e interpretar Gemini.
/// La única solicitud de red de este cliente va al backend de EducFlow AI.
class TransporteGeminiAutorizado extends http.BaseClient {
  TransporteGeminiAutorizado({
    required this.cliente,
    required this.destino,
    required this.proyectoFirebase,
    required this.clavePublica,
    required this.modelo,
    required this.operacion,
    required this.sesionVigente,
    this.chatPrivado = false,
    this.documentoAcademico,
  });

  final http.Client cliente;
  final Uri destino;
  final String proyectoFirebase;
  final String clavePublica;
  final String modelo;
  final OperacionGemini operacion;
  final bool Function() sesionVigente;
  final bool chatPrivado;
  final List<List<int>>? documentoAcademico;

  Map<String, Object?> _solicitudChatPrivado(http.Request original) {
    final datos = jsonDecode(original.body);
    if (operacion != OperacionGemini.chat ||
        datos is! Map ||
        datos['contents'] is! List) {
      throw http.ClientException('Solicitud de chat inválida.');
    }
    final chat = <Map<String, String>>[];
    for (final turno in datos['contents'] as List) {
      if (turno case {'role': String role, 'parts': [{'text': String texto}]}) {
        chat.add({'role': role, 'texto': texto});
      } else {
        throw http.ClientException(
          'El chat privado solo admite texto revisado.',
        );
      }
    }
    return {'chat': chat};
  }

  String _casoAutorizado(http.Request original) {
    final root = jsonDecode(original.body);
    if (root case {
      'contents': [{'role': 'user', 'parts': List<dynamic> parts}],
    }) {
      if (operacion == OperacionGemini.chat) {
        if (parts case [{'text': String caso}]) {
          if (CasoChatGemini.values.any(
            (permitido) => caso == permitido.id || caso == '${permitido.id}_en',
          )) {
            return caso;
          }
        }
      } else {
        for (final part in parts) {
          if (part case {
            'inlineData': {'mimeType': 'image/png', 'data': String bytes},
          }) {
            final huella = sha256.convert(base64Decode(bytes)).toString();
            if (huella == huellasDocumentosGeminiPiloto[operacion]) {
              return operacion.name;
            }
          }
        }
      }
    }
    throw http.ClientException('Se requiere un caso sintético del piloto.');
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest original) async {
    final uri = original.url;
    if (original is! http.Request ||
        original.method != 'POST' ||
        uri.origin != 'https://firebasevertexai.googleapis.com' ||
        uri.path !=
            '/v1beta/projects/$proyectoFirebase/models/$modelo:generateContent' ||
        uri.hasQuery ||
        uri.hasFragment ||
        destino.scheme != 'https' ||
        destino.userInfo.isNotEmpty) {
      throw http.ClientException('Operación de Gemini fuera del contrato.');
    }
    final auth = original.headers['authorization'];
    final attestation = original.headers['x-firebase-appcheck'];
    if (!sesionVigente() ||
        auth == null ||
        !auth.startsWith('Firebase ') ||
        auth.length <= 'Firebase '.length ||
        attestation == null ||
        attestation.isEmpty) {
      throw http.ClientException('La sesión de IA no se pudo verificar.');
    }
    final request = http.Request('POST', destino)
      ..followRedirects = false
      ..body = jsonEncode(
        chatPrivado
            ? _solicitudChatPrivado(original)
            : documentoAcademico != null && operacion != OperacionGemini.chat
            ? {'documentoAcademico': documentoAcademico}
            : {'caso': _casoAutorizado(original)},
      )
      ..headers.addAll({
        'authorization': 'Bearer ${auth.substring("Firebase ".length)}',
        'apikey': clavePublica,
        'x-firebase-appcheck': attestation,
        'x-educflow-ai': operacion.name,
        'content-type': 'application/json',
      });
    final response = await cliente.send(request);
    if (!sesionVigente()) {
      await response.stream.listen(null).cancel();
      throw http.ClientException('La sesión de IA cambió durante la consulta.');
    }
    return response;
  }
}
