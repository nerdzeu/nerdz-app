import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:nerdz/api/auth.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/config.dart';
import 'package:nerdz/state/push_device.dart';

/// The reasons of a report (POST /me/reports), with their labels.
const reportReasons = {
  'child_safety': 'Child sexual abuse or exploitation',
  'illegal': 'Other illegal content',
  'harassment': 'Harassment or hate',
  'spam': 'Spam',
  'other': 'Something else',
};

class ApiException implements Exception {
  new(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

/// Raised when the session is gone (refresh failed): the user must log in again.
class UnauthorizedException extends ApiException {
  new() : super(401, 'Your session expired, please log in again');
}

/// Client of the NERDZ API (v1). Refreshes the access token when needed.
class NerdzApi {
  new({http.Client? client, TokenStore? store})
    : _http = client ?? http.Client(),
      _oauth = OAuth(client),
      _store = store ?? TokenStore();

  final http.Client _http;
  final OAuth _oauth;
  final TokenStore _store;
  Tokens? _tokens;
  Future<Tokens>? _refreshing;

  /// Called when the session cannot be restored.
  void Function()? onUnauthorized;

  Tokens? get tokens => _tokens;
  bool get loggedIn => _tokens != null;

  Future<void> setTokens(Tokens? tokens) async {
    _tokens = tokens;
    await _store.write(tokens);
  }

  Future<bool> restore() async {
    _tokens = await _store.read();
    return _tokens != null;
  }

  Future<Tokens> login() async {
    final tokens = await _oauth.login();
    await setTokens(tokens);
    return tokens;
  }

  /// Forgets the tokens, and revokes them on the server: without a connection, only here.
  Future<void> logout() async {
    final t = _tokens;
    await setTokens(null);
    if (t != null) await _oauth.revoke(t);
  }

  /// A valid access token, refreshed if expired.
  Future<String> accessToken() async {
    final t = _tokens;
    if (t == null) throw UnauthorizedException();
    if (!t.expired) return t.accessToken;
    return (await _refresh()).accessToken;
  }

  Future<Tokens> _refresh() {
    return _refreshing ??= () async {
      try {
        final t = _tokens;
        // expired and nothing to refresh it with: logged out, like a refused refresh
        if (t == null || t.refreshToken.isEmpty) throw AuthException('No refresh token');
        final fresh = await _oauth.refresh(t.refreshToken);
        await setTokens(fresh);
        return fresh;
      } on AuthException {
        await setTokens(null);
        onUnauthorized?.call();
        throw UnauthorizedException();
      } finally {
        _refreshing = null;
      }
    }();
  }

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final q = <String, String>{};
    query?.forEach((k, v) {
      if (v != null && v != false && '$v'.isNotEmpty) q[k] = '$v';
    });
    return Uri.parse('${Config.apiBase}$path').replace(queryParameters: q.isEmpty ? null : q);
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
    bool retry = true,
  }) async {
    final token = await accessToken();
    final request = http.Request(method, _uri(path, query));
    request.headers['Authorization'] = 'Bearer $token';
    request.headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await http.Response.fromStream(await _http.send(request).timeout(const Duration(seconds: 30)));
    // the media host has no messages, and does not name their format
    if (path != '/media' && !path.startsWith('/media/')) MessageFormat.observe(response.statusCode, response.headers);
    if (response.statusCode == 401 && retry) {
      // the token may have been revoked or expired early: refresh once
      await _refresh();
      return await _send(method, path, query: query, body: body, retry: false);
    }
    return _parse(response);
  }

  /// The data of an answer of the API (and of the media host, that answers the same way).
  dynamic _parse(http.Response response) {
    dynamic json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on Object catch (_) {
      throw ApiException(response.statusCode, response.body.isEmpty ? 'Error ${response.statusCode}' : response.body);
    }
    if (json is Map<String, dynamic> && json.containsKey('success')) {
      if (json['success'] != true) {
        final msg = '${json['humanMessage'] ?? json['message'] ?? 'Error'}';
        throw ApiException(response.statusCode, _humanError(msg));
      }
      return json['data'];
    }
    if (response.statusCode >= 400) throw ApiException(response.statusCode, '$json');
    return json;
  }

