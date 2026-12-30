import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/ui/account_settings_page.dart';
import 'package:nerdz/ui/composer_page.dart';
import 'package:nerdz/ui/directory_page.dart';
import 'package:nerdz/ui/project_form_page.dart';
import 'package:nerdz/widgets/post_card.dart';
import 'package:nerdz/widgets/post_extras.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

Map<String, dynamic> _info(int id, String username, {String type = 'user'}) => {
  'id': id,
  'name': username,
  'username': username,
  'website': '',
  'image': '',
  'closed': false,
  'type': type,
};

Post _post({bool closed = false, int revisions = 0}) => Post.fromJson({
  'hpid': 8,
  'pid': 4,
  'message': 'the current text',
  'time': '2026-12-13T08:10:00Z',
  'from': _info(1, 'tester'),
  'to': _info(1, 'tester'),
  'type': 'user',
  'canComment': !closed,
  'canDelete': true,
  'canEdit': true,
  'closed': closed,
  'revisions': revisions,
  'rate': 1,
});

/// Records what the pages ask, and answers like the API.
class _FakeApi extends NerdzApi {
  final calls = <String>[];
  final sent = <Object>[];

  @override
  Future<UserProfile> me() async => UserProfile.fromJson({'info': _info(1, 'tester'), 'personal': <String, Object>{}});

  @override
  Future<Settings> settings() async {
    calls.add('settings');
    return Settings.fromJson({
      'name': 'Paolo',
      'surname': 'Galeone',
      'birthDate': '1990-02-28',
      'timezone': 'Europe/Rome',
      // the posts in Italian, the menus of the website in English
      'lang': 'it',
      'boardLang': 'en',
      'viewonline': true,
      'biography': 'old bio',
      'interests': ['go'],
      'languages': ['en', 'it'],
      'timezones': ['UTC', 'Europe/Rome'],
    });
  }

  @override
  Future<Settings> updateSettings(Map<String, Object> changes) async {
    calls.add('updateSettings');
    sent.add(changes);
    return await settings();
  }

  @override
  Future<Post> newPost(BoardType type, int boardId, String message, {String? lang, bool news = false}) async {
    calls.add('newPost');
    sent.add({'board': boardId, 'message': message, 'lang': ?lang, 'news': news});
    return _post();
  }

  @override
  Future<List<UserProfile>> usersDirectory({String order = 'name', int offset = 0, int n = 30}) async {
    calls.add('users $order $offset');
    if (offset > 0) return [];
    return [
      for (var i = 0; i < 3; i++)
        UserProfile.fromJson({'info': _info(i + 1, '$order$i'), 'personal': <String, Object>{}}),
    ];
  }

  @override
  Future<Trends> trends() async => Trends.fromJson({
    'popular': [
      {'tag': '#nerdz', 'posts': 12},
    ],
    'newest': [
      {'tag': '#flutter', 'time': DateTime.now().toIso8601String()},
    ],
  });

  @override
  Future<ProjectProfile> createProject(Map<String, Object> fields) async {
    calls.add('createProject');
    sent.add(fields);
    return ProjectProfile.fromJson({'info': _info(9, 'New', type: 'project')});
  }

  @override
  Future<Post> close(Post p, bool closed) async {
    calls.add('close $closed');
    return Post.fromJson({..._post().toJsonForTests(), 'closed': closed, 'canComment': !closed});
  }

  @override
  Future<List<Revision>> postRevisions(Post p) async => [
    Revision(1, 'the original text', DateTime(2026, 12)),
    Revision(2, 'the second text', DateTime(2026, 12, 2)),
  ];

  @override
  Future<List<Vote>> postVotes(Post p) async => [
    Vote(Info.fromJson(_info(3, 'mitchell')), -1),
    Vote(Info.fromJson(_info(4, 'Gaben')), 1),
  ];
}

extension on Post {
  Map<String, dynamic> toJsonForTests() => {
    'hpid': hpid,
    'pid': pid,
    'message': message,
    'time': time.toIso8601String(),
    'from': _info(from.id, from.username),
    'to': _info(to.id, to.username),
    'type': 'user',
    'canDelete': canDelete,
    'canEdit': canEdit,
    'revisions': revisions,
  };
}

