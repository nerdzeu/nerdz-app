import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/page_spec.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/ui/composer_page.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/avatar_editor.dart';
import 'package:nerdz/widgets/message_view.dart';
import 'package:nerdz/widgets/post_list.dart';
import 'package:nerdz/widgets/report_dialog.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

/// A user profile: information and board.
class ProfilePage extends StatefulWidget {
  const new({super.key, required this.id, this.embedded = false});

  /// Numeric id or username.
  final Object id;

  /// Shown as a tab of the home (no back button).
  final bool embedded;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  UserProfile? _user;
  Object? _error;
  final _posts = PostListController();

  NerdzApi get api => context.read<NerdzApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final u = await api.user(widget.id);
      if (mounted) setState(() => _user = u);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  bool get _isMe => _user != null && _user!.info.id == context.read<AppState>().myId;

  Future<void> _follow() async {
    final u = _user!;
    final rel = u.relation;
    if (rel == null) return;
    final next = !rel.following;
    try {
      await api.follow(u.info.id, next);
      await _load();
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _menu(String action) async {
    final u = _user!;
    final rel = u.relation;
    try {
      switch (action) {
        case 'share':
          await SharePlus.instance.share(ShareParams(text: webUrlOfBoard(u.info)));
        case 'browser':
          await openUrl(context, webUrlOfBoard(u.info));
        case 'report':
          await reportContent(context, kind: 'user', target: u.info.id, what: u.info.username);
        case 'blacklist':
          final add = !(rel?.blacklisted ?? false);
          if (add &&
              !await confirm(
                context,
                'Blacklist ${u.info.username}?',
                body: 'They will not be able to write on your profile, comment your posts or send you messages.',
                action: 'Blacklist',
              )) {
            return;
          }
          await api.blacklist(u.info.id, add);
          await _load();
          if (mounted) showInfo(context, add ? 'Blacklisted' : 'Removed from the blacklist');
        case 'whitelist':
          final add = !(rel?.whitelisted ?? false);
          await api.whitelist(u.info.id, add);
          await _load();
          if (mounted) showInfo(context, add ? 'Whitelisted' : 'Removed from the whitelist');
      }
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _write() async {
    final u = _user!;
    final post = await push<Post>(context, _isMe ? const ComposerPage.newPost() : ComposerPage.newPost(board: u.info));
    if (post != null) _posts.prepend(post);
  }

  @override
  Widget build(BuildContext context) {
    final u = _user;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: ColumnTitle(u?.info.username ?? ''),
        actions: [
          if (u != null)
            PopupMenuButton<String>(
              onSelected: _menu,
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'share', child: Text('Share profile')),
                const PopupMenuItem(value: 'browser', child: Text('Open in browser')),
                if (!_isMe) ...[
                  PopupMenuItem(
                    value: 'whitelist',
                    child: Text(u.relation?.whitelisted ?? false ? 'Remove from whitelist' : 'Add to whitelist'),
                  ),
                  PopupMenuItem(
                    value: 'blacklist',
                    child: Text(u.relation?.blacklisted ?? false ? 'Remove from blacklist' : 'Blacklist'),
                  ),
                  const PopupMenuItem(value: 'report', child: Text('Report')),
                ],
              ],
            ),
          ...columnActions(context),
        ],
      ),
      floatingActionButton: u == null || (u.info.closed && !_isMe)
          ? null
          : FloatingActionButton(
              heroTag: 'write-${u.info.id}',
              tooltip: _isMe ? 'New post' : "Write on ${u.info.username}'s profile",
              onPressed: _write,
              child: const Icon(Icons.edit),
            ),
      body: u == null
          ? (_error != null
                ? EmptyState(
                    icon: Icons.person_off_outlined,
                    message: '$_error',
                    onRetry: () {
                      setState(() => _error = null);
                      _load();
                    },
                  )
                : const Center(child: CircularProgressIndicator()))
          : PostList(
              key: ValueKey('user-${u.info.id}'),
              controller: _posts,
              isNew: (e) => e.isOnBoard(BoardType.user, u.info.id),
              header: _header(u),
              emptyMessage: 'No posts yet',
              loader: olderLoader((older) => api.boardPosts(BoardType.user, u.info.id, older: older)),
            ),
    );
  }

