import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/atom-one-light.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:highlight/highlight.dart' show Node, highlight;
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/bbcode/markdown.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/reaction_set.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/widgets/reactions.dart';
import 'package:nerdz/widgets/selectable_message.dart';
import 'package:nerdz/widgets/user_image.dart';
import 'package:nerdz/widgets/video_player.dart';
import 'package:provider/provider.dart';

/// Renders a NERDZ message (BBCode, HTML-escaped as stored) as widgets.
class MessageView extends StatefulWidget {
  const new(
    this.message, {
    super.key,
    this.style,
    this.collapsedHeight,
    this.selectable = false,
    this.onTap,
    this.selectionActions = const {},
  });

  final String message;
  final TextStyle? style;

  /// Long messages are cut at this height with a "Show more" button. Null: never.
  final double? collapsedHeight;

  /// The text can be selected. [onTap] and [selectionActions] are the ones of [SelectableMessage].
  final bool selectable;
  final VoidCallback? onTap;
  final Map<String, VoidCallback> selectionActions;

  @override
  State<MessageView> createState() => _MessageViewState();
}

class _MessageViewState extends State<MessageView> {
  final _recognizers = <GestureRecognizer>[];
  late List<BBNode> _nodes;
  bool _expanded = false;

  /// It keeps its state (a video that plays) when the message is not cut anymore.
  final GlobalKey<State<StatefulWidget>> _content = GlobalKey();

  @override
  void initState() {
    super.initState();
    _nodes = parseMessage(widget.message);
  }

  @override
  void didUpdateWidget(MessageView old) {
    super.didUpdateWidget(old);
    if (old.message != widget.message) _nodes = parseMessage(widget.message);
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final base = widget.style ?? Theme.of(context).textTheme.bodyMedium!.copyWith(height: 1.4);
    // built again when the reactions arrive
    if (inlineReaction.hasMatch(widget.message)) context.watch<ReactionSet?>()?.need(widget.message);
    final builder = _Builder(context, _recognizers, base)..walk(_nodes, base);
    Widget content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: builder.finish());
    if (widget.selectable) {
      content = SelectableMessage(onTap: widget.onTap, actions: widget.selectionActions, child: content);
    }
    final limit = widget.collapsedHeight;
    if (limit == null) return content;
    content = NotificationListener<VideoStarted>(
      key: _content,
      onNotification: (_) {
        if (!_expanded) setState(() => _expanded = true);
        return true;
      },
      child: content,
    );
    return _expanded
        ? content
        : _Collapsible(maxHeight: limit, onExpand: () => setState(() => _expanded = true), child: content);
  }
}

/// Clips the child at maxHeight with a fade and a "Show more" button, only when needed.
class _Collapsible extends StatefulWidget {
  const new({required this.maxHeight, required this.child, required this.onExpand});
  final double maxHeight;
  final Widget child;
  final VoidCallback onExpand;

  @override
  State<_Collapsible> createState() => _CollapsibleState();
}

class _CollapsibleState extends State<_Collapsible> {
  final GlobalKey<State<StatefulWidget>> _key = GlobalKey();
  bool _overflows = false;

  @override
  void initState() {
    super.initState();
    _measureLater();
  }

  void _measureLater() => WidgetsBinding.instance.addPostFrameCallback((_) => _measure());

  /// The images grow when they load, and the text when the column gets narrower.
  bool _onSizeChanged(SizeChangedLayoutNotification _) {
    _measureLater();
    return true;
  }

  /// Not a scroll view: selecting text down to its edge would scroll it.
  static Widget _cut(Widget child) => ClipRect(
    child: OverflowBox(
      minHeight: 0,
      maxHeight: double.infinity,
      alignment: Alignment.topCenter,
      fit: OverflowBoxFit.deferToChild,
      child: child,
    ),
  );

  void _measure() {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (!mounted || box == null) return;
    final over = box.size.height > widget.maxHeight + 40;
    if (over != _overflows) setState(() => _overflows = over);
  }

  @override
  Widget build(BuildContext context) {
    final inner = NotificationListener<SizeChangedLayoutNotification>(
      key: _key,
      onNotification: _onSizeChanged,
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
    if (!_overflows) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.maxHeight + 40),
        child: _cut(inner),
      );
    }
    final bg = Theme.of(context).cardTheme.color ?? Theme.of(context).colorScheme.surface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: widget.maxHeight),
              child: _cut(inner),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 48,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [bg.withValues(alpha: 0), bg],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: widget.onExpand, child: const Text('Show more')),
        ),
      ],
    );
  }
}

class _Builder {
  new(this.context, this.recognizers, this.base);

