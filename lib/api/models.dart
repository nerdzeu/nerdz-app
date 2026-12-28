// Models of the NERDZ API responses.

import 'package:nerdz/bbcode/bbcode.dart';

DateTime _time(dynamic v) {
  if (v is String) {
    final t = DateTime.tryParse(v);
    if (t != null) return t.toLocal();
  }
  return DateTime.fromMillisecondsSinceEpoch(0);
}

int _int(dynamic v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('$v') ?? 0);
String _str(dynamic v) => v == null ? '' : '$v';

/// A plain text the server stores, and sends, escaped for HTML.
String _text(dynamic v) => unescapeHtml(_str(v));
bool _bool(dynamic v) => v == true;

/// A board: a user profile or a project.
enum BoardType { user, project }

BoardType boardTypeOf(dynamic v) => v == 'project' ? BoardType.project : BoardType.user;

/// The general information of a user or of a project (InfoTO).
class Info {
  new({
    required this.id,
    required this.name,
    required this.username,
    required this.website,
    required this.image,
    required this.closed,
    required this.type,
    this.owner,
  });

  factory fromJson(Map<String, dynamic> j) => Info(
    id: _int(j['id']),
    name: _text(j['name']),
    username: _text(j['username']),
    website: _str(j['website']),
    image: _text(j['image']),
    closed: _bool(j['closed']),
    type: boardTypeOf(j['type']),
    owner: j['owner'] is Map<String, dynamic> ? Info.fromJson(j['owner'] as Map<String, dynamic>) : null,
  );

  final int id;
  final String name;
  final String username;
  final String website;
  final String image;
  final bool closed;
  final BoardType type;
  final Info? owner;

  bool get isProject => type == BoardType.project;

  /// The name shown for the board: the username of a user, the name of a project.
  String get handle => isProject ? name : username;

  /// A profile picture on the media host: a square WebP of each of [_avatarSides].
  static final _hosted = RegExp(r'/([0-9A-Za-z]{7}|avatar)\.256\.webp$');
  static const _avatarSides = [64, 128, 256];

  /// Whether the user removed their picture: it is the default one of the media host.
  bool get hasDefaultAvatar => _hosted.firstMatch(image)?.group(1) == 'avatar';

  /// Avatar URL, at least [size] pixels when there is one so large: on the media host, or on
  /// gravatar for the users who never set one.
  String avatar([int size = 96]) {
    if (image.isEmpty) return '';
    if (_hosted.hasMatch(image)) {
      final side = _avatarSides.firstWhere((s) => s >= size, orElse: () => _avatarSides.last);
      return image.replaceFirst(RegExp(r'256\.webp$'), '$side.webp');
    }
    if (image.contains('gravatar.com')) {
      final sep = image.contains('?') ? '&' : '?';
      return '$image${sep}s=$size&d=identicon';
    }
    return image;
  }
}

class UserRelation {
  new({
    required this.following,
    required this.follower,
    required this.blacklisted,
    required this.whitelisted,
    required this.followers,
    required this.followings,
  });

  factory fromJson(Map<String, dynamic> j) => UserRelation(
    following: _bool(j['following']),
    follower: _bool(j['follower']),
    blacklisted: _bool(j['blacklisted']),
    whitelisted: _bool(j['whitelisted']),
    followers: _int(j['followers']),
    followings: _int(j['followings']),
  );

  final bool following;
  final bool follower;
  final bool blacklisted;
  final bool whitelisted;
  final int followers;
  final int followings;

  UserRelation copyWith({bool? following, bool? blacklisted, bool? whitelisted}) {
    final nowFollowing = following ?? this.following;
    final delta = nowFollowing == this.following ? 0 : (nowFollowing ? 1 : -1);
    return UserRelation(
      following: nowFollowing,
      follower: follower,
      blacklisted: blacklisted ?? this.blacklisted,
      whitelisted: whitelisted ?? this.whitelisted,
      followers: followers + delta,
      followings: followings,
    );
  }
}

