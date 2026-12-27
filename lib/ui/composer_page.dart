import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/bbcode_editor.dart';
import 'package:nerdz/widgets/media_upload.dart';
import 'package:nerdz/widgets/reply_field.dart';
import 'package:provider/provider.dart';

enum _Mode { newPost, editPost, editComment }

/// Writes a new post (on a profile or in a project) or edits a post or a comment.
class ComposerPage extends StatefulWidget {
  const new newPost({super.key, this.boardType = BoardType.user, this.board, this.canWriteNews = false, this.draft})
    : _mode = _Mode.newPost,
      onPosted = null,
      post = null,
      comment = null;

  /// A card to write on the user's own profile without leaving the page it is in.
  const new inline({super.key, required TextEditingController this.draft, required void Function(Post) this.onPosted})
    : _mode = _Mode.newPost,
      boardType = BoardType.user,
      board = null,
      canWriteNews = false,
      post = null,
      comment = null;

  new editPost(Post this.post, {super.key})
    : _mode = _Mode.editPost,
      boardType = post.type,
      board = post.to,
      comment = null,
      draft = null,
      onPosted = null,
      canWriteNews = false;

  new editComment(Post this.post, Comment this.comment, {super.key})
    : _mode = _Mode.editComment,
      boardType = post.type,
      board = post.to,
      draft = null,
      onPosted = null,
      canWriteNews = false;

  final _Mode _mode;
  final BoardType boardType;

  /// The board of a new post: null is the profile of the current user.
  final Info? board;
  final Post? post;
  final Comment? comment;

  /// A new post in a project can be news when the user is its owner or a member. On a profile it
  /// can be news only on the user's own.
  final bool canWriteNews;

  /// Where the text is, when it outlives the page.
  final TextEditingController? draft;

  /// Set when [ComposerPage.inline].
  final void Function(Post)? onPosted;

  @override
  State<ComposerPage> createState() => _ComposerPageState();
}

class _ComposerPageState extends State<ComposerPage> with AutomaticKeepAliveClientMixin, DraftHolder {
  late final TextEditingController _text;
  bool _sending = false;

  /// The languages a post can have, and the one of the new post (the user's default).
  List<String> _languages = const [];
  String? _lang;
  bool _news = false;
  bool _issue = false;

  bool get _inline => widget.onPosted != null;

  /// The language and the draft survive the scroll of the list the card is in.
  @override
  bool get wantKeepAlive => _inline;

  @override
  Iterable<TextEditingController> get draftFields => [_text];

  bool get _newsAllowed {
    if (widget._mode != _Mode.newPost) return false;
    final board = widget.board;
    if (widget.boardType == BoardType.project) return widget.canWriteNews;
    return board == null || board.id == context.read<AppState>().myId;
  }

  bool get _issueAllowed => widget._mode == _Mode.newPost && isIssueBoard(widget.board);

  @override
  void initState() {
    super.initState();
    final initial = switch (widget._mode) {
      _Mode.editPost => editableText(widget.post!.message),
      _Mode.editComment => editableText(widget.comment!.message),
      _Mode.newPost => '',
    };
    _text = widget.draft ?? DraftController(text: initial);
    if (widget._mode == _Mode.newPost) _loadLanguages();
  }

  Future<void> _loadLanguages() async {
    try {
      final s = await context.read<NerdzApi>().settings();
      if (mounted && s.languages.isNotEmpty) {
        setState(() {
          _languages = s.languages;
          _lang = s.languages.contains(s.lang) ? s.lang : s.languages.first;
        });
      }
    } on Object catch (_) {
      // the post gets the default language
    }
  }

  @override
  void dispose() {
    if (widget.draft == null) _text.dispose();
    super.dispose();
  }

  String get _title => switch (widget._mode) {
    _Mode.newPost =>
      widget.board == null
          ? 'New post'
          : (widget.boardType == BoardType.project
                ? 'Post in ${widget.board!.name}'
                : 'Write to ${widget.board!.username}'),
    _Mode.editPost => 'Edit post',
    _Mode.editComment => 'Edit comment',
  };

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending || uploadsPending(context, text)) return;
    setState(() => _sending = true);
    final api = context.read<NerdzApi>();
    try {
      Object result;
      switch (widget._mode) {
        case _Mode.newPost:
          final board = widget.board;
          final news = _news && _newsAllowed;
          result = board == null
              ? await api.newPost(BoardType.user, (await api.me()).info.id, text, lang: _lang, news: news)
              : await api.newPost(widget.boardType, board.id, text, lang: _lang, news: news);
        case _Mode.editPost:
          result = await api.editPost(widget.post!, text);
        case _Mode.editComment:
          result = await api.editComment(widget.post!, widget.comment!, text);
      }
      widget.draft?.clear();
      if (!mounted) return;
      if (_inline) {
        widget.onPosted!(result as Post);
      } else {
        if (_issue && _issueAllowed) await _openIssue(result as Post, text);
        if (mounted) Navigator.of(context).pop(result);
      }
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// The post is sent: without a browser the page closes all the same.
  Future<void> _openIssue(Post post, String text) async {
    try {
      await openUrl(context, issueUrlOf(post, text), inBrowser: true);
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_inline) return _card();
    return Scaffold(
      appBar: AppBar(
        title: ColumnTitle(_title),
        actions: [Padding(padding: const EdgeInsets.only(right: 8), child: _sendButton())],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            SubmitShortcut(
              onSubmit: _send,
              child: BBCodeEditor(controller: _text, autofocus: true, minLines: 8),
            ),
            if (widget._mode == _Mode.newPost && (_languages.length > 1 || _newsAllowed || _issueAllowed))
              Padding(padding: const EdgeInsets.only(top: 8), child: _options()),
            const SizedBox(height: 8),
            Text(
              MessageFormat.markdown
                  ? 'Markdown: **bold** *italic* [link](https://…) ![image](https://…) ```lang code``` '
                        '> quote, [spoiler] on its own line, [user]name[/user] #hashtag'
                  : 'BBCode: [b]bold[/b] [i]italic[/i] [url=…]link[/url] [img]…[/img] [code=lang]…[/code] '
                        '[quote]…[/quote] [spoiler]…[/spoiler] [user]name[/user] #hashtag',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _sendButton() => FilledButton(
    onPressed: _sending ? null : _send,
    child: _sending
        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : Text(widget._mode == _Mode.newPost ? 'Post' : 'Save'),
  );

  /// The language of a new post, and if it is news.
  Widget _options() => Wrap(
    spacing: 12,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (_languages.length > 1)
        DropdownButton<String>(
          value: _lang,
          hint: const Text('Language'),
          items: [for (final l in _languages) DropdownMenuItem(value: l, child: Text(languageName(l)))],
          onChanged: (l) => setState(() => _lang = l),
        ),
      if (_newsAllowed)
        FilterChip(
          label: const Text('News'),
          tooltip: 'Show this post as news',
          selected: _news,
          onSelected: (v) => setState(() => _news = v),
        ),
      if (_issueAllowed)
        FilterChip(
          label: const Text('Open an issue on GitHub'),
          tooltip: 'Then send it with your GitHub account',
          selected: _issue,
          onSelected: (v) => setState(() => _issue = v),
        ),
    ],
  );

  Widget _card() => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SubmitShortcut(
            onSubmit: _send,
            child: BBCodeEditor(controller: _text, minLines: 2),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _options()),
              const SizedBox(width: 8),
              _sendButton(),
            ],
          ),
        ],
      ),
    ),
  );
}
