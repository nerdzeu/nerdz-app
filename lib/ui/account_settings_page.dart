import 'dart:async';
import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/config.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/avatar_editor.dart';
import 'package:provider/provider.dart';

/// The labels and hints of the contacts of a profile.
const _contactLabels = {
  'website': ('Website', 'https://…'),
  'github': ('GitHub', 'https://github.com/username'),
  'telegram': ('Telegram', 'username'),
  'jabber': ('Jabber', 'user@server'),
  'skype': ('Skype', 'username'),
  'steam': ('Steam', 'username'),
  'facebook': ('Facebook', 'https://www.facebook.com/username'),
  'twitter': ('Twitter / X', 'https://x.com/username'),
  'userscript': ('Userscript', 'https://… (run by the website)'),
};

/// The fields of [current] that differ from [original]: what PUT /me/settings has to change.
Map<String, Object> settingsChanges(Settings original, Settings current) {
  final before = original.toJson();
  final changes = <String, Object>{};
  current.toJson().forEach((k, v) {
    if (jsonEncode(before[k]) != jsonEncode(v)) changes[k] = v;
  });
  return changes;
}

/// The preferences of the profile and of the account: what the website changes in Preferences,
/// but the username, the email and the password.
class AccountSettingsPage extends StatefulWidget {
  const new({super.key});

  @override
  State<AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<AccountSettingsPage> with DraftHolder {
  Settings? _original;
  Settings? _s;
  Object? _error;
  bool _saving = false;
  final _text = <String, TextEditingController>{};
  final _interest = TextEditingController();

  NerdzApi get api => context.read<NerdzApi>();

  @override
  Iterable<TextEditingController> get draftFields => [_interest];

  /// The other fields start with the values of the settings.
  @override
  bool get hasDraft => super.hasDraft || (_s != null && _changes.isNotEmpty);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    _interest.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await api.settings();
      if (!mounted) return;
      setState(() {
        _original = s;
        _s = Settings.fromJson({...s.toJson(), 'languages': s.languages, 'timezones': s.timezones});
        _error = null;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// The controller of a text field, created with the value of the setting.
  TextEditingController _controller(String key, String value) =>
      _text.putIfAbsent(key, () => TextEditingController(text: value));

  Map<String, Object> get _changes => settingsChanges(_original!, _s!);

  Future<void> _save() async {
    final changes = _changes;
    if (changes.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    try {
      await api.updateSettings(changes);
      if (!mounted) return;
      unawaited(context.read<AppState>().refreshMe());
      showInfo(context, 'Settings saved');
      Navigator.of(context).pop();
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickBirthDate() async {
    final s = _s!;
    final current = DateTime.tryParse(s.birthDate) ?? DateTime(2000);
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) setState(() => s.birthDate = DateFormat('yyyy-MM-dd').format(picked));
  }

  void _addInterest() {
    final v = _interest.text.trim();
    final s = _s!;
    if (v.isEmpty || s.interests.any((i) => i.toLowerCase() == v.toLowerCase())) return;
    setState(() => s.interests = [...s.interests, v]);
    _interest.clear();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return PopScope(
      canPop: s == null || _changes.isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirm(context, 'Discard the changes?', action: 'Discard') && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Profile and account'),
          actions: [
            if (s != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Save'),
                ),
              ),
          ],
        ),
        body: s == null
            ? (_error != null
                  ? EmptyState(icon: Icons.error_outline, message: '$_error', onRetry: _load)
                  : const Center(child: CircularProgressIndicator()))
            : _form(s),
      ),
    );
  }

  Widget _field(
    String key,
    String label,
    String value,
    void Function(String) onChanged, {
    String? hint,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: TextField(
      key: ValueKey('setting-$key'),
      controller: _controller(key, value),
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 4,
      decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
      onChanged: (v) => setState(() => onChanged(v)),
    ),
  );

  Widget _form(Settings s) {
    final theme = Theme.of(context);
    String language(String code) => languageName(code);
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const _Section('Profile'),
        if (context.watch<AppState>().me case final me?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Row(
              children: [
                AvatarEditor(info: me.info, size: 72),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    'Your profile picture: the central square of an image. It changes at once.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        _field(
          'biography',
          'Biography',
          s.biography,
          (v) => s.biography = v,
          hint: MessageFormat.markdown ? 'Markdown works here' : 'BBCode works here',
          lines: 3,
        ),
        _field('quotes', 'Quotes', s.quotes, (v) => s.quotes = v, hint: 'One per line', lines: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Text('Interests', style: theme.textTheme.labelLarge),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 6,
            children: [
              for (final i in s.interests)
                InputChip(
                  label: Text(i),
                  onDeleted: () => setState(() => s.interests = s.interests.where((o) => o != i).toList()),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: TextField(
            key: const ValueKey('setting-interest'),
            controller: _interest,
            decoration: InputDecoration(
              hintText: 'Add an interest',
              isDense: true,
              suffixIcon: IconButton(tooltip: 'Add', icon: const Icon(Icons.add), onPressed: _addInterest),
            ),
            onSubmitted: (_) => _addInterest(),
          ),
        ),
        const _Section('Contacts'),
        for (final c in Settings.contactFields)
          _field(
            c,
            _contactLabels[c]?.$1 ?? c,
            s.contacts[c] ?? '',
            (v) => s.contacts = {...s.contacts, c: v},
            hint: _contactLabels[c]?.$2,
          ),
        const _Section('Account'),
        _field('name', 'Name', s.name, (v) => s.name = v),
        _field('surname', 'Surname', s.surname, (v) => s.surname = v),
        ListTile(
          leading: const Icon(Icons.cake_outlined),
          title: const Text('Birth date'),
          subtitle: Text(s.birthDate.isEmpty ? 'Not set' : s.birthDate),
          onTap: _pickBirthDate,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Autocomplete<String>(
            key: const ValueKey('setting-timezone'),
            initialValue: TextEditingValue(text: s.timezone),
            optionsBuilder: (v) {
              final q = v.text.toLowerCase().replaceAll(' ', '_');
              return q.isEmpty ? s.timezones : s.timezones.where((z) => z.toLowerCase().contains(q));
            },
            onSelected: (z) => setState(() => s.timezone = z),
            fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
              controller: controller,
              focusNode: focus,
              decoration: const InputDecoration(
                labelText: 'Time zone',
                hintText: 'Europe/Rome',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => onSubmit(),
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.alternate_email),
          title: const Text('Username, email and password'),
          subtitle: const Text('Change them on the website, that confirms them by email'),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => openUrl(context, '${Config.siteUrl}/preferences.php'),
        ),
        const _Section('Privacy'),
        SwitchListTile(
          title: const Text('Show when I am online'),
          value: s.viewonline,
          onChanged: (v) => setState(() => s.viewonline = v),
        ),
        SwitchListTile(
          title: const Text('Closed board'),
          subtitle: const Text('Only the users in your whitelist can write on your profile'),
          value: s.closed,
          onChanged: (v) => setState(() => s.closed = v),
        ),
        SwitchListTile(
          title: const Text('Private profile'),
          subtitle: const Text('Only logged in users can see your profile'),
          value: s.private,
          onChanged: (v) => setState(() => s.private = v),
        ),
        if (s.languages.isNotEmpty) ...[
          const _Section('Languages'),
          ListTile(
            title: const Text('Language of my posts'),
            subtitle: const Text('The default of a new post'),
            trailing: DropdownButton<String>(
              key: const ValueKey('setting-lang'),
              value: s.languages.contains(s.lang) ? s.lang : null,
              items: [for (final l in s.languages) DropdownMenuItem(value: l, child: Text(language(l)))],
              onChanged: (l) => setState(() => s.lang = l!),
            ),
          ),
          ListTile(
            title: const Text('Language of the website'),
            subtitle: const Text('Its menus and texts'),
            trailing: DropdownButton<String>(
              key: const ValueKey('setting-boardLang'),
              value: s.languages.contains(s.boardLang) ? s.boardLang : null,
              items: [for (final l in s.languages) DropdownMenuItem(value: l, child: Text(language(l)))],
              onChanged: (l) => setState(() => s.boardLang = l!),
            ),
          ),
        ],
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const new(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
    ),
  );
}

/// The users the current user blacklisted or whitelisted, with a button to remove each.
class UserListsPage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Blacklist and whitelist'),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Blacklist'),
            Tab(text: 'Whitelist'),
          ],
        ),
      ),
      body: const TabBarView(
        children: [
          _UserList(
            what: 'blacklist',
            empty: 'Nobody in your blacklist.\nBlacklist a user from the menu of their profile.',
          ),
          _UserList(
            what: 'whitelist',
            empty: 'Nobody in your whitelist.\nWith a closed board, only these users write on your profile.',
          ),
        ],
      ),
    ),
  );
}

class _UserList extends StatefulWidget {
  const new({required this.what, required this.empty});
  final String what;
  final String empty;