/// A user profile: /users/{id}, /me
class UserProfile {
  new({
    required this.info,
    required this.contacts,
    required this.fullName,
    required this.birthday,
    required this.online,
    required this.biography,
    required this.quotes,
    required this.interests,
    required this.timezone,
    this.devices = const [],
    this.relation,
  });

  factory fromJson(Map<String, dynamic> j) {
    final personal = (j['personal'] as Map<String, dynamic>?) ?? {};
    final contacts = <String, String>{};
    (j['contacts'] as Map<String, dynamic>? ?? {}).forEach((k, v) {
      if (v is String && v.trim().isNotEmpty) contacts[k] = _text(v).trim();
    });
    final birthday = personal['birthday'] == null ? null : _time(personal['birthday']);
    return UserProfile(
      info: Info.fromJson(j['info'] as Map<String, dynamic>),
      contacts: contacts,
      fullName: '${_text(personal['name'])} ${_text(personal['surname'])}'.trim(),
      birthday: birthday != null && birthday.year > 1900 ? birthday : null,
      online: _bool(personal['online']),
      devices: ((personal['devices'] as List?) ?? []).map((d) => '$d').toList(),
      biography: _str(personal['biography']),
      quotes: ((personal['quotes'] as List?) ?? []).map(_text).where((q) => q.trim().isNotEmpty).toList(),
      interests: ((personal['interests'] as List?) ?? []).map(_text).toList(),
      timezone: _str(personal['timezone']),
      relation: j['relation'] is Map<String, dynamic>
          ? UserRelation.fromJson(j['relation'] as Map<String, dynamic>)
          : null,
    );
  }

  final Info info;
  final Map<String, String> contacts;
  final String fullName;
  final DateTime? birthday;
  final bool online;

  /// What the user is online with: 'mobile' (a phone or a tablet), 'desktop', both, or none when
  /// it is not known.
  final List<String> devices;
  final String biography;
  final List<String> quotes;
  final List<String> interests;
  final String timezone;
  final UserRelation? relation;
}

class ProjectDetails {
  new({
    required this.description,
    required this.goal,
    required this.website,
    required this.photo,
    required this.private,
    required this.visible,
    required this.open,
    required this.creationTime,
    required this.members,
    required this.followers,
    required this.following,
    required this.member,
    required this.owner,
  });

  factory fromJson(Map<String, dynamic> j) => ProjectDetails(
    description: _str(j['description']),
    goal: _str(j['goal']),
    website: _str(j['website']),
    photo: _str(j['photo']),
    private: _bool(j['private']),
    visible: _bool(j['visible']),
    open: _bool(j['open']),
    creationTime: _time(j['creationTime']),
    members: _int(j['members']),
    followers: _int(j['followers']),
    following: _bool(j['following']),
    member: _bool(j['member']),
    owner: _bool(j['owner']),
  );

  final String description;
  final String goal;
  final String website;
  final String photo;
  final bool private;
  final bool visible;
  final bool open;
  final DateTime creationTime;
  final int members;
  final int followers;
  final bool following;
  final bool member;
  final bool owner;
}

class ProjectProfile {
  new(this.info, this.details);

  factory fromJson(Map<String, dynamic> j) => ProjectProfile(
    Info.fromJson(j['info'] as Map<String, dynamic>),
    j['details'] is Map<String, dynamic> ? ProjectDetails.fromJson(j['details'] as Map<String, dynamic>) : null,
  );

  final Info info;
  final ProjectDetails? details;
}

/// A post on a user board or on a project.
class Post implements Reactable {
  new({
    required this.hpid,
    required this.pid,
    required this.message,
    required this.time,
    required this.lang,
    required this.news,
    required this.closed,
    required this.from,
    required this.to,
    required this.rate,
    required this.revisions,
    required this.comments,
    required this.bookmarkers,
    required this.lurkers,
    required this.url,
    required this.type,
    required this.canComment,
    required this.canBookmark,
    required this.canLurk,
    required this.canEdit,
    required this.canDelete,
    required this.vote,
    required this.locked,
    this.reactions = const [],
  });

