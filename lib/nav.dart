import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/config.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/linux_video.dart';
import 'package:nerdz/state/page_spec.dart';
import 'package:nerdz/state/release.dart';
import 'package:nerdz/ui/conversation_page.dart';
import 'package:nerdz/ui/post_page.dart';
import 'package:nerdz/ui/video_page.dart';
import 'package:nerdz/widgets/codecs_bar.dart';
import 'package:nerdz/widgets/media_window.dart';
import 'package:nerdz/widgets/user_image.dart';
import 'package:nerdz/widgets/video_player.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

final navigatorKey = GlobalKey<NavigatorState>();

/// The routes of [navigatorKey]'s navigator.
final rootRoutes = RouteStack();

/// Opens [page] on top of the one of [context]: in the wide layout, in its column.
Future<T?> push<T>(BuildContext context, Widget page, {String? name}) => _push(
  context,
  MaterialPageRoute(
    builder: (_) => page,
    settings: RouteSettings(name: name),
  ),
);

/// Pushes [route]. A page with a name (what it shows: a post, a conversation) is not opened on
/// top of itself: back leads to the page before it, not to a copy.
Future<T?> _push<T>(BuildContext context, Route<T> route) {
  final nav = Navigator.of(context);
  final name = route.settings.name;
  if (name != null && _top(nav) == name) return Future<T?>.value();
  return nav.push<T>(route);
}

/// The name of the page on top (popUntil with a predicate that is true at once pops nothing).
String? _top(NavigatorState nav) {
  String? name;
  nav.popUntil((route) {
    name = route.settings.name;
    return true;
  });
  return name;
}

/// The columns, when the window is wide.
Deck? deckOf(BuildContext context) => isWide(context) ? context.read<Deck?>() : null;

/// Opens the page of [spec] ([page] when it is given, to build it from what is already loaded):
/// on top of the others, or as a column in the wide layout. [onExisting] gets the state of the
/// page when a column shows it already.
Future<T?> open<T>(BuildContext context, PageSpec spec, {KeyedPage? page, void Function(Object? state)? onExisting}) {
  final deck = deckOf(context);
  if (deck == null) return _push<T>(context, SpecRoute<T>(spec, page ?? spec.build));
  return deck.open<T>(spec, page: page, from: ColumnScope.read(context)?.column, onExisting: onExisting);
}

/// Leaves the page of [context], when what it shows is gone or done: back to the one before, or
/// closes its column.
void leavePage(BuildContext context, [Object? result]) {
  final nav = Navigator.of(context);
  final scope = ColumnScope.read(context);
  if (scope?.column case final column? when !nav.canPop()) {
    scope!.deck.close(column, result);
  } else {
    nav.pop(result);
  }
}

void openUser(BuildContext context, Object idOrName) => open<void>(context, PageSpec.user(idOrName));

void openProject(BuildContext context, Object idOrName) => open<void>(context, PageSpec.project(idOrName));

PageSpec postSpec(Post post) => PageSpec.post(post.type, post.to.id, post.pid, label: post.to.handle);

void openPost(BuildContext context, Post post, {bool focusComment = false}) => open<void>(
  context,
  postSpec(post),
  page: (key) => PostPage(key: key, post: post, focusComment: focusComment),
);

/// What a notification is about, in the page of a post: a comment, by its [hcid], or by when it was
/// written (or last extended) and its author (an id, or a name); the post itself without them.
class PostFocus {
  const new({this.at, this.from, this.fromName, this.hcid, this.votes = false});

  final DateTime? at;
  final int? from;
  final String? fromName;
  final int? hcid;

  /// Show who voted it.
  final bool votes;
}

/// Opens a post by reference. [boardName] names its page when [board] is an id. The page shows
/// [focus].
void openPostRef(BuildContext context, BoardType type, Object board, int pid, {String? boardName, PostFocus? focus}) =>
    open<void>(
      context,
      PageSpec.post(type, board, pid, label: boardName ?? ''),
      page: (key) => PostPage.ref(key: key, type: type, board: board, pid: pid, focus: focus),
      onExisting: (state) {
        if (focus != null && state is CommentFocus) state.focusOn(focus);
      },
    );

void openHashtag(BuildContext context, String tag) => open<void>(context, PageSpec.search('#$tag'));

Future<void> openConversation(BuildContext context, Info user) => open<void>(
  context,
  PageSpec.conversation(user),
  page: (key) => ConversationPage(key: key, other: user),
);

