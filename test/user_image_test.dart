import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/auth.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/widgets/message_view.dart';
import 'package:provider/provider.dart';

const _image = 'http://example.com/a.png?x=1&y=2';
const _proxied = 'https://media.nerdz.eu/camo/00/11';

class _NoStore extends TokenStore {
  @override
  Future<void> write(Tokens? tokens) async {}
}

/// The API, that answers [asked] with [status].
class _Server {
  final asked = <String>[];
  int status = 200;

  Future<NerdzApi> api() async {
    final api = NerdzApi(
      store: _NoStore(),
      client: MockClient((r) async {
        expect(r.url.path, '/v1/images/proxy');
        asked.add(r.url.queryParameters['url']!);
        return http.Response(
          jsonEncode({
            'success': status == 200,
            'data': {'url': _proxied},
          }),
          status,
        );
      }),
    );
    await api.setTokens(Tokens('a', 'r', DateTime(2099)));
    return api;
  }
}

Future<void> _show(WidgetTester tester, NerdzApi api) => tester.pumpWidget(
  Provider<NerdzApi>.value(
    value: api,
    child: const MaterialApp(home: Scaffold(body: MessageView('[img]$_image[/img]'))),
  ),
);

Iterable<String> _loaded(WidgetTester tester) =>
    tester.widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage)).map((i) => i.imageUrl);

void main() {
  test('the address of an image is asked once', () async {
    final server = _Server();
    final api = await server.api();
    expect(api.knownImageUrl(_image), isNull);
    expect(await Future.wait([api.imageUrl(_image), api.imageUrl(_image)]), [_proxied, _proxied]);
    expect(await api.imageUrl(_image), _proxied);
    expect(api.knownImageUrl(_image), _proxied);
    expect(server.asked, [_image]);
  });

  test('a failure is asked again', () async {
    final server = _Server()..status = 503;
    final api = await server.api();
    await expectLater(api.imageUrl(_image), throwsA(isA<ApiException>()));
    server.status = 200;
    expect(await api.imageUrl(_image), _proxied);
  });

  test('only the images of NERDZ and of Gravatar need no answer', () async {
    final api = await _Server().api();
    for (final own in [
      'https://i.nerdz.eu/aB3xK9q.webp',
      'https://www.nerdz.eu/static/a.png',
      'https://www.gravatar.com/avatar/0?s=96',
    ]) {
      expect(api.knownImageUrl(own), own);
    }
    for (final other in [
      'http://i.nerdz.eu/aB3xK9q.webp',
      'https://i.nerdz.eu.evil.test/a.png',
      'https://i.nerdz.eu@evil.test/a.png',
      'https://i.nerdz.eu:8443/a.png',
      'https://evilgravatar.com/a.png',
      'http://www.gravatar.com/avatar/0',
    ]) {
      expect(api.knownImageUrl(other), isNull, reason: other);
    }
  });

  testWidgets('an image of a message loads through the proxy', (tester) async {
    final server = _Server();
    await _show(tester, await server.api());
    expect(_loaded(tester), isEmpty);
    await tester.pump();
    await tester.pump();
    expect(server.asked, [_image]);
    expect(_loaded(tester), [_proxied]);
  });

  testWidgets('without the proxy it is a link, never loaded from its host', (tester) async {
    await _show(tester, await (_Server()..status = 503).api());
    await tester.pump();
    await tester.pump();
    expect(_loaded(tester), isEmpty);
    expect(find.text(_image), findsOneWidget);
  });
}