  factory fromJson(Map<String, dynamic> j) => Post(
    hpid: _int(j['hpid']),
    pid: _int(j['pid']),
    message: _str(j['message']),
    time: _time(j['time']),
    lang: _str(j['lang']),
    news: _bool(j['news']),
    closed: _bool(j['closed']),
    from: Info.fromJson(j['from'] as Map<String, dynamic>),
    to: Info.fromJson(j['to'] as Map<String, dynamic>),
    rate: _int(j['rate']),
    revisions: _int(j['revisions']),
    comments: _int(j['comments']),
    bookmarkers: _int(j['bookmarkers']),
    lurkers: _int(j['lurkers']),
    url: _str(j['url']),
    type: boardTypeOf(j['type']),
    canComment: _bool(j['canComment']),
    canBookmark: _bool(j['canBookmark']),
    canLurk: _bool(j['canLurk']),
    canEdit: _bool(j['canEdit']),
    canDelete: _bool(j['canDelete']),
    vote: _int(j['vote']),
    locked: _bool(j['locked']),
    reactions: _reactions(j['reactions']),
  );

  final int hpid;
  final int pid;
  String message;
  final DateTime time;
  final String lang;
  final bool news;
  bool closed;
  final Info from;
  final Info to;
  int rate;
  int revisions;
  int comments;
  int bookmarkers;
  int lurkers;
  final String url;
  final BoardType type;
  bool canComment;
  bool canBookmark;
  bool canLurk;
  final bool canEdit;
  final bool canDelete;
  int vote;
  bool locked;

  @override
  List<ReactionCount> reactions;

  /// Takes what can change from [p], the same post loaded again.
  void update(Post p) {
    message = p.message;
    closed = p.closed;
    rate = p.rate;
    revisions = p.revisions;
    comments = p.comments;
    bookmarkers = p.bookmarkers;
    lurkers = p.lurkers;
    canComment = p.canComment;
    canBookmark = p.canBookmark;
    canLurk = p.canLurk;
    vote = p.vote;
    locked = p.locked;
    reactions = p.reactions;
  }

  bool get isProject => type == BoardType.project;
  bool get bookmarked => !canBookmark;
  bool get lurked => !canLurk;

  /// The post is on the board of its author (not written on someone else's profile).
  bool get onOwnBoard => !isProject && from.id == to.id;
}

class Comment implements Reactable {
  new({
    required this.hcid,
    required this.hpid,
    required this.message,
    required this.time,
    required this.from,
    required this.to,
    required this.canEdit,
    required this.canDelete,
    required this.rate,
    required this.vote,
    this.revisions = 0,
    this.reactions = const [],
  });
  factory fromJson(Map<String, dynamic> j) => Comment(
    hcid: _int(j['hcid']),
    hpid: _int(j['hpid']),
    message: _str(j['message']),
    time: _time(j['time']),
    from: Info.fromJson(j['from'] as Map<String, dynamic>),
    to: Info.fromJson(j['to'] as Map<String, dynamic>),
    canEdit: _bool(j['canEdit']),
    canDelete: _bool(j['canDelete']),
    rate: _int(j['rate']),
    vote: _int(j['vote']),
    revisions: _int(j['revisions']),
    reactions: _reactions(j['reactions']),
  );

  final int hcid;
  final int hpid;
  String message;
  final DateTime time;
  final Info from;
  final Info to;
  final bool canEdit;
  final bool canDelete;
  int rate;
  int vote;

  /// The number of earlier versions: the comment was edited.
  int revisions;

  @override
  List<ReactionCount> reactions;
}

/// What the users can react to: a post, a comment, a private message.
abstract interface class Reactable {
  /// The reactions to it, the first added first.
  abstract List<ReactionCount> reactions;
}

/// A reaction the users can choose: [url] is its animation, [still] a frame of it.
class ReactionImage {
  const new(this.name, this.url, this.still, {this.from});

