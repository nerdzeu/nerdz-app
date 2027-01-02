import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/page_spec.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/ui/composer_page.dart';
import 'package:nerdz/ui/project_form_page.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/avatar_editor.dart';
import 'package:nerdz/widgets/message_view.dart';
import 'package:nerdz/widgets/post_list.dart';
import 'package:nerdz/widgets/report_dialog.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

/// A project: information and posts.
class ProjectPage extends StatefulWidget {
  const new({super.key, required this.id});

  /// Numeric id or name.
  final Object id;

  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> {
  ProjectProfile? _project;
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
      final p = await api.project(widget.id);
      if (mounted) setState(() => _project = p);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _follow() async {
    final p = _project!;
    try {
      await api.followProject(p.info.id, !(p.details?.following ?? false));
      await _load();
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  bool get _canWrite {
    final d = _project?.details;
    if (d == null) return false;
    return d.owner || d.member || d.open;
  }

  Future<void> _admin(String action) async {
    final p = _project!;
    switch (action) {
      case 'edit':
        final edited = await push<ProjectProfile>(context, ProjectFormPage(project: p));
        if (edited != null && mounted) setState(() => _project = edited);
      case 'members':
        await push<void>(context, ProjectMembersPage(project: p.info));
        await _load();
      case 'leave':
        final me = context.read<AppState>().myId;
        if (!await confirm(context, 'Leave ${p.info.name}?', action: 'Leave')) return;
        try {
          await api.setMember(p.info.id, me, false);
          await _load();
          if (mounted) showInfo(context, 'You are no longer a member');
        } on Object catch (e) {
          if (mounted) showError(context, e);
        }
      case 'delete':
        if (!await confirmProjectDeletion(context, p.info.name)) return;
        try {
          await api.deleteProject(p.info.id);
          if (!mounted) return;
          showInfo(context, 'Project deleted');
          leavePage(context);
        } on Object catch (e) {
          if (mounted) showError(context, e);
        }
    }
  }

  Future<void> _write() async {
    final post = await push<Post>(
      context,
      ComposerPage.newPost(
        boardType: BoardType.project,
        board: _project!.info,
        canWriteNews: (_project!.details?.owner ?? false) || (_project!.details?.member ?? false),
      ),
    );
    if (post != null) _posts.prepend(post);
  }

  @override
  Widget build(BuildContext context) {
    final p = _project;
    return Scaffold(
      appBar: AppBar(
        title: ColumnTitle(p?.info.name ?? ''),
        actions: [
          if (p != null)
            PopupMenuButton<String>(
              onSelected: (a) {
                if (a == 'share') SharePlus.instance.share(ShareParams(text: webUrlOfBoard(p.info)));
                if (a == 'browser') openUrl(context, webUrlOfBoard(p.info));
                if (a == 'report') reportContent(context, kind: 'project', target: p.info.id, what: p.info.name);
                if (const {'edit', 'members', 'leave', 'delete'}.contains(a)) _admin(a);
              },
              itemBuilder: (_) => [
                if (p.details?.owner ?? false) ...const [
                  PopupMenuItem(value: 'edit', child: Text('Edit project')),
                  PopupMenuItem(value: 'members', child: Text('Manage members')),
                ],
                if (!(p.details?.owner ?? false) && (p.details?.member ?? false))
                  const PopupMenuItem(value: 'leave', child: Text('Leave project')),
                const PopupMenuItem(value: 'share', child: Text('Share project')),
                const PopupMenuItem(value: 'browser', child: Text('Open in browser')),
                if (!(p.details?.owner ?? false)) const PopupMenuItem(value: 'report', child: Text('Report')),
                if (p.details?.owner ?? false) const PopupMenuItem(value: 'delete', child: Text('Delete project')),
              ],
            ),
          ...columnActions(context),
        ],
      ),
      floatingActionButton: _canWrite
          ? FloatingActionButton(
              heroTag: 'project-${p!.info.id}',
              tooltip: 'New post',
              onPressed: _write,
              child: const Icon(Icons.edit),
            )
          : null,
      body: p == null
          ? (_error != null
                ? EmptyState(
                    icon: Icons.folder_off_outlined,
                    message: '$_error',
                    onRetry: () {
                      setState(() => _error = null);
                      _load();
                    },
                  )
                : const Center(child: CircularProgressIndicator()))
          : PostList(
              key: ValueKey('project-${p.info.id}'),
              controller: _posts,
              isNew: (e) => e.isOnBoard(BoardType.project, p.info.id),
              header: _header(p),
              emptyMessage: 'No posts in this project yet',
              loader: olderLoader((older) => api.boardPosts(BoardType.project, p.info.id, older: older)),
            ),
    );
  }

  Widget _header(ProjectProfile p) {
    final d = p.details;
    final photo = d?.photo.isNotEmpty ?? false ? unescapeHtml(d!.photo) : null;
    final nc = context.nc;
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (d?.owner ?? false)
                  AvatarEditor(info: p.info, url: photo, size: 64, onChanged: _load)
                else
                  Avatar(info: p.info, url: photo, size: 64),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.info.name, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                      if (p.info.owner != null)
                        InkWell(
                          onTap: () => openUser(context, p.info.owner!.id),
                          child: Text('by ${p.info.owner!.username}', style: TextStyle(color: nc.muted)),
                        ),
                      if (d != null)
                        Wrap(
                          spacing: 14,
                          children: [
                            InkWell(
                              onTap: () => open<void>(context, PageSpec.people(p.info, 'members')),
                              child: Text('${d.members} members', style: TextStyle(color: nc.muted)),
                            ),
                            InkWell(
                              onTap: () => open<void>(context, PageSpec.people(p.info, 'followers')),
                              child: Text('${d.followers} followers', style: TextStyle(color: nc.muted)),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (d != null) ...[
              const SizedBox(height: 12),
              if (!d.owner && d.following)
                OutlinedButton.icon(onPressed: _follow, icon: const Icon(Icons.check), label: const Text('Following'))
              else if (!d.owner)
                FilledButton.icon(onPressed: _follow, icon: const Icon(Icons.add), label: const Text('Follow')),
              if (d.owner) Text('You own this project', style: TextStyle(color: nc.muted)),
              if (!d.owner && d.member) Text('You are a member', style: TextStyle(color: nc.muted)),
              if (d.description.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                MessageView(d.description, collapsedHeight: 200),
              ],
              if (d.goal.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Goal',
                  style: TextStyle(color: nc.muted, fontWeight: FontWeight.w600),
                ),
                MessageView(d.goal),
              ],
              if (d.website.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => openUrl(context, d.website),
                    icon: const Icon(Icons.public, size: 16),
                    label: Text(d.website),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  children: [
                    if (d.open) const Chip(label: Text('Open to everyone'), visualDensity: VisualDensity.compact),
                    if (!d.visible) const Chip(label: Text('Hidden'), visualDensity: VisualDensity.compact),
                    if (d.private) const Chip(label: Text('Private'), visualDensity: VisualDensity.compact),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
