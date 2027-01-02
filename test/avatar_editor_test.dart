import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/widgets/avatar_editor.dart';
import 'package:provider/provider.dart';

class _FakeApi extends NerdzApi {
  int removed = 0;
  int? removedFrom;
  int refreshed = 0;

  @override
  Future<void> removeAvatar({int? project}) async {
    removed++;
    removedFrom = project;
  }

  @override
  Future<UserProfile> me() async {
    refreshed++;
    return UserProfile.fromJson({'info': <String, Object>{}, 'personal': <String, Object>{}});
  }
}

Info _projectInfo(String image) => Info.fromJson({'id': 7, 'name': 'compilers', 'type': 'project', 'image': image});

Info _info(String image) => Info.fromJson({'id': 1, 'name': 'tester', 'username': 'tester', 'image': image});

void main() {
  Future<_FakeApi> pump(WidgetTester tester, Info info, {Future<void> Function()? onChanged}) async {
    final api = _FakeApi();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<NerdzApi>.value(value: api),
          ChangeNotifierProvider(create: (_) => AppState(api)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: AvatarEditor(info: info, onChanged: onChanged),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(AvatarEditor));
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('removes the picture, then loads the user again', (tester) async {
    var changed = 0;
    final api = await pump(tester, _info(''), onChanged: () async => changed++);
    expect(find.text('Change picture'), findsOneWidget);
    await tester.tap(find.text('Remove picture'));
    await tester.pumpAndSettle();
    expect((api.removed, api.removedFrom, api.refreshed, changed), (1, null, 1, 1));
  });

  testWidgets('removes the picture of a project, not the one of the user', (tester) async {
    var changed = 0;
    final api = await pump(tester, _projectInfo('https://example.com/a.png'), onChanged: () async => changed++);
    await tester.tap(find.text('Remove picture'));
    await tester.pumpAndSettle();
    expect((api.removed, api.removedFrom, api.refreshed, changed), (1, 7, 0, 1));
  });

  testWidgets('a project without a picture has none to remove', (tester) async {
    await pump(tester, _projectInfo(''));
    expect(find.text('Change picture'), findsOneWidget);
    expect(find.text('Remove picture'), findsNothing);
  });
}