  factory fromJson(Map<String, dynamic> j) => ReactionImage(
    _str(j['name']),
    _str(j['url']),
    _str(j['still']),
    from: j['from'] == null ? null : _int((j['from'] as Map<String, dynamic>)['id']),
  );

  final String name;
  final String url;
  final String still;

  /// The id of who uploaded it; null in the basic set, and in the reactions of a message.
  final int? from;
}

/// How many users added the reaction [image] to a message, and whether the current one did.
class ReactionCount {
  const new(this.image, this.count, {required this.reacted});

  factory fromJson(Map<String, dynamic> j) =>
      ReactionCount(ReactionImage.fromJson(j), _int(j['count']), reacted: _bool(j['reacted']));

  final ReactionImage image;
  final int count;
  final bool reacted;
}

List<ReactionCount> _reactions(dynamic j) => [
  for (final r in j as List<dynamic>? ?? const <dynamic>[]) ReactionCount.fromJson(r as Map<String, dynamic>),
];

/// A reaction of [user] to a message: the one called [name].
class Reaction {
  const new(this.user, this.name);

  factory fromJson(Map<String, dynamic> j) =>
      Reaction(Info.fromJson(j['from'] as Map<String, dynamic>), _str(j['reaction']));

  final Info user;
  final String name;
}

/// A vote on a post or a comment: [vote] is 1 or -1.
class Vote {
  const new(this.user, this.vote);

  /// The votes of posts name the voter "from", the ones of comments "user".
  factory fromJson(Map<String, dynamic> j) =>
      Vote(Info.fromJson((j['from'] ?? j['user']) as Map<String, dynamic>), _int(j['vote']));

  final Info user;
  final int vote;
}

/// An earlier version of a post or a comment: the message before the edit number [revNo].
class Revision {
  const new(this.revNo, this.message, this.time);

  factory fromJson(Map<String, dynamic> j) => Revision(_int(j['revNo']), _str(j['message']), _time(j['time']));

  final int revNo;
  final String message;
  final DateTime time;
}

/// A hashtag of the trends: [posts] is how many posts have it, [time] when it was used last.
class Trend {
  const new(this.tag, this.posts, this.time);

  factory fromJson(Map<String, dynamic> j) =>
      Trend(_str(j['tag']), _int(j['posts']), j['time'] == null ? null : _time(j['time']));

  final String tag;
  final int posts;
  final DateTime? time;

  /// The tag without its #.
  String get name => tag.startsWith('#') ? tag.substring(1) : tag;
}

/// The trends of the website: the most used hashtags and the last used ones.
class Trends {
  const new(this.popular, this.newest);

  factory fromJson(Map<String, dynamic> j) => Trends(_trends(j['popular']), _trends(j['newest']));

  static List<Trend> _trends(dynamic v) =>
      ((v as List?) ?? []).whereType<Map<String, dynamic>>().map(Trend.fromJson).toList();

  final List<Trend> popular;
  final List<Trend> newest;
}

/// The preferences of the current user (/me/settings), in plain text. [toJson] gives the
/// fields PUT /me/settings changes.
class Settings {
  new({
    this.name = '',
    this.surname = '',
    this.birthDate = '',
    this.timezone = 'UTC',
    this.lang = 'en',
    this.boardLang = 'en',
    this.private = false,
    this.closed = false,
    this.viewonline = true,
    this.dateformat = '',
    this.biography = '',
    this.quotes = '',
    this.interests = const [],
    this.contacts = const {},
    this.languages = const [],
    this.timezones = const [],
  });

  factory fromJson(Map<String, dynamic> j) => Settings(
    name: _str(j['name']),
    surname: _str(j['surname']),
    birthDate: _str(j['birthDate']),
    timezone: _str(j['timezone']),
    lang: _str(j['lang']),
    boardLang: _str(j['boardLang']),
    private: _bool(j['private']),
    closed: _bool(j['closed']),
    viewonline: _bool(j['viewonline']),
    dateformat: _str(j['dateformat']),
    biography: _str(j['biography']),
    quotes: _str(j['quotes']),
    interests: ((j['interests'] as List?) ?? []).map(_str).toList(),
    contacts: {for (final c in contactFields) c: _str(j[c])},
    languages: ((j['languages'] as List?) ?? []).map(_str).toList(),
    timezones: ((j['timezones'] as List?) ?? []).map(_str).toList(),
  );

