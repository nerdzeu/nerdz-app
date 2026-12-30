import 'package:material_ui/material_ui.dart';
import 'package:nerdz/config.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/notification_center.dart';
import 'package:nerdz/state/release.dart';
import 'package:nerdz/ui/account_settings_page.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/title_bar.dart';
import 'package:nerdz/widgets/tour.dart';
import 'package:nerdz/widgets/whats_new.dart';
import 'package:provider/provider.dart';

class SettingsPage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final center = context.watch<NotificationCenter>();
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          const _Header('Appearance'),
          RadioGroup<ThemeMode>(
            groupValue: app.themeMode,
            onChanged: (m) => app.setThemeMode(m!),
            child: const Column(
              children: [
                RadioListTile(value: ThemeMode.dark, title: Text('Dark')),
                RadioListTile(value: ThemeMode.light, title: Text('Light')),
                RadioListTile(value: ThemeMode.system, title: Text('Like the system')),
              ],
            ),
          ),
          if (hasTitleBar) const SystemTitleBarTile(),
          if (canBeWide(context)) ...[
            const Divider(),
            const _Header('Desktop layout'),
            // the tour is about what is on screen only there
            if (isWide(context))
              ListTile(
                leading: const Icon(Icons.tour_outlined),
                title: const Text(replayTour),
                subtitle: const Text('The columns, and how to use them'),
                onTap: () => showTour(context),
              ),
            CheckboxListTile(
              title: const Text(tourNextTime),
              value: app.tourWanted,
              onChanged: (v) => app.setTourWanted(v!),
            ),
          ],
          const Divider(),
          const _Header('Notifications'),
          SwitchListTile(
            title: const Text('System notifications'),
            subtitle: Text(switch (center) {
              NotificationCenter(pushActive: true) =>
                'Instant notifications for messages, comments, mentions and followers',
              NotificationCenter(usesPush: true, pushProblem: final String problem) =>
                '$problem. Until then they are shown while the app is open, and checked every 15 minutes in background',
              _ => 'Shown while the app is open, and checked every 15 minutes in background',
            }),
            value: app.notificationsEnabled,
            onChanged: (v) async {
              await app.setNotificationsEnabled(v);
              await center.setEnabled(v);
            },
          ),
          ListTile(
            leading: Icon(center.connected ? Icons.bolt : Icons.bolt_outlined),
            title: Text(center.connected ? 'Live updates connected' : 'Live updates offline, reconnecting…'),
          ),
          const Divider(),
          const _Header('Account'),
          ListTile(
            leading: const Icon(Icons.manage_accounts_outlined),
            title: const Text('Profile and account'),
            subtitle: const Text('Biography, contacts, interests, privacy, languages'),
            onTap: () => push<void>(context, const AccountSettingsPage()),
          ),
          ListTile(
            leading: const Icon(Icons.block_outlined),
            title: const Text('Blacklist and whitelist'),
            onTap: () => push<void>(context, const UserListsPage()),
          ),
          ListTile(
            leading: const Icon(Icons.apps_outlined),
            title: const Text('Authorized applications'),
            subtitle: const Text('Revoke the access of this app from the website'),
            onTap: () => openUrl(context, '${Config.siteUrl}/preferences.php'),
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Log out'),
            onTap: () async {
              if (!await confirm(context, 'Log out?', action: 'Log out')) return;
              await center.stop();
              await app.logout();
              if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            },
          ),
          // Google Play requires a way to delete the account from the app: it is done on the
          // website, and this page of the terms explains how.
          ListTile(
            leading: Icon(Icons.person_remove_outlined, color: Theme.of(context).colorScheme.error),
            title: const Text('Delete account'),
            subtitle: const Text('On the website: your account and your data, for good'),
            onTap: () => openUrl(context, '${Config.siteUrl}/terms.php#delete-account'),
          ),
          const Divider(),
          const _Header('About'),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('NERDZ'),
            subtitle: Text('The app of ${Uri.parse(Config.siteUrl).host}'),
            onTap: () => showAboutDialog(
              context: context,
              applicationName: 'NERDZ',
              applicationVersion: app.release?.version,
              applicationLegalese: 'AGPL-3.0',
            ),
          ),
          if (app.release case final release?) ..._buildInfo(context, release),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Report a bug'),
            subtitle: const Text('In the project $issueBoard'),
            onTap: () => openProject(context, issueBoard),
          ),
          ListTile(
            leading: const Icon(Icons.help_outline),
            title: const Text('FAQ and terms'),
            onTap: () => openUrl(context, '${Config.siteUrl}/faq.php'),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy policy'),
            onTap: () => openUrl(context, '${Config.siteUrl}/terms.php#privacy'),
          ),
        ],
      ),
    );
  }
}

/// The version, with its changelog, and the commit it was built from: the app is open source,
/// anyone can read the code of the build they run.
List<Widget> _buildInfo(BuildContext context, Release release) {
  final commitUrl = release.commitUrl;
  return [
    ListTile(
      leading: const Icon(Icons.new_releases_outlined),
      title: Text('Version ${release.version}'),
      subtitle: const Text("What's new, the changelog"),
      onTap: () async {
        final notes = await release.notes();
        if (context.mounted) await showWhatsNew(context, release, notes);
      },
    ),
    ListTile(
      leading: const Icon(Icons.commit),
      title: Text(commitUrl == null ? 'Development build' : 'Commit ${release.shortCommit}'),
      subtitle: Text(commitUrl == null ? 'Not built from a release commit' : 'The source code of this build'),
      onTap: () => openUrl(context, commitUrl ?? Release.repoUrl),
    ),
  ];
}

class _Header extends StatelessWidget {
  const new(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
    ),
  );
}
