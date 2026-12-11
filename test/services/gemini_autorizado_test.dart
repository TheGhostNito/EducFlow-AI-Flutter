import 'dart:convert';
import 'dart:io';

import 'package:eduflow_ai/services/gemini_autorizado.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final destino = Uri.https(
    'proyecto.supabase.co',
    '/functions/v1/gemini-academico',
  );
  final origen = Uri.https(
    'firebasevertexai.googleapis.com',
    '/v1beta/projects/educflow-ai/models/$modeloGeminiPiloto:generateContent',
  );
  http.Request solicitud(Uri uri, {bool documentoReal = false}) =>
      http.Request('POST', uri)
        ..headers.addAll({
          'Authorization': 'Firebase id-token',
          'X-Firebase-AppCheck': 'app-check',
          'x-goog-api-key': 'clave-firebase',
          'X-Android-Cert': 'dato-que-no-debe-salir',
        })
        ..body = jsonEncode({
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': 'Contexto OCR privado que no se transmite'},
                {
                  'inlineData': {
                    'mimeType': 'image/png',
                    'data': documentoReal
                        ? base64Encode(
                            utf8.encode('documento de usuario no autorizado'),
                          )
                        : base64Encode(
                            File('test/fixtures/piloto/malla.png')
                                .readAsBytesSync(),
                          ),
                  },
                },
              ],
            },
          ],
        });

  TransporteGeminiAutorizado transporte(
    http.Client client, {
    bool Function()? sesion,
  }) => TransporteGeminiAutorizado(
    cliente: client,
    destino: destino,
    proyectoFirebase: 'educflow-ai',
    clavePublica: 'publica-supabase',
    modelo: modeloGeminiPiloto,
    operacion: OperacionGemini.malla,
    sesionVigente: sesion ?? () => true,
  );

  test('envía solo el identificador del documento sintético', () async {
    final original = solicitud(origen);
    final client = MockClient((request) async {
      expect(request.url, destino);
      expect(request.followRedirects, isFalse);
      expect(jsonDecode(request.body), {'caso': 'malla'});
      expect(request.headers['authorization'], 'Bearer id-token');
      expect(request.headers['x-firebase-appcheck'], 'app-check');
      expect(request.headers['apikey'], 'publica-supabase');
      expect(request.headers['x-educflow-ai'], 'malla');
      expect(request.headers['x-goog-api-key'], isNull);
      expect(request.headers['x-android-cert'], isNull);
      return http.Response('{"candidates":[]}', 200);
    });
    final result = await transporte(client).send(original);
    expect(await result.stream.bytesToString(), '{"candidates":[]}');
  });

  test('una imagen no autorizada se rechaza antes del envío', () async {
    final client = MockClient(
      (_) async => fail('No debe salir ninguna solicitud'),
    );
    await expectLater(
      transporte(client).send(solicitud(origen, documentoReal: true)),
      throwsA(isA<http.ClientException>()),
    );
  });

  test(
    'la importación solo envía referencias aunque el SDK reciba un original',
    () async {
      final original = solicitud(origen, documentoReal: true);
      final transport = TransporteGeminiAutorizado(
        cliente: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body, {
            'documentoAcademico': [
              [0, 1, 3],
            ],
          });
          return http.Response('{"candidates":[]}', 200);
        }),
        destino: destino,
        proyectoFirebase: 'educflow-ai',
        clavePublica: 'publica-supabase',
        modelo: modeloGeminiPiloto,
        operacion: OperacionGemini.malla,
        sesionVigente: () => true,
        documentoAcademico: const [
          [0, 1, 3],
        ],
      );
      expect((await transport.send(original)).statusCode, 200);
    },
  );

  test('el chat privado solo reenvía los turnos de texto', () async {
    final original = solicitud(origen)
      ..body = jsonEncode({
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': 'Explica la recursión.'},
            ],
          },
        ],
        'systemInstruction': {
          'parts': [
            {'text': 'No reenviar'},
          ],
        },
      });
    final transport = TransporteGeminiAutorizado(
      cliente: MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer id-token');
        expect(jsonDecode(request.body), {
          'chat': [
            {'role': 'user', 'texto': 'Explica la recursión.'},
          ],
        });
        return http.Response('{"candidates":[]}', 200);
      }),
      destino: destino,
      proyectoFirebase: 'educflow-ai',
      clavePublica: 'publica-supabase',
      modelo: modeloGeminiPiloto,
      operacion: OperacionGemini.chat,
      sesionVigente: () => true,
      chatPrivado: true,
    );
    final response = await transport.send(original);
    expect(response.statusCode, 200);
  });

  test('streaming, Firebase directo y sesión ausente se cierran', () async {
    final client = MockClient(
      (_) async => fail('No debe salir ninguna solicitud'),
    );
    await expectLater(
      transporte(client).send(solicitud(origen.replace(query: 'alt=sse'))),
      throwsA(isA<http.ClientException>()),
    );
    await expectLater(
      transporte(client)
          .send(solicitud(origen.replace(host: 'example.invalid'))),
      throwsA(isA<http.ClientException>()),
    );
    await expectLater(
      transporte(client, sesion: () => false).send(solicitud(origen)),
      throwsA(isA<http.ClientException>()),
    );
  });

  test('una respuesta en vuelo no sale si la cuenta cambia', () async {
    var vigente = true;
    final client = MockClient((_) async {
      vigente = false;
      return http.Response('{"candidates":[]}', 200);
    });
    await expectLater(
      transporte(client, sesion: () => vigente).send(solicitud(origen)),
      throwsA(isA<http.ClientException>()),
    );
  });
}