  /// The contacts of a profile, in the order the settings show them.
  static const contactFields = [
    'website',
    'github',
    'telegram',
    'jabber',
    'skype',
    'steam',
    'facebook',
    'twitter',
    'userscript',
  ];

  String name;
  String surname;

  /// YYYY-MM-DD
  String birthDate;
  String timezone;

  /// The language of the posts the user writes, and the one of the menus and the texts of the
  /// website (its "Board" language).
  String lang;
  String boardLang;

  /// Hidden from the visitors that are not logged in.
  bool private;

  /// Only the whitelisted users write on the board.
  bool closed;

  /// False shows the user offline.
  bool viewonline;
  String dateformat;
  String biography;

  /// One per line.
  String quotes;
  List<String> interests;
  Map<String, String> contacts;
  final List<String> languages;
  final List<String> timezones;

  Map<String, Object> toJson() => {
    'name': name,
    'surname': surname,
    'birthDate': birthDate,
    'timezone': timezone,
    'lang': lang,
    'boardLang': boardLang,
    'private': private,
    'closed': closed,
    'viewonline': viewonline,
    'dateformat': dateformat,
    'biography': biography,
    'quotes': quotes,
    'interests': interests,
    ...contacts,
  };
}

/// The last message of a conversation (/me/pms).
class Conversation {
  new(this.from, this.to, this.lastMessage, this.time, this.toRead);

  factory fromJson(Map<String, dynamic> j) => Conversation(
    Info.fromJson(j['from'] as Map<String, dynamic>),
    Info.fromJson(j['to'] as Map<String, dynamic>),
    _str(j['lastMessage']),
    _time(j['time']),
    _bool(j['toRead']),
  );

  final Info from;
  final Info to;
  final String lastMessage;
  final DateTime time;
  final bool toRead;

  /// The other user of the conversation.
  Info other(int me) => from.id == me ? to : from;

  /// True when the conversation has messages sent to me that I have not read yet.
  bool get unread => toRead;
}

class Pm implements Reactable {
  new({
    required this.pmid,
    required this.from,
    required this.to,
    required this.message,
    required this.time,
    required this.toRead,
    required this.canDelete,
    this.rate = 0,
    this.vote = 0,
    this.reactions = const [],
  });

  factory fromJson(Map<String, dynamic> j) => Pm(
    pmid: _int(j['pmid']),
    from: Info.fromJson(j['from'] as Map<String, dynamic>),
    to: Info.fromJson(j['to'] as Map<String, dynamic>),
    message: _str(j['message']),
    time: _time(j['time']),
    toRead: _bool(j['toRead']),
    canDelete: _bool(j['canDelete']),
    rate: _int(j['rate']),
    vote: _int(j['vote']),
    reactions: _reactions(j['reactions']),
  );

  final int pmid;
  final Info from;
  final Info to;
  final String message;
  final DateTime time;
  final bool toRead;
  final bool canDelete;
  int rate;
  int vote;

  @override
  List<ReactionCount> reactions;
}

class NotificationItem {
  new({
    required this.type,
    required this.fromId,
    required this.fromName,
    required this.boardType,
    required this.boardId,
    required this.boardName,
    required this.pid,
    required this.hpid,
    required this.time,
    required this.read,
    required this.count,
    required this.others,
    this.hcid = 0,
    this.votes = 0,
    this.preview = '',
    this.previewFrom = '',
  });