  final BuildContext context;
  final List<GestureRecognizer> recognizers;
  final TextStyle base;
  final blocks = <Widget>[];
  List<InlineSpan> spans = <InlineSpan>[];

  Color get _link => Theme.of(context).colorScheme.primary;

  void flush() {
    // drop the newlines that separate a block from the text around it
    if (spans.isEmpty) return;
    final text = Text.rich(TextSpan(children: spans));
    spans = [];
    blocks.add(text);
  }

  void block(Widget w) {
    _trimTrailingNewline();
    flush();
    blocks.add(Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: w));
    _skipLeadingNewline = true;
  }

  bool _skipLeadingNewline = false;

  void _trimTrailingNewline() {
    if (spans.isNotEmpty && spans.last is TextSpan) {
      final last = spans.last as TextSpan;
      final t = last.text;
      if (t != null && t.endsWith('\n') && last.recognizer == null) {
        final trimmed = t.substring(0, t.length - 1);
        spans.last = TextSpan(text: trimmed, style: last.style);
      }
    }
  }

  List<Widget> finish() {
    flush();
    return blocks;
  }

  TapGestureRecognizer _tap(VoidCallback f) {
    final r = TapGestureRecognizer()..onTap = f;
    recognizers.add(r);
    return r;
  }

  void text(String raw, TextStyle style) {
    var t = raw;
    if (_skipLeadingNewline) {
      _skipLeadingNewline = false;
      if (t.startsWith('\n')) t = t.substring(1);
    }
    if (t.isEmpty) return;
    var last = 0;
    for (final m in linkOrHashtag.allMatches(t)) {
      if (m.start > last) _words(t.substring(last, m.start), style);
      if (m[1] != null) {
        final url = m[1]!;
        spans.add(
          TextSpan(
            text: url,
            style: style.copyWith(color: _link),
            recognizer: _tap(() => openUrl(context, url)),
          ),
        );
      } else {
        final tag = m[2]!;
        spans.add(
          TextSpan(
            text: '#$tag',
            style: style.copyWith(color: _link),
            recognizer: _tap(() => openHashtag(context, tag)),
          ),
        );
      }
      last = m.end;
    }
    if (last < t.length) _words(t.substring(last), style);
  }

  /// Text without links: the `:name:` of the reactions are their images.
  void _words(String t, TextStyle style) {
    final set = context.read<ReactionSet?>();
    var last = 0;
    for (final m in inlineReaction.allMatches(t)) {
      final image = set?[m[1]!];
      if (image == null) continue;
      if (m.start > last) spans.add(TextSpan(text: t.substring(last, m.start), style: style));
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Semantics(
            label: m[0],
            excludeSemantics: true,
            child: Tooltip(
              message: m[0],
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: (style.fontSize ?? 14) * 5),
                child: ReactionPicture(image, size: (style.fontSize ?? 14) * 1.6),
              ),
            ),
          ),
        ),
      );
      last = m.end;
    }
    if (last < t.length) spans.add(TextSpan(text: t.substring(last), style: style));
  }

  /// An inline formula, `[m]…[/m]`, typeset like MathJax does on the website. It is split where
  /// TeX allows a line break, so that a long formula wraps with the text around it.
  void math(String tex, TextStyle style) {
    final source = tex.trim();
    if (source.isEmpty) return;
    final formula = Math.tex(
      source,
      mathStyle: MathStyle.text,
      textStyle: style,
      onErrorFallback: (_) => Text(source, style: _texFallback(style)),
    );
    final List<Widget> parts;
    try {
      parts = formula.texBreak().parts;
    } on Object catch (_) {
      // not valid TeX: the source, as the website shows it
      spans.add(TextSpan(text: source, style: _texFallback(style)));
      return;
    }
    for (final part in parts) {
      spans.add(WidgetSpan(alignment: PlaceholderAlignment.baseline, baseline: TextBaseline.alphabetic, child: part));
    }
  }

  /// A video: of the media host, of YouTube (its id, or one of its addresses), or a file of
  /// another host; else a link.
  void video(String url, TextStyle style) {
    final media = mediaVideoId(url);
    final id = youtubeId(url);
    if (media != null) {
      block(MediaVideo(id: media, url: url));
    } else if (id != null) {
      block(_Video(id: id, url: url.startsWith('http') ? url : 'https://www.youtube.com/watch?v=$id'));
    } else if (isVideoFile(url)) {
      block(VideoFile(url: url));
    } else {
      link(url, style, () => openUrl(context, url));
    }
  }

  void link(String label, TextStyle style, VoidCallback onTap) {
    spans.add(
      TextSpan(
        text: label,
        style: style.copyWith(color: _link),
        recognizer: _tap(onTap),
      ),
    );
  }

  void walk(List<BBNode> nodes, TextStyle style) {
    for (final n in nodes) {
      if (n is BBText) {
        text(n.text, style);
      } else if (n is BBTag && n.name == 'icode') {
        // a code span of Markdown: in the text, never parsed
        spans.add(
          TextSpan(
            text: n.text,
            style: style.merge(monospace).copyWith(backgroundColor: context.nc.quoteBg),
          ),
        );
      } else if (n is BBTag) {
        tag(n, style);
      }
    }
  }

  void _quote(BBTag t) {
    final nc = context.nc;
    final inner = _Builder(context, recognizers, base)..walk(t.children, base);
    // a comment quote names its author and links the comment:
    // [commentquote=[user]bob[/user] [small][url="https://.../bob.12#c34"]→ c34[/url][/small]]
    // or, in Markdown, [commentquote=[user]bob[/user] <small>[→ c34](/bob.12#c34)</small>]
    final header = t.arg == null
        ? const <BBNode>[]
        : (MessageFormat.markdown ? parseMarkdownInline(t.arg!) : parseBBCode(t.arg!));
    final user = header.whereType<BBTag>().where((h) => h.name == 'user').firstOrNull;
    final source = _find(header, 'url');
    final who = user != null ? user.text.trim() : (source != null ? '' : plainText(t.arg ?? ''));
    final muted = base.copyWith(color: nc.muted, fontWeight: FontWeight.w600, fontSize: 12.5);
    block(
      Container(
        decoration: BoxDecoration(
          color: nc.quoteBg,
          border: Border(left: BorderSide(color: Theme.of(context).colorScheme.primary, width: 3)),
          borderRadius: BorderRadius.circular(6),
        ),
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (who.isNotEmpty || source != null)
              Wrap(
                spacing: 6,
                children: [
                  if (who.isNotEmpty)
                    GestureDetector(
                      onTap: () => openUser(context, who),
                      child: Text('$who wrote:', style: muted),
                    ),
                  if (source?.arg != null)
                    GestureDetector(
                      onTap: () => openUrl(context, source.arg!),
                      child: Text(
                        source!.text.trim(),
                        style: muted.copyWith(color: Theme.of(context).colorScheme.primary),
                      ),
                    ),
                ],
              ),
            ...inner.finish(),
          ],
        ),
      ),
    );
  }

  void tag(BBTag t, TextStyle style) {
    switch (t.name) {
      case 'b':
        walk(t.children, style.copyWith(fontWeight: FontWeight.bold));
      case 'i' || 'cur':
        walk(t.children, style.copyWith(fontStyle: FontStyle.italic));
      case 'u':
        walk(t.children, style.copyWith(decoration: TextDecoration.underline));
      case 'del' || 's':
        walk(t.children, style.copyWith(decoration: TextDecoration.lineThrough));
      case 'small' || 'sup' || 'sub':
        walk(t.children, style.copyWith(fontSize: (style.fontSize ?? 14) * .8));
      case 'big':
        walk(t.children, style.copyWith(fontSize: (style.fontSize ?? 14) * 1.35));
      case 'wat':
        spans.add(
          TextSpan(
            text: 'WAT',
            style: style.copyWith(fontSize: 30, fontWeight: FontWeight.bold),
          ),
        );
      case 'n':
        walk(t.children, style);
      case 'm':
        math(t.text, style);
      case 'math':
        block(_DisplayMath(tex: t.text, style: style));
      case 'url':
        final url = (t.arg ?? t.text).trim();
        if (t.arg == null) {
          link(url, style, () => openUrl(context, url));
        } else {
          final label = plainTextOf(t.children);
          link(label.isEmpty ? url : label, style, () => openUrl(context, url));
        }
      case 'user':
        final name = t.text.trim();
        link(name, style.copyWith(fontWeight: FontWeight.w600), () => openUser(context, name));
      case 'project':
        final name = t.text.trim();
        link(name, style.copyWith(fontWeight: FontWeight.w600), () => openProject(context, name));
      case 'wiki':
        // a language code: anything else would make the link point to another host
        final arg = (t.arg ?? '').trim().toLowerCase();
        final lang = RegExp(r'^[a-z]{2,3}(-[a-z]+)?$').hasMatch(arg) ? arg : 'en';
        final page = plainTextOf(t.children);
        link(page, style, () => openUrl(context, 'https://$lang.wikipedia.org/wiki/${Uri.encodeComponent(page)}'));
      case 'hr':
        block(const Divider());
      case 'img':
        final url = t.text.trim();
        block(_Image(url));
      case 'yt' || 'youtube' || 'video':
        video(t.text.trim(), style);
      case 'twitter' || 'music' || 'gist':
        final v = t.text.trim();
        final url = t.name == 'gist' && !v.startsWith('http') ? 'https://gist.github.com/$v' : v;
        if (url.startsWith('http')) {
          link(url, style, () => openUrl(context, url));
        } else {
          text(v, style);
        }
      case 'code' || 'c':
        block(_Code(code: t.text, lang: t.arg ?? ''));
      case 'quote' || 'commentquote':
        _quote(t);
      case 'spoiler' || 'hide':
        final inner = _Builder(context, recognizers, base)..walk(t.children, base);
        block(_Spoiler(label: t.arg == null ? 'Spoiler' : 'Spoiler: ${plainText(t.arg!)}', children: inner.finish()));
      case 'center' || 'right' || 'left':
        final inner = _Builder(context, recognizers, base)..walk(t.children, style);
        final align = t.name == 'center'
            ? CrossAxisAlignment.center
            : (t.name == 'right' ? CrossAxisAlignment.end : CrossAxisAlignment.start);
        block(Column(crossAxisAlignment: align, children: inner.finish()));
      case 'list':
        final attrs = t.arg ?? '';
        final type = RegExp('type="?(1|a|i)').firstMatch(attrs)?[1];
        final start = int.tryParse(RegExp(r'start="?(-?\d+)').firstMatch(attrs)?[1] ?? '') ?? 1;
        final items = t.children.whereType<BBTag>().where((c) => c.name == '*').toList();
        var i = start;
        block(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.only(left: 6, bottom: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 24, child: Text(_marker(type, i++), style: base)),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _inner(item.children)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      default:
        text(t.raw, style);
    }
  }

  List<Widget> _inner(List<BBNode> nodes) {
    return (_Builder(context, recognizers, base)..walk(nodes, base)).finish();
  }

  static String _marker(String? type, int i) {
    switch (type) {
      case '1':
        return '$i.';
      case 'a':
        return '${String.fromCharCode(96 + ((i - 1) % 26) + 1)}.';
      case 'i':
        return '${_roman(i)}.';
    }
    return '•';
  }

  static String _roman(int number) {
    var n = number;
    if (n <= 0) return '$n';
    const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const s = ['m', 'cm', 'd', 'cd', 'c', 'xc', 'l', 'xl', 'x', 'ix', 'v', 'iv', 'i'];
    final b = StringBuffer();
    for (var k = 0; k < v.length; k++) {
      while (n >= v[k]) {
        b.write(s[k]);
        n -= v[k];
      }
    }
    return b.toString();
  }
}