Future<(_FakeApi, AppState)> _pump(WidgetTester tester, Widget home) async {
  final api = _FakeApi();
  final app = AppState(api)..me = await api.me();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<NerdzApi>.value(value: api),
        ChangeNotifierProvider<AppState>.value(value: app),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: home),
    ),
  );
  await tester.pumpAndSettle();
  return (api, app);
}

/// The links that leave the app.
class _FakeBrowser extends UrlLauncherPlatform {
  final opened = <String>[];
  bool broken = false;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    if (broken) throw Exception('no browser');
    opened.add(url);
    return true;
  }
}

/// A page opened by a button, so that it can pop.
Widget _opener(Widget page) => Builder(
  builder: (context) => Scaffold(
    body: TextButton(
      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
      child: const Text('open'),
    ),
  ),
);

void main() {
  testWidgets('the settings send only what changed', (tester) async {
    final (api, _) = await _pump(tester, _opener(const AccountSettingsPage()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('old bio'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('setting-biography')), 'new bio');
    await tester.enterText(find.byKey(const ValueKey('setting-interest')), 'Postgres');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Closed board'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Closed board'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(api.sent, [
      {
        'closed': true,
        'biography': 'new bio',
        'interests': ['go', 'Postgres'],
      },
    ]);
    // saved: the page is closed
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('leaving the settings with changes asks to discard them', (tester) async {
    final (api, _) = await _pump(tester, _opener(const AccountSettingsPage()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('setting-name')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byKey(const ValueKey('setting-name')), 'Pablo');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard the changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(api.calls, isNot(contains('updateSettings')));
  });

  testWidgets('a new post on the own board can be news, in a language', (tester) async {
    final (api, _) = await _pump(tester, _opener(const ComposerPage.newPost()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // the default language of the user's posts
    expect(find.text('Italiano'), findsOneWidget);
    await tester.tap(find.text('Italiano'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'News'));
    await tester.enterText(find.byType(TextField).first, 'breaking');
    await tester.tap(find.widgetWithText(FilledButton, 'Post'));
    await tester.pumpAndSettle();
    expect(api.sent, [
      {'board': 1, 'message': 'breaking', 'lang': 'en', 'news': true},
    ]);
  });

  testWidgets("a post on someone else's board can't be news", (tester) async {
    await _pump(tester, ComposerPage.newPost(board: Info.fromJson(_info(3, 'mitchell'))));
    expect(find.widgetWithText(FilterChip, 'News'), findsNothing);
    expect(find.text('Italiano'), findsOneWidget);
  });

  testWidgets('a bug can become an issue on GitHub, in the browser', (tester) async {
    final browser = _FakeBrowser();
    UrlLauncherPlatform.instance = browser;
    final board = Info.fromJson(_info(106, issueBoard, type: 'project'));
    final page = ComposerPage.newPost(boardType: BoardType.project, board: board);
    await _pump(tester, _opener(page));
    const text = 'the **search** & the #tags: 100% broken';
    for (final issue in [false, true]) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      if (issue) await tester.tap(find.widgetWithText(FilterChip, 'Open an issue on GitHub'));
      await tester.enterText(find.byType(TextField).first, text);
      await tester.tap(find.widgetWithText(FilledButton, 'Post'));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
      expect(browser.opened, hasLength(issue ? 1 : 0));
    }
    final url = Uri.parse(browser.opened.single);
    expect(url.replace(query: '').toString(), 'https://github.com/nerdzeu/nerdz-app/issues/new?');
    expect(url.queryParameters['title'], 'the current text');
    expect(url.queryParameters['body'], '${webUrlOf(_post())}\n\n$text');
  });

  testWidgets('without a browser the page of a sent post closes', (tester) async {
    UrlLauncherPlatform.instance = _FakeBrowser()..broken = true;
    final board = Info.fromJson(_info(106, issueBoard, type: 'project'));
    await _pump(tester, _opener(ComposerPage.newPost(boardType: BoardType.project, board: board)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Open an issue on GitHub'));
    await tester.enterText(find.byType(TextField).first, 'a bug');
    await tester.tap(find.widgetWithText(FilledButton, 'Post'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('no issues from the other projects', (tester) async {
    // NERDZilla has the bugs of the website
    for (final name in ['compilers', 'NERDZilla']) {
      final board = Info.fromJson(_info(5, name, type: 'project'));
      await _pump(tester, ComposerPage.newPost(key: ValueKey(name), boardType: BoardType.project, board: board));
      expect(find.text('Open an issue on GitHub'), findsNothing);
    }
  });

  test('a long bug is cut to an address GitHub takes', () {
    for (final char in ['a', 'è', '🐛']) {
      final url = issueUrlOf(_post(), char * 20000);
      expect(url.length, lessThan(8000));
      expect(Uri.parse(url).queryParameters['body'], endsWith('$char…'));
    }
  });

  testWidgets('the directory loads pages and changes order', (tester) async {
    final (api, _) = await _pump(tester, DirectoryPage.users());
    expect(find.text('name0'), findsWidgets);
    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Newest first'));
    await tester.pumpAndSettle();
    expect(find.text('name0'), findsNothing);
    expect(find.text('newest0'), findsWidgets);
    expect(api.calls.first, 'users name 0');
    expect(api.calls, contains('users newest 0'));
  });

  testWidgets('the trends search their tag', (tester) async {
    String? tag;
    bool? projects;
    await _pump(
      tester,
      Scaffold(
        body: Discover(onTag: (t) => tag = t, onBrowse: (p) => projects = p),
      ),
    );
    await tester.tap(find.text('#nerdz · 12'));
    expect(tag, 'nerdz');
    expect(find.textContaining('#flutter'), findsOneWidget);
    await tester.tap(find.text('All projects'));
    expect(projects, isTrue);
  });

  testWidgets('a new project needs a description, then sends its fields', (tester) async {
    final (api, _) = await _pump(tester, _opener(const ProjectFormPage()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('project-name')), 'My project');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect(find.text('The description is required'), findsOneWidget);
    expect(api.calls, isEmpty);

    await tester.enterText(find.byType(TextField).at(1), 'About [b]it[/b]');
    final open = find.widgetWithText(SwitchListTile, 'Open');
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect(api.sent, [
      {
        'name': 'My project',
        'description': 'About [b]it[/b]',
        'goal': '',
        'website': '',
        'photo': '',
        'open': true,
        'visible': true,
        'private': false,
      },
    ]);
  });

  testWidgets('deleting a project asks to type its name', (tester) async {
    bool? deleted;
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => deleted = await confirmProjectDeletion(context, 'Ananas ♥'),
          child: const Text('delete'),
        ),
      ),
    );
    await tester.tap(find.text('delete'));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'Delete');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('project-delete-name')), 'Ananas');
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('project-delete-name')), 'Ananas ♥');
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
  });

  testWidgets('a post can be closed, its history and its votes shown', (tester) async {
    final post = _post(revisions: 2);
    final (api, _) = await _pump(
      tester,
      Scaffold(
        body: ListView(children: [PostCard(post: post, full: true)]),
      ),
    );

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close comments'));
    await tester.pumpAndSettle();
    expect(api.calls, ['close true']);
    expect((post.closed, post.canComment), (true, false));
    expect(find.byTooltip('Comments are closed'), findsOneWidget);

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Reopen comments'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tester.tap(find.text('edited'));
    await tester.pumpAndSettle();
    expect(find.text('Current version'), findsOneWidget);
    expect(find.textContaining('Original'), findsOneWidget);
    expect(find.textContaining('Version 2'), findsOneWidget);
    // the newest first
    expect(
      tester.getTopLeft(find.textContaining('Version 2')).dy,
      lessThan(tester.getTopLeft(find.textContaining('Original')).dy),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Who voted'));
    await tester.pumpAndSettle();
    expect(find.byType(VotesList), findsOneWidget);
    expect(find.text('1 up · 1 down'), findsOneWidget);
    // the upvotes first
    expect(tester.getTopLeft(find.text('Gaben')).dy, lessThan(tester.getTopLeft(find.text('mitchell')).dy));
  });
}