  factory fromJson(Map<String, dynamic> j) {
    final from = j['from'] as Map<String, dynamic>?;
    final board = (j['board'] as Map<String, dynamic>?) ?? {};
    return NotificationItem(
      type: _str(j['type']),
      fromId: from == null ? null : _int(from['id']),
      fromName: from == null ? '' : _text(from['username']),
      boardType: boardTypeOf(board['type']),
      boardId: _int(board['id']),
      boardName: _text(board['name']),
      pid: _int(j['pid']),
      hpid: _int(j['hpid']),
      hcid: _int(j['hcid']),
      votes: _int(j['votes']),
      time: _time(j['time']),
      read: _bool(j['read']),
      count: _int(j['count']),
      others: ((j['others'] as List?) ?? []).map(_text).toList(),
      preview: _str(j['preview']),
      previewFrom: _text(j['previewFrom']),
    );
  }

  final String type;
  final int? fromId;
  final String fromName;
  final BoardType boardType;
  final int boardId;
  final String boardName;
  final int pid;
  final int hpid;

  /// The user's comment that got the reaction or the votes; 0 when it was the post, or a message.
  final int hcid;

  /// How many votes it has received.
  final int votes;
  final DateTime time;
  bool read;
  final int count;
  final List<String> others;

  /// The text the notification is about, plain: the post, the newest comment by someone else
  /// (by [previewFrom]) or the message with the mention. Empty when it is not about a post.
  final String preview;
  final String previewFrom;

  bool get isPost => pid != 0;

  /// Notifications about the same post are read together: they lead to the same page.
  bool samePost(NotificationItem other) => isPost && other.hpid == hpid && other.boardType == boardType;
}

class Counts {
  const new(this.notifications, this.pms);
  factory fromJson(Map<String, dynamic> j) => Counts(_int(j['notifications']), _int(j['pms']));

  final int notifications;
  final int pms;

  int get total => notifications + pms;
}

/// A file of the media host (nerdzeu/nerdz-media, served from `Config.mediaUrl`): an image
/// (WebP) or a video (WebM), as GET /v1/media lists the user's own and GET /users/{id}/media
/// the ones of a user that the reader sees, with the post it is in ([postPid] > 0).
class MediaFile {
  new({
    required this.id,
    required this.type,
    required this.status,
    required this.url,
    required this.thumbnail,
    required this.poster,
    required this.width,
    required this.height,
    required this.duration,
    required this.size,
    required this.createdAt,
    this.error = '',
    this.postProject = false,
    this.postBoard = '',
    this.postBoardId = 0,
    this.postPid = 0,
  });

  factory fromJson(Map<String, dynamic> j) {
    final post = j['post'] is Map<String, dynamic> ? j['post'] as Map<String, dynamic> : const <String, dynamic>{};
    return MediaFile(
      id: _str(j['id']),
      type: _str(j['type']),
      status: j.containsKey('status') ? _str(j['status']) : 'ready',
      url: _str(j['url']),
      thumbnail: _str(j['thumbnail']),
      poster: _str(j['poster']),
      width: _int(j['width']),
      height: _int(j['height']),
      duration: j['duration'] is num ? (j['duration'] as num).toDouble() : 0,
      size: _int(j['size']),
      createdAt: _time(j['created_at']),
      error: _str(j['error']),
      postProject: _bool(post['project']),
      postBoard: _str(post['board']),
      postBoardId: _int(post['board_id']),
      postPid: _int(post['pid']),
    );
  }

  final String id;

  /// image or video
  final String type;

  /// processing (a video being converted), ready or failed
  final String status;
  final String url;
  final String thumbnail;
  final String poster;
  final int width;
  final int height;

  /// Seconds, of a video.
  final double duration;
  final int size;
  final DateTime createdAt;
  final String error;
  final bool postProject;
  final String postBoard;
  final int postBoardId;
  final int postPid;

  bool get isVideo => type == 'video';
  bool get ready => status == 'ready';
  bool get processing => status == 'processing';

  /// What a message holds to show it: an image in Markdown, a video as its link (alone on its
  /// line, the player); in BBCode, before the Markdown, `[img]` and `[video]`.
  String markup({required bool markdown}) =>
      isVideo ? (markdown ? url : '[video]$url[/video]') : (markdown ? '![]($url)' : '[img]$url[/img]');
}