  /// Turns the database errors raised by the triggers in something readable.
  static String _humanError(String msg) {
    const known = {
      'FLOOD': 'You are posting too fast, wait a few seconds',
      'NO_EMPTY_MESSAGE': 'The message is empty',
      'CANT_PM_YOURSELF': "You can't send a message to yourself",
      'CLOSED_PROJECT': 'This project is closed',
      'CLOSED_POST': 'This post is closed',
      'YOU_HAVE_BEEN_BLACKLISTED': 'This user blacklisted you',
      'YOU_BLACKLISTED_THIS_USER': 'You blacklisted this user',
    };
    for (final e in known.entries) {
      if (msg.contains(e.key)) return e.value;
    }
    return msg;
  }

  Future<dynamic> get(String path, [Map<String, dynamic>? query]) => _send('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body]) => _send('POST', path, body: body ?? {});
  Future<dynamic> put(String path, Object body) => _send('PUT', path, body: body);
  Future<dynamic> delete(String path, [Object? body]) => _send('DELETE', path, body: body);

  static Map<String, dynamic> _obj(dynamic data) =>
      data is Map<String, dynamic> ? data : throw ApiException(0, 'Unexpected answer from the server');

  static List<T> _list<T>(dynamic data, T Function(Map<String, dynamic>) f) =>
      ((data as List?) ?? []).whereType<Map<String, dynamic>>().map(f).toList();

  // ---- users ------------------------------------------------------------------------------

  Future<UserProfile> me() async => UserProfile.fromJson(_obj(await get('/me')));

  /// An id or a name as one segment of a path: the names come from what users write (mentions,
  /// links), and "../me/pms/12" would be the path of another request.
  static String _segment(Object idOrName) => Uri.encodeComponent('$idOrName');

  /// [id] is a numeric id or a username.
  Future<UserProfile> user(Object id) async => UserProfile.fromJson(_obj(await get('/users/${_segment(id)}')));

  Future<List<Info>> userList(Object id, String what) async {
    final data = await get('/users/${_segment(id)}/$what');
    return _list(data, (j) => Info.fromJson(j['info'] as Map<String, dynamic>? ?? j));
  }

  Future<void> follow(int userId, bool follow) =>
      follow ? post('/me/following/users/$userId') : delete('/me/following/users/$userId');

  Future<void> blacklist(int userId, bool add, [String motivation = '']) =>
      add ? post('/me/blacklist/$userId', {'message': motivation}) : delete('/me/blacklist/$userId');

  Future<void> whitelist(int userId, bool add) => add ? post('/me/whitelist/$userId') : delete('/me/whitelist/$userId');

  /// The users the current user blacklisted ([what] blacklist) or whitelisted (whitelist).
  Future<List<Info>> myList(String what) async =>
      _list(await get('/me/$what'), (j) => Info.fromJson(j['info'] as Map<String, dynamic>? ?? j));

  /// The preferences of the current user.
  Future<Settings> settings() async => Settings.fromJson(_obj(await get('/me/settings')));

  /// Saves [changes] (the fields of [Settings.toJson] to change) and returns the settings.
  Future<Settings> updateSettings(Map<String, Object> changes) async =>
      Settings.fromJson(_obj(await put('/me/settings', changes)));

  /// All the users, a page at a time: [order] is name, newest or last (seen).
  Future<List<UserProfile>> usersDirectory({String order = 'name', int offset = 0, int n = 30}) async =>
      _list(await get('/search/users', {'order': order, 'offset': offset, 'n': n}), UserProfile.fromJson);

  // ---- projects ---------------------------------------------------------------------------

  Future<ProjectProfile> project(Object id) async =>
      ProjectProfile.fromJson(_obj(await get('/projects/${_segment(id)}')));

  Future<List<Info>> projectList(Object id, String what) async {
    final data = await get('/projects/${_segment(id)}/$what');
    return _list(data, (j) => Info.fromJson(j['info'] as Map<String, dynamic>? ?? j));
  }

  Future<List<Info>> followedProjects() async {
    final data = await get('/me/following/projects');
    return _list(data, (j) => Info.fromJson(j['info'] as Map<String, dynamic>? ?? j));
  }

  Future<void> followProject(int projectId, bool follow) =>
      follow ? post('/me/following/projects/$projectId') : delete('/me/following/projects/$projectId');

  /// All the projects the user can see, a page at a time: [order] is name or newest.
  Future<List<ProjectProfile>> projectsDirectory({String order = 'name', int offset = 0, int n = 30}) async =>
      _list(await get('/search/projects', {'order': order, 'offset': offset, 'n': n}), ProjectProfile.fromJson);

  /// Creates a project owned by the current user: [fields] has name, description, goal,
  /// website, photo, private, open, visible.
  Future<ProjectProfile> createProject(Map<String, Object> fields) async =>
      ProjectProfile.fromJson(_obj(await post('/projects', fields)));

  /// Changes the [fields] of a project (not its name). Only the owner can.
  Future<ProjectProfile> updateProject(int id, Map<String, Object> fields) async =>
      ProjectProfile.fromJson(_obj(await put('/projects/$id', fields)));

  Future<void> deleteProject(int id) => delete('/projects/$id');

  /// Adds or removes a member of a project; returns the members. A member can remove itself.
  Future<List<Info>> setMember(int projectId, int userId, bool add) async {
    final data = add
        ? await post('/projects/$projectId/members/$userId')
        : await delete('/projects/$projectId/members/$userId');
    return _list(data, (j) => Info.fromJson(j['info'] as Map<String, dynamic>? ?? j));
  }

  // ---- posts ------------------------------------------------------------------------------

  static String boardPath(BoardType type, int id) => type == BoardType.project ? '/projects/$id' : '/users/$id';
  static String postPath(Post p) => '${boardPath(p.type, p.to.id)}/posts/${p.pid}';
  static String commentPath(Post p, Comment c) => '${postPath(p)}/comments/${c.hcid}';

  /// A message of the conversation with the user [other].
  static String pmPath(int other, int pmid) => '/me/pms/$other/$pmid';

  /// The home: posts from users and projects. [older] is the last post received.
  Future<List<Post>> home({Post? older, bool following = false, String? lang, int n = 20}) async {
    final data = await get('/me/home', {
      'n': n,
      'following': following ? '1' : null,
      'lang': lang,
      'older': older?.hpid,
      'olderType': older == null ? null : (older.isProject ? 'project' : 'user'),
    });
    return _list(data, Post.fromJson);
  }

  Future<List<Post>> boardPosts(BoardType type, int id, {Post? older, int n = 20}) async {
    final data = await get('${boardPath(type, id)}/posts', {'n': n, 'older': older?.hpid});
    return _list(data, Post.fromJson);
  }

  Future<Post> postOf(BoardType type, int boardId, int pid) async =>
      Post.fromJson(_obj(await get('${boardPath(type, boardId)}/posts/$pid')));

  /// Writes on a board: on the profile of [boardId] or in a project. [lang] is the language of
  /// the post (the user's default when null); [news] is kept on the user's own board, and in the
  /// projects of which the user is the owner or a member.
  Future<Post> newPost(BoardType type, int boardId, String message, {String? lang, bool news = false}) async =>
      Post.fromJson(
        _obj(
          await post('${boardPath(type, boardId)}/posts', {'message': message, 'lang': ?lang, if (news) 'news': true}),
        ),
      );

  Future<Post> editPost(Post p, String message) async =>
      Post.fromJson(_obj(await put(postPath(p), {'message': message})));

  Future<void> deletePost(Post p) => delete(postPath(p));

  Future<void> votePost(Post p, int vote) => post('${postPath(p)}/votes', {'vote': vote});

  Future<void> bookmark(Post p, bool add) =>
      add ? post('${postPath(p)}/bookmarks') : delete('${postPath(p)}/bookmarks');

  Future<void> lurk(Post p, bool add) => add ? post('${postPath(p)}/lurks') : delete('${postPath(p)}/lurks');

  /// Locking a post disables its notifications.
  Future<void> lock(Post p, bool add) => add ? post('${postPath(p)}/locks') : delete('${postPath(p)}/locks');

  /// Mutes [userId] on the post: their comments don't notify the current user anymore.
  Future<void> mute(Post p, int userId, bool add) =>
      add ? post('${postPath(p)}/locks/$userId') : delete('${postPath(p)}/locks/$userId');

  /// The users muted by the current user on the post.
  Future<List<Info>> mutedUsers(Post p) async => _list(await get('${postPath(p)}/mutes'), Info.fromJson);

  /// Closes the post (nobody can comment it) or opens it again; returns the post.
  Future<Post> close(Post p, bool closed) async =>
      Post.fromJson(_obj(closed ? await post('${postPath(p)}/close') : await delete('${postPath(p)}/close')));

  /// The earlier versions of the post, the oldest first.
  Future<List<Revision>> postRevisions(Post p) async => _list(await get('${postPath(p)}/revisions'), Revision.fromJson);

  Future<List<Vote>> postVotes(Post p) async =>
      _list(await get('${postPath(p)}/votes'), Vote.fromJson).where((v) => v.vote != 0).toList();

  /// Bookmarked posts with the time of the bookmark, the last bookmarked first.
  Future<List<(Post, DateTime)>> bookmarks({DateTime? before}) async {
    final data = await get('/me/bookmarks', {
      'n': 20,
      'before': before == null ? null : before.microsecondsSinceEpoch / 1e6,
    });
    return _list(
      data,
      (j) => (
        Post.fromJson(j['post'] as Map<String, dynamic>),
        DateTime.fromMicrosecondsSinceEpoch((((j['timestamp'] as num?) ?? 0) * 1e6).round()),
      ),
    );
  }

  // ---- comments ---------------------------------------------------------------------------

  /// The last [n] comments older than [older] (hcid), oldest first.
  Future<List<Comment>> comments(Post p, {int? older, int n = 20}) async {
    final data = await get('${postPath(p)}/comments', {'n': n, 'older': older});
    return _list(data, Comment.fromJson);
  }

  Future<Comment> newComment(Post p, String message) async =>
      Comment.fromJson(_obj(await post('${postPath(p)}/comments', {'message': message})));

  Future<Comment> editComment(Post p, Comment c, String message) async =>
      Comment.fromJson(_obj(await put(commentPath(p, c), {'message': message})));

  Future<void> deleteComment(Post p, Comment c) => delete(commentPath(p, c));

  Future<void> voteComment(Post p, Comment c, int vote) => post('${commentPath(p, c)}/votes', {'vote': vote});

  Future<List<Vote>> commentVotes(Post p, Comment c) async =>
      _list(await get('${commentPath(p, c)}/votes'), Vote.fromJson).where((v) => v.vote != 0).toList();

  /// The earlier versions of the comment, the oldest first.
  Future<List<Revision>> commentRevisions(Post p, Comment c) async =>
      _list(await get('${commentPath(p, c)}/revisions'), Revision.fromJson);

  // ---- private messages -------------------------------------------------------------------

  Future<List<Conversation>> conversations() async => _list(await get('/me/pms'), Conversation.fromJson);

  /// Messages exchanged with [other], newest first.
  Future<List<Pm>> conversation(int other, {int? older, int n = 30}) async =>
      _list(await get('/me/pms/$other', {'n': n, 'older': older}), Pm.fromJson);

  Future<Pm> sendPm(int other, String message) async =>
      Pm.fromJson(_obj(await post('/me/pms/$other', {'message': message})));

  Future<void> deleteConversation(int other) => delete('/me/pms/$other');

  Future<void> deletePm(int other, int pmid) => delete(pmPath(other, pmid));

  Future<void> votePm(int other, int pmid, int vote) => post('${pmPath(other, pmid)}/votes', {'vote': vote});

  // ---- notifications ----------------------------------------------------------------------

  Future<List<NotificationItem>> notifications({DateTime? before, bool unreadOnly = false, int n = 30}) async {
    final data = await get('/me/notifications', {
      'n': n,
      'unread': unreadOnly ? '1' : null,
      'before': before == null ? null : before.microsecondsSinceEpoch / 1e6,
    });
    return _list(data, NotificationItem.fromJson);
  }

  Future<Counts> counts() async => Counts.fromJson(_obj(await get('/me/notifications/count')));

  /// Marks one notification as read; the ones about the same post are read together.
  Future<Counts> markNotificationRead(NotificationItem n) async => Counts.fromJson(
    _obj(
      await post(
        '/me/notifications/read',
        n.isPost
            ? {'hpid': n.hpid, 'type': n.boardType == BoardType.project ? 'project' : 'user'}
            : {'type': n.type, 'from': n.fromId ?? 0, 'to': n.boardId},
      ),
    ),
  );

  Future<Counts> markRead({Post? post}) async => Counts.fromJson(
    _obj(
      await this.post(
        '/me/notifications/read',
        post == null ? {} : {'hpid': post.hpid, 'type': post.isProject ? 'project' : 'user'},
      ),
    ),
  );

  Future<void> registerDevice(PushDevice device) => post('/me/devices', device.toJson());

  /// The public key that signs the UnifiedPush messages of the API.
  Future<String> vapidKey() async => '${await get('/me/devices/vapid')}';

  /// Reports content to the administrators: [kind] is post, comment, user, project or pm;
  /// [target] the hpid, hcid, user or project id, or pmid; [project] for posts and comments of a
  /// project; [reason] one of [reportReasons].
  Future<void> report({
    required String kind,
    required int target,
    required String reason,
    bool project = false,
    String note = '',
  }) => post('/me/reports', {'kind': kind, 'target': target, 'project': project, 'reason': reason, 'note': note});

  Future<void> unregisterDevice(String token) => delete('/me/devices/${Uri.encodeComponent(token)}');

  /// The websocket URL of the notifications of the current user. The access token is not in it, or
  /// the logs of the server would have it: it goes among the protocols.
  Uri streamUri() {
    final base = Uri.parse(Config.apiBase);
    return base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws', path: '${base.path}/stream/me/notifications');
  }

  // ---- search -----------------------------------------------------------------------------

  Future<List<UserProfile>> searchUsers(String q) async =>
      _list(await get('/search/users', {'q': q}), UserProfile.fromJson);

  Future<List<ProjectProfile>> searchProjects(String q) async =>
      _list(await get('/search/projects', {'q': q}), ProjectProfile.fromJson);

  /// The most used hashtags and the last used ones.
  Future<Trends> trends() async => Trends.fromJson(_obj(await get('/search/trends')));

  Future<List<Post>> searchPosts(String q, {Post? older}) async {
    final data = await get('/search/posts', {
      'q': q,
      'n': 20,
      'older': older?.hpid,
      'olderType': older == null ? null : (older.isProject ? 'project' : 'user'),
    });
    return _list(data, Post.fromJson);
  }

  // ---- reactions --------------------------------------------------------------------------

  /// The reactions to choose from: the basic set, then the ones the users uploaded.
  Future<List<ReactionImage>> reactionImages() async => _list(await get('/reactions'), ReactionImage.fromJson);

  /// Who reacted to [message], the path of a post, a comment or a private message.
  Future<List<Reaction>> reactions(String message) async => _list(await get('$message/reactions'), Reaction.fromJson);

  /// Adds the reaction [name] of the user to [message], given as to [reactions], or removes it.
  Future<void> react(String message, String name, bool add) =>
      add ? post('$message/reactions', {'reaction': name}) : delete('$message/reactions/$name');

  /// Uploads an image, given as to [uploadMedia], as the reaction [reaction], for everyone. The
  /// media host refuses it to who has written fewer than 1000 comments.
  Future<void> addReaction(String reaction, String name, int length, Stream<List<int>> Function() open) =>
      _sendFile('PUT', '/media/reactions/$reaction', name, length, open);

  /// Deletes a reaction the user uploaded: it leaves the messages too.
  Future<void> deleteReaction(String reaction) => delete('/media/reactions/$reaction');

  // ---- images -----------------------------------------------------------------------------

  /// Where the images that users link load from, by the address they wrote: it does not change.
  final _imageUrls = <String, String>{};
  final _askedImages = <String, Future<String>>{};

  /// Whether the image at [url] comes from NERDZ, or is a picture of Gravatar: no host to hide from.
  static bool _isOwnImage(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return false;
    if (uri.isScheme('https') && (uri.host == 'gravatar.com' || uri.host.endsWith('.gravatar.com'))) return true;
    return [
      Config.mediaUrl,
      Config.siteUrl,
    ].map(Uri.parse).any((u) => u.scheme == uri.scheme && u.authority == uri.authority);
  }

  /// What [imageUrl] answers for [url], when it is known already.
  String? knownImageUrl(String url) => _isOwnImage(url) ? url : _imageUrls[url];

  /// Where to load the image at [url], that a user wrote, from: over https, and through the proxy of
  /// NERDZ (camo) unless the server trusts its host, so that the host does not see who looks at it.
  Future<String> imageUrl(String url) async => knownImageUrl(url) ?? await (_askedImages[url] ??= _askImageUrl(url));

  Future<String> _askImageUrl(String url) async {
    try {
      final address = _obj(await get('/images/proxy', {'url': url}))['url'] as String;
      return _imageUrls[url] = address;
    } finally {
      unawaited(_askedImages.remove(url));
    }
  }

  // ---- media (the media host, nerdzeu/nerdz-media: /v1/media) --------------------------------

  /// The user's own files, all of them (also the ones no post shows), newest first.
  Future<List<MediaFile>> myMedia({String? older, int n = 30}) async =>
      _list(await get('/media', {'n': n, 'older': older}), MediaFile.fromJson);

  /// The files of user [id] in the posts and comments the current user can read, with the post.
  Future<List<MediaFile>> userMedia(int id, {String? older, int n = 24}) async =>
      _list(await get('/users/$id/media', {'n': n, 'older': older}), MediaFile.fromJson);

  Future<MediaFile> mediaFile(String id) async => MediaFile.fromJson(_obj(await get('/media/$id')));

  Future<void> deleteMedia(String id) => delete('/media/$id');

  /// Uploads a file of [length] bytes, read by [open] (called again if the token must be renewed):
  /// an image is ready at once, a video is [MediaFile.processing] until converted ([mediaFile]).
  Future<MediaFile> uploadMedia(String name, int length, Stream<List<int>> Function() open) async =>
      MediaFile.fromJson(_obj(await _sendFile('POST', '/media', name, length, open)));

  static String _avatarPath(int? project) => project == null ? '/media/avatar' : '/media/projects/$project/avatar';

  /// Makes an image, given as to [uploadMedia], the profile picture of the user, or the one of
  /// [project], that the user owns: its central square.
  Future<void> setAvatar(String name, int length, Stream<List<int>> Function() open, {int? project}) =>
      _sendFile('PUT', _avatarPath(project), name, length, open);

  /// Removes the profile picture of the user, or the one of [project]: the default one is shown.
  Future<void> removeAvatar({int? project}) => delete(_avatarPath(project));

  Future<dynamic> _sendFile(
    String method,
    String path,
    String name,
    int length,
    Stream<List<int>> Function() open, {
    bool retry = true,
  }) async {
    final token = await accessToken();
    final request = http.MultipartRequest(method, _uri(path))
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json'
      ..files.add(http.MultipartFile('file', open(), length, filename: name));
    // up to 100 MB, on a mobile connection
    final response = await http.Response.fromStream(await _http.send(request).timeout(const Duration(minutes: 10)));
    if (response.statusCode == 401 && retry) {
      await _refresh();
      return await _sendFile(method, path, name, length, open, retry: false);
    }
    return _parse(response);
  }
}