  @override
  State<_UserList> createState() => _UserListState();
}

class _UserListState extends State<_UserList> {
  late Future<List<Info>> _users;

  NerdzApi get api => context.read<NerdzApi>();

  @override
  void initState() {
    super.initState();
    _users = api.myList(widget.what);
  }

  Future<void> _remove(Info u) async {
    final blacklist = widget.what == 'blacklist';
    if (!await confirm(
      context,
      blacklist ? 'Remove ${u.username} from your blacklist?' : 'Remove ${u.username} from your whitelist?',
      action: 'Remove',
    )) {
      return;
    }
    try {
      blacklist ? await api.blacklist(u.id, false) : await api.whitelist(u.id, false);
      if (mounted) setState(() => _users = api.myList(widget.what));
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Info>>(
    future: _users,
    builder: (context, snap) {
      if (snap.hasError) {
        return EmptyState(
          icon: Icons.error_outline,
          message: '${snap.error}',
          onRetry: () => setState(() => _users = api.myList(widget.what)),
        );
      }
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final users = snap.data!;
      if (users.isEmpty) return EmptyState(icon: Icons.group_outlined, message: widget.empty);
      return ListView(
        children: [
          for (final u in users)
            ListTile(
              leading: Avatar(info: u, size: 40),
              title: Text(u.username, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: u.name.isEmpty ? null : Text(u.name),
              onTap: () => openUser(context, u.id),
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: () => _remove(u),
              ),
            ),
        ],
      );
    },
  );
}