  Widget _header(UserProfile u) {
    final nc = context.nc;
    final theme = Theme.of(context);
    final rel = u.relation;
    final contactIcons = {
      'website': Icons.public,
      'github': Icons.code,
      'telegram': Icons.send,
      'twitter': Icons.alternate_email,
      'facebook': Icons.facebook,
      'jabber': Icons.chat,
      'skype': Icons.call,
      'steam': Icons.sports_esports,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Stack(
                  children: [
                    if (_isMe)
                      AvatarEditor(info: u.info, size: 72, onChanged: _load)
                    else
                      Avatar(info: u.info, size: 72),
                    if (u.online)
                      Positioned(
                        right: 2,
                        // the pencil of the user's own picture is at the bottom
                        top: _isMe ? 2 : null,
                        bottom: _isMe ? null : 2,
                        child: Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: nc.good,
                            shape: BoxShape.circle,
                            border: Border.all(color: theme.colorScheme.surface, width: 2),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(u.info.username, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                      if (u.fullName.isNotEmpty) Text(u.fullName, style: TextStyle(color: nc.muted)),
                      if (u.online) OnlineDevices(u.devices),
                      const SizedBox(height: 6),
                      if (rel != null)
                        Wrap(
                          spacing: 14,
                          children: [
                            _count(
                              '${rel.followers}',
                              'followers',
                              () => open<void>(context, PageSpec.people(u.info, 'followers')),
                            ),
                            _count(
                              '${rel.followings}',
                              'following',
                              () => open<void>(context, PageSpec.people(u.info, 'following/users')),
                            ),
                            _count('', 'friends', () => open<void>(context, PageSpec.people(u.info, 'friends'))),
                            _count('', 'media', () => open<void>(context, PageSpec.media(u.info))),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (!_isMe && rel != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: rel.following
                        ? OutlinedButton.icon(
                            onPressed: _follow,
                            icon: const Icon(Icons.check),
                            label: const Text('Following'),
                          )
                        : FilledButton.icon(
                            onPressed: _follow,
                            icon: const Icon(Icons.person_add_alt),
                            label: const Text('Follow'),
                          ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => openConversation(context, u.info),
                      icon: const Icon(Icons.mail_outline),
                      label: const Text('Message'),
                    ),
                  ),
                ],
              ),
              if (rel.follower)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Follows you', style: TextStyle(color: nc.muted, fontSize: 12.5)),
                ),
              if (rel.blacklisted)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('You blacklisted this user', style: TextStyle(color: nc.bad, fontSize: 12.5)),
                ),
            ],
            if (u.biography.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              MessageView(u.biography, collapsedHeight: 200),
            ],
            for (final q in u.quotes) ...[
              const SizedBox(height: 8),
              Text(
                '“${q.trim()}”',
                style: TextStyle(fontStyle: FontStyle.italic, color: nc.muted),
              ),
            ],
            if (u.interests.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final i in u.interests)
                    ActionChip(
                      label: Text(i),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => openHashtag(context, i),
                    ),
                ],
              ),
            ],
            if (u.contacts.isNotEmpty || u.birthday != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 4,
                runSpacing: 0,
                children: [
                  for (final e in u.contacts.entries)
                    TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: nc.muted),
                      onPressed: e.value.startsWith('http') ? () => openUrl(context, e.value) : null,
                      icon: Icon(contactIcons[e.key] ?? Icons.link, size: 16),
                      label: Text(
                        e.value.replaceFirst(RegExp(r'^https?://(www\.)?'), ''),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (u.birthday != null)
                    TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: nc.muted),
                      onPressed: null,
                      icon: const Icon(Icons.cake_outlined, size: 16),
                      label: Text('${u.birthday!.day}/${u.birthday!.month}/${u.birthday!.year}'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _count(String n, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text.rich(
          TextSpan(
            children: [
              if (n.isNotEmpty)
                TextSpan(
                  text: '$n ',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              TextSpan(
                text: label,
                style: TextStyle(color: context.nc.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Online", and what the user is online with, when it is known.
class OnlineDevices extends StatelessWidget {
  const new(this.devices, {super.key});
  final List<String> devices;

  @override
  Widget build(BuildContext context) {
    final color = context.nc.muted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Online', style: TextStyle(color: color)),
        for (final (device, icon, label) in const [
          ('desktop', Icons.computer, 'On a computer'),
          ('mobile', Icons.smartphone, 'On a phone or a tablet'),
        ])
          if (devices.contains(device))
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Tooltip(
                message: label,
                child: Icon(icon, size: 16, color: color, semanticLabel: label),
              ),
            ),
      ],
    );
  }
}
