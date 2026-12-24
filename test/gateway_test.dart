import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mwapi_chat/chat.dart';
import 'package:mwapi_chat/gateway.dart';
import 'package:mwapi_chat/keys.dart';
import 'package:mwapi_chat/mwapi.dart';
import 'package:mwapi_chat/setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'custom bases preserve prefixes and reject credentials and unsafe URLs',
    () {
      final gateway = Gateway.custom(
        'Private',
        'https://gateway.example.com/api/v1/',
        GatewayProtocol.sub2api,
      )!;
      expect(
        gateway.endpoint('/v1/messages').toString(),
        'https://gateway.example.com/api/v1/messages',
      );
      expect(
        Gateway.custom(
          '',
          'https://gateway.example.com',
          GatewayProtocol.sub2api,
        )!.endpoint('/v1/models').path,
        '/v1/models',
      );
      expect(
        Gateway.custom(
          '',
          'https://gateway.example.com',
          GatewayProtocol.openai,
        )!.endpoint('/v1/models').path,
        '/models',
      );
      for (final address in [
        'http://gateway.example.com',
        'https://user:secret@gateway.example.com',
        'https://gateway.example.com/v1?key=example',
        'https://gateway.example.com/v1/chat/completions',
        'https://gateway.example.com/#fragment',
      ]) {
        expect(
          Gateway.custom('', address, GatewayProtocol.openai),
          isNull,
          reason: address,
        );
      }
      expect(
        gateway.owns(Uri.parse('https://gateway.example.com:8443/file')),
        isFalse,
      );
      expect(
        gateway.owns(Uri.parse('https://gateway.example.com/file')),
        isTrue,
      );
    },
  );

  test(
    'legacy and new keys retain their separate gateways after saving',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'mwapi.keys': jsonEncode([
          {
            'id': 'legacy',
            'key': 'example-mwapi-key',
            'name': 'Old',
            'model': 'example-model',
          },
        ]),
      });
      const store = KeyStore(FlutterSecureStorage());
      final original = await store.load();
      expect(original.active!.gateway.baseUrl, Gateway.mwapi.baseUrl);
      final custom = Gateway.custom(
        '',
        'https://other.example.com/api/v1',
        GatewayProtocol.openai,
      )!;
      await store.save(
        original.add('Other', 'example-other-key', gateway: custom),
      );
      final ring = await store.load();
      expect(ring.active!.gateway.baseUrl, custom.baseUrl);
      expect(ring.active!.gateway.protocol, GatewayProtocol.openai);
      expect(
        ring.select('legacy').active!.gateway.baseUrl,
        Gateway.mwapi.baseUrl,
      );
      expect(
        ring.setModel(ring.active!.id, 'new-model').active!.gateway.baseUrl,
        custom.baseUrl,
      );
    },
  );

  test('explicit protocols route to their selected endpoint and authenticate correctly', () async {
    for (final protocol in [
      GatewayProtocol.openai,
      GatewayProtocol.anthropic,
    ]) {
      final gateway = Gateway.custom(
        '',
        'https://gateway.example.com/custom/v1',
        protocol,
      )!;
      final anthropic = protocol == GatewayProtocol.anthropic;
      final client = Mwapi(
        MockClient((request) async {
          expect(request.url.host, 'gateway.example.com');
          expect(
            request.headers['Authorization'],
            anthropic ? isNull : 'Bearer example-gateway-key',
          );
          expect(
            request.headers['x-api-key'],
            anthropic ? 'example-gateway-key' : isNull,
          );
          if (request.url.path.endsWith('/models')) {
            return http.Response('{"data":[{"id":"example-model"}]}', 200);
          }
          expect(
            request.url.path,
            '/custom/v1/${anthropic ? 'messages' : 'chat/completions'}',
          );
          return http.Response(
            anthropic
                ? '{"content":[{"type":"text","text":"ok"}]}'
                : '{"choices":[{"message":{"content":"ok"}}]}',
            200,
          );
        }),
        'example-gateway-key',
        gateway: gateway,
      );
      expect(await client.models(), ['example-model']);
      expect(
        (await client.reply('example-model', [
          const Turn('user', 'hello'),
        ], streaming: false)).text,
        'ok',
      );
    }
  });

  test(
    'image edits send the prompt and reference in one gateway request',
    () async {
      final gateway = Gateway.custom(
        'Images',
        'https://gateway.example.com/custom/v1',
        GatewayProtocol.openai,
      )!;
      final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
      );
      final reference = Attachment(bytes, 'image/png');
      var requests = 0;
      final api = Mwapi(
        MockClient((request) async {
          requests++;
          expect(request.url.path, '/custom/v1/images/edits');
          expect(request.followRedirects, isFalse);
          expect(
            request.headers['Authorization'],
            'Bearer example-gateway-key',
          );
          expect(
            request.headers['content-type'],
            startsWith('multipart/form-data; boundary='),
          );
          final body = latin1.decode(request.bodyBytes);
          expect(body, contains('name="model"\r\n\r\ngpt-image-test'));
          expect(body, contains('name="prompt"\r\n\r\nRemove the background'));
          expect(body, contains('name="image"; filename="reference.png"'));
          expect(body, contains(latin1.decode(bytes)));
          return http.Response(
            jsonEncode({
              'data': [
                {'b64_json': base64Encode(bytes)},
              ],
            }),
            200,
          );
        }),
        'example-gateway-key',
        gateway: gateway,
      );

      final edited = await api.image(
        'gpt-image-test',
        'Remove the background',
        reference: reference,
      );
      expect(edited.attachment!.bytes, bytes);
      await expectLater(
        api.image('dall-e-test', 'Remove the background', reference: reference),
        throwsA(isA<ChatError>()),
      );
      expect(requests, 1);
    },
  );

  test(
    'image redirects never carry the gateway credential to another origin',
    () async {
      final gateway = Gateway.custom(
        '',
        'https://gateway.example.com/v1',
        GatewayProtocol.openai,
      )!;
      final calls = <String, String?>{};
      final api = Mwapi(
        MockClient((request) async {
          calls[request.url.origin] = request.headers['Authorization'];
          if (request.url.path.endsWith('/images/generations')) {
            return http.Response(
              '{"data":[{"url":"https://gateway.example.com/redirect"}]}',
              200,
            );
          }
          if (request.url.path == '/redirect') {
            expect(request.followRedirects, isFalse);
            return http.Response(
              '',
              302,
              headers: {'location': 'https://files.example.com/pixel.png'},
            );
          }
          return http.Response.bytes(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
            ),
            200,
          );
        }),
        'example-gateway-key',
        gateway: gateway,
      );
      expect(
        (await api.image('gpt-image-test', 'a pixel')).attachment,
        isNotNull,
      );
      expect(
        calls['https://gateway.example.com'],
        'Bearer example-gateway-key',
      );
      expect(calls.containsKey('https://files.example.com'), isTrue);
      expect(calls['https://files.example.com'], isNull);
    },
  );

  testWidgets(
    'setup defaults to MWAPI and custom URL entry saves only the chosen connection',
    (tester) async {
      Gateway? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: KeyForm((name, key, gateway) async => saved = gateway),
        ),
      );
      expect(find.text('MWAPI (افتراضي)'), findsOneWidget);
      await tester.tap(find.text('MWAPI (افتراضي)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('بوابة مخصصة / Sub2API').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Base URL'),
        'https://custom.example.com/v1',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'API Key'),
        'example-custom-key',
      );
      await tester.ensureVisible(find.text('حفظ ومتابعة'));
      await tester.tap(find.text('حفظ ومتابعة'));
      await tester.pumpAndSettle();
      expect(saved?.baseUrl, 'https://custom.example.com/v1');
      expect(saved?.protocol, GatewayProtocol.sub2api);
    },
  );
}
