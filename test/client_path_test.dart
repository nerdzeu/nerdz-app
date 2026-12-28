import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nerdz/api/auth.dart';
import 'package:nerdz/api/client.dart';

class _NoStore extends TokenStore {
  @override
  Future<void> write(Tokens? tokens) async {}
}

void main() {
  test('a name is one segment of the path, whatever it contains', () async {
    final paths = <String>[];
    final api = NerdzApi(
      store: _NoStore(),
      client: MockClient((r) async {
        paths.add('${r.url}'.split('/v1').last);
        return http.Response(jsonEncode({'success': true, 'data': <Object>[]}), 200);
      }),
    );
    await api.setTokens(Tokens('a', 'r', DateTime(2099)));

    for (final name in ['bob', 12, '../me/pms/12', 'who?', 'a/b', 'c#']) {
      await expectLater(api.user(name), throwsA(isA<ApiException>()));
      await expectLater(api.project(name), throwsA(isA<ApiException>()));
    }
    await api.userList(12, 'following/users');
    await api.projectList('a/b', 'members');

    expect(paths, [
      for (final s in ['bob', '12', '..%2Fme%2Fpms%2F12', 'who%3F', 'a%2Fb', 'c%23']) ...['/users/$s', '/projects/$s'],
      '/users/12/following/users',
      '/projects/a%2Fb/members',
    ]);
  });
}
