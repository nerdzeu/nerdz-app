import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/bbcode_editor.dart';
import 'package:nerdz/widgets/media_upload.dart';
import 'package:provider/provider.dart';

/// Creates a project, or edits one ([project]) of which the user is the owner. Pops with the
/// project. Its picture is changed from its page (AvatarEditor).
class ProjectFormPage extends StatefulWidget {
  const new({super.key, this.project});

  /// The project to edit: null creates one.
  final ProjectProfile? project;

  @override
  State<ProjectFormPage> createState() => _ProjectFormPageState();
}

class _ProjectFormPageState extends State<ProjectFormPage> with DraftHolder {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _goal;
  late final TextEditingController _website;
  late bool _open;
  late bool _visible;
  late bool _private;
  bool _saving = false;

  bool get _creating => widget.project == null;

  @override
  Iterable<TextEditingController> get draftFields => [_name, _description, _goal, _website];

  @override
  void initState() {
    super.initState();
    final p = widget.project;
    final d = p?.details;
    _name = TextEditingController(text: p == null ? '' : p.info.name);
    _description = DraftController(text: editableText(d?.description ?? ''));
    _goal = TextEditingController(text: editableText(d?.goal ?? ''));
    _website = TextEditingController(text: unescapeHtml(d?.website ?? ''));
    _open = d?.open ?? true;
    _visible = d?.visible ?? true;
    _private = d?.private ?? false;
  }

  @override
  void dispose() {
    for (final c in [_name, _description, _goal, _website]) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, Object> get _fields => {
    if (_creating) 'name': _name.text.trim(),
    'description': _description.text.trim(),
    'goal': _goal.text.trim(),
    'website': _website.text.trim(),
    'open': _open,
    'visible': _visible,
    'private': _private,
  };

  Future<void> _save() async {
    if (uploadsPending(context, _description.text)) return;
    if (_creating && _name.text.trim().length < 2) {
      showError(context, 'The name needs at least 2 characters');
      return;
    }
    if (_description.text.trim().isEmpty) {
      showError(context, 'The description is required');
      return;
    }
    setState(() => _saving = true);
    final api = context.read<NerdzApi>();
    try {
      final project = _creating
          ? await api.createProject(_fields)
          : await api.updateProject(widget.project!.info.id, _fields);
      if (mounted) leavePage(context, project);
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration label(String text, [String? hint]) =>
        InputDecoration(labelText: text, hintText: hint, border: const OutlineInputBorder());
    return Scaffold(
      appBar: AppBar(
        title: ColumnTitle(_creating ? 'New project' : 'Edit project'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_creating ? 'Create' : 'Save'),
            ),
          ),
          if (_creating) ...columnActions(context),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_creating) ...[
              TextField(
                key: const ValueKey('project-name'),
                controller: _name,
                maxLength: 29,
                decoration: label('Name', "It can't change later"),
              ),
              const SizedBox(height: 8),
            ],
            Text('Description', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            BBCodeEditor(controller: _description, hint: 'What the project is about', minLines: 4),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('project-goal'),
              controller: _goal,
              minLines: 2,
              maxLines: 6,
              decoration: label('Goal'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('project-website'),
              controller: _website,
              keyboardType: TextInputType.url,
              decoration: label('Website', 'https://…'),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Open'),
              subtitle: const Text('Everybody can post, not only you and the members'),
              value: _open,
              onChanged: (v) => setState(() => _open = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Visible'),
              subtitle: const Text('Listed and visible to everybody; when off, only to you and the members'),
              value: _visible,
              onChanged: (v) => setState(() => _visible = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Private'),
              subtitle: const Text('Only logged in users can see it'),
              value: _private,
              onChanged: (v) => setState(() => _private = v),
            ),
          ],
        ),
      ),
    );
  }
}

/// The members of a project, for its owner: add and remove them.
class ProjectMembersPage extends StatefulWidget {
  const new({super.key, required this.project});
  final Info project;

  @override
  State<ProjectMembersPage> createState() => _ProjectMembersPageState();
}

class _ProjectMembersPageState extends State<ProjectMembersPage> {
  List<Info>? _members;
  Object? _error;
  bool _busy = false;

  NerdzApi get api => context.read<NerdzApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final members = await api.projectList(widget.project.id, 'members');
      if (mounted) setState(() => _members = members);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _set(int userId, bool add) async {
    setState(() => _busy = true);
    try {
      final members = await api.setMember(widget.project.id, userId, add);
      if (mounted) setState(() => _members = members);
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addUser(String username) async {
    final name = username.trim();
    if (name.isEmpty) return;
    try {
      final u = await api.user(name);
      await _set(u.info.id, true);
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _remove(Info u) async {
    if (!await confirm(context, 'Remove ${u.username} from the members?', action: 'Remove')) return;
    await _set(u.id, false);
  }

  @override
  Widget build(BuildContext context) {
    final members = _members;
    return Scaffold(
      appBar: AppBar(title: ColumnTitle('${widget.project.name} · members')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Autocomplete<UserProfile>(
              displayStringForOption: (u) => u.info.username,
              optionsBuilder: (v) async {
                final q = v.text.trim();
                if (q.length < 2) return const [];
                try {
                  return await api.searchUsers(q);
                } on Object catch (_) {
                  return const [];
                }
              },
              onSelected: (u) => unawaited(_addUser(u.info.username)),
              fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
                key: const ValueKey('member-add'),
                controller: controller,
                focusNode: focus,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: 'Add a member',
                  hintText: 'Username',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: 'Add',
                    icon: const Icon(Icons.person_add_alt),
                    onPressed: () async {
                      await _addUser(controller.text);
                      controller.clear();
                    },
                  ),
                ),
                onSubmitted: (v) async {
                  await _addUser(v);
                  controller.clear();
                },
              ),
            ),
          ),
          Expanded(child: _list(members)),
        ],
      ),
    );
  }

  Widget _list(List<Info>? members) {
    if (members == null) {
      return _error != null
          ? EmptyState(icon: Icons.error_outline, message: '$_error', onRetry: _load)
          : const Center(child: CircularProgressIndicator());
    }
    if (members.isEmpty) {
      return const EmptyState(
        icon: Icons.group_outlined,
        message: 'No members yet.\nMembers write in the project even when it is not open.',
      );
    }
    return ListView(
      children: [
        for (final m in members)
          ListTile(
            leading: Avatar(info: m, size: 40),
            title: Text(m.username, style: const TextStyle(fontWeight: FontWeight.w600)),
            onTap: () => openUser(context, m.id),
            trailing: IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: _busy ? null : () => _remove(m),
            ),
          ),
      ],
    );
  }
}

/// Asks to type the name of the project before deleting it, with its posts. [name] is plain.
Future<bool> confirmProjectDeletion(BuildContext context, String name) async {
  final typed = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: Text('Delete $name?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('The project and all its posts are deleted for good. Type its name to confirm.'),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('project-delete-name'),
              controller: typed,
              autofocus: true,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error),
            onPressed: typed.text.trim() == name ? () => Navigator.pop(c, true) : null,
            child: const Text('Delete'),
          ),
        ],
      ),
    ),
  );
  return ok ?? false;
}