/// NERDZ links are opened in the app: /user. /user.12 /project: /project:12
bool _openInternal(BuildContext context, Uri uri) {
  final site = Uri.parse(Config.siteUrl);
  final host = uri.host.toLowerCase();
  final isNerdz = host == site.host.toLowerCase() || host == 'nerdz.eu' || host.endsWith('.nerdz.eu');
  if (!isNerdz || uri.pathSegments.length != 1) return false;
  // already decoded: decoding again changes "%25" and throws on a lone "%"
  final seg = uri.pathSegments.first;
  final user = RegExp(r'^(.+)\.(\d+)?$').firstMatch(seg);
  if (user != null) {
    final pid = int.tryParse(user[2] ?? '');
    pid == null ? openUser(context, user[1]!) : openPostRef(context, BoardType.user, user[1]!, pid);
    return true;
  }
  final project = RegExp(r'^(.+):(\d+)?$').firstMatch(seg);
  if (project != null) {
    final pid = int.tryParse(project[2] ?? '');
    pid == null ? openProject(context, project[1]!) : openPostRef(context, BoardType.project, project[1]!, pid);
    return true;
  }
  return false;
}

const _openableSchemes = {'http', 'https', 'mailto'};

/// The videos of the media host are WebM: the players of Android and of Linux (LinuxVideoPlayer)
/// read them, not the one of iOS. Elsewhere they play in the browser.
bool get playsVideos => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.linux => true,
  _ => false,
};

/// Whether the app plays the video at [url]. The files of the other hosts are mostly H.264: on Linux
/// it takes plugins of GStreamer that may not be installed. Without them they open in the browser,
/// and [codecsNotice] says why.
Future<bool> playsVideo(String url) async {
  if (mediaVideoId(url) != null) return playsVideos;
  if (!playsVideos || !isVideoFile(url)) return false;
  if (defaultTargetPlatform != TargetPlatform.linux || await LinuxVideoPlayer.playsFiles()) return true;
  await codecsNotice.show();
  return false;
}

/// Opens a link: what is on NERDZ in the app (a video file too, of any host, unless [inBrowser]),
/// the rest in the browser.
Future<void> openUrl(BuildContext context, String url, {bool inBrowser = false}) async {
  var u = url.trim();
  if (!u.contains('://')) u = 'https://$u';
  final uri = Uri.tryParse(u);
  // links come from what users write: only web pages and mail, not the deep links of other apps
  // (intent:, file:, myapp://...) that a link text could hide
  if (uri == null || !_openableSchemes.contains(uri.scheme.toLowerCase())) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cannot open $url')));
    return;
  }
  final inApp = !inBrowser && await playsVideo(u);
  if (!context.mounted) return;
  if (inApp) {
    if (isWide(context)) {
      await showVideoWindow(context, u);
      return;
    }
    await push<void>(context, VideoPage(url: u));
    return;
  }
  if (_openInternal(context, uri)) return;
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cannot open $url')));
  }
}

/// The project where the users write the bugs of the app. Those of the website go to NERDZilla.
const issueBoard = 'NERDZillaMobile';

bool isIssueBoard(Info? board) => board != null && board.isProject && board.name == issueBoard;

/// The form of a new issue of the app on GitHub, filled in with the post [p], written as [message]:
/// who opens it sends it with their own GitHub account.
String issueUrlOf(Post p, String message) {
  // GitHub refuses the addresses longer than about 8 KB: how long the text can be, once encoded
  const max = 6000;
  final body = StringBuffer();
  var length = 0;
  for (final rune in message.runes) {
    final char = String.fromCharCode(rune);
    length += Uri.encodeComponent(char).length;
    if (length > max) {
      body.write('…');
      break;
    }
    body.write(char);
  }
  // the post first: a text that is cut can leave a block of code open
  return '${Release.repoUrl}/issues/new?title=${Uri.encodeComponent(plainText(p.message, max: 120))}'
      '&body=${Uri.encodeComponent('${webUrlOf(p)}\n\n$body')}';
}

/// The web address of a post, for sharing.
String webUrlOf(Post p) {
  final board = Uri.encodeComponent(p.to.handle);
  return '${Config.siteUrl}/$board${p.isProject ? ':' : '.'}${p.pid}';
}

String webUrlOfBoard(Info info) => '${Config.siteUrl}/${Uri.encodeComponent(info.handle)}${info.isProject ? ':' : '.'}';

void openImage(BuildContext context, String url) {
  if (isWide(context)) {
    showImageWindow(context, url);
    return;
  }
  push<void>(
    context,
    Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [IconButton(icon: const Icon(Icons.open_in_browser), onPressed: () => openUrl(context, url))],
      ),
      body: InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: UserImage(
            url,
            placeholder: (_) => const CircularProgressIndicator(),
            error: (_) => const Icon(Icons.broken_image_outlined, color: Colors.white, size: 64),
          ),
        ),
      ),
    ),
  );
}