TextStyle _texFallback(TextStyle style) => style.merge(monospace).copyWith(fontStyle: FontStyle.italic);

/// A display formula, `[math]…[/math]`: centered on its own line, scrolling when it is wider.
class _DisplayMath extends StatelessWidget {
  const new({required this.tex, required this.style});
  final String tex;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final source = tex.trim();
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: constraints.maxWidth),
          child: Center(
            child: Math.tex(
              source,
              textStyle: style,
              onErrorFallback: (_) => Text(source, style: _texFallback(style)),
            ),
          ),
        ),
      ),
    );
  }
}

String plainTextOf(List<BBNode> nodes) =>
    nodes.map((n) => n is BBText ? n.text : plainTextOf((n as BBTag).children)).join().trim();

class _Image extends StatelessWidget {
  const new(this.url);
  final String url;

  @override
  Widget build(BuildContext context) {
    if (!url.startsWith('http')) return Text(url);
    return GestureDetector(
      onTap: () => openImage(context, url),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: UserImage(
            url,
            alignment: Alignment.centerLeft,
            placeholder: (_) =>
                const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
            error: (_) => TextButton.icon(
              onPressed: () => openUrl(context, url),
              icon: const Icon(Icons.broken_image_outlined),
              label: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
      ),
    );
  }
}

class _Video extends StatelessWidget {
  const new({required this.id, required this.url});
  final String id;
  final String url;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => openUrl(context, url),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CachedNetworkImage(
                imageUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => Container(color: Colors.black),
              ),
              const Center(child: Icon(Icons.play_circle_fill, size: 64, color: Colors.white)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A video of the media host: its poster with the play button. It plays in its place in the wide
/// layout; in the other one [openUrl] plays it.
class MediaVideo extends StatelessWidget {
  const new({super.key, required this.id, required this.url});
  final String id;
  final String url;

  @override
  Widget build(BuildContext context) {
    final base = url.substring(0, url.length - '$id.webm'.length);
    final poster = Stack(
      alignment: Alignment.center,
      children: [
        CachedNetworkImage(
          imageUrl: '$base$id.poster.webp',
          fit: BoxFit.contain,
          placeholder: (_, _) => Container(color: Colors.black, height: 200),
          errorWidget: (_, _, _) => Container(color: Colors.black, height: 200),
        ),
        const Icon(Icons.play_circle_fill, size: 64, color: Colors.white),
      ],
    );
    if (playsVideos && isWide(context)) return InlineVideo(url: url, poster: poster);
    return GestureDetector(
      onTap: () => openUrl(context, url),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: ClipRRect(borderRadius: BorderRadius.circular(8), child: poster),
      ),
    );
  }
}

/// A video file of another host: it has no poster, so the play button over the name of the file
/// and its host. It plays like [MediaVideo]. Nothing is loaded from the host before that.
class VideoFile extends StatelessWidget {
  const new({super.key, required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.parse(url);
    final poster = Container(
      color: Colors.black,
      height: 200,
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.play_circle_fill, size: 64, color: Colors.white),
          const SizedBox(height: 8),
          Text(
            '${uri.pathSegments.last} · ${uri.host}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
    if (playsVideos && isWide(context)) return InlineVideo(url: url, poster: poster);
    return GestureDetector(
      onTap: () => openUrl(context, url),
      child: ClipRRect(borderRadius: BorderRadius.circular(8), child: poster),
    );
  }
}

/// Languages known by highlight.js, for the aliases used on NERDZ.
const _langAliases = {
  'c++': 'cpp',
  'js': 'javascript',
  'py': 'python',
  'sh': 'bash',
  'shell': 'bash',
  'html': 'xml',
  'golang': 'go',
  'rb': 'ruby',
  'cs': 'csharp',
  'c#': 'csharp',
  'kt': 'kotlin',
  'ts': 'typescript',
  'rs': 'rust',
  'text': 'plaintext',
};

/// The colours of the code. Not the widget of flutter_highlight: its text can't be selected.
List<TextSpan> _highlighted(List<Node> nodes, Map<String, TextStyle> theme) => [
  for (final n in nodes)
    TextSpan(
      text: n.value,
      style: theme[n.className],
      children: n.children == null ? null : _highlighted(n.children!, theme),
    ),
];

class _Code extends StatelessWidget {
  const new({required this.code, required this.lang});
  final String code;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final nc = context.nc;
    final language = _langAliases[lang.toLowerCase()] ?? lang.toLowerCase();
    final theme = dark ? atomOneDarkTheme : atomOneLightTheme;
    final trimmed = code.replaceAll(RegExp(r'^\n+|\s+$'), '');
    List<TextSpan> spans;
    try {
      final source = trimmed.replaceAll('\t', ' ' * 8);
      spans = _highlighted(highlight.parse(source, language: language.isEmpty ? 'plaintext' : language).nodes!, theme);
    } on Object catch (_) {
      spans = [TextSpan(text: trimmed)];
    }
    final body = Padding(
      padding: const EdgeInsets.all(10),
      child: Text.rich(
        TextSpan(children: spans),
        style: monospace.copyWith(fontSize: 13, height: 1.35, color: theme['root']?.color),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: nc.codeBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: nc.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionContainer.disabled(
            child: Row(
              children: [
                const SizedBox(width: 10),
                Text(lang.isEmpty ? 'code' : lang, style: TextStyle(color: nc.muted, fontSize: 12)),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Copy',
                  iconSize: 16,
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: trimmed));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copied')));
                  },
                ),
              ],
            ),
          ),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: body),
        ],
      ),
    );
  }
}

class _Spoiler extends StatefulWidget {
  const new({required this.label, required this.children});
  final String label;
  final List<Widget> children;

  @override
  State<_Spoiler> createState() => _SpoilerState();
}

class _SpoilerState extends State<_Spoiler> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final nc = context.nc;
    return Container(
      decoration: BoxDecoration(
        color: nc.quoteBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: nc.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(_open ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 16, color: nc.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectionContainer.disabled(
                      child: Text(
                        widget.label,
                        style: TextStyle(color: nc.muted, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children),
            ),
        ],
      ),
    );
  }
}

/// The first tag named [name] in [nodes], at any depth.
BBTag? _find(List<BBNode> nodes, String name) {
  for (final n in nodes.whereType<BBTag>()) {
    if (n.name == name) return n;
    final inner = _find(n.children, name);
    if (inner != null) return inner;
  }
  return null;
}
