import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/state/notification_center.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/ui/profile_page.dart';

void main() {
  test('the stream asks to keep the user online only when told', () {
    expect(NotificationCenter.streamProtocols(online: true, mobile: true), [
      'nerdz',
      'nerdz.read',
      'nerdz.feed',
      'nerdz.online',
      'nerdz.mobile',
    ]);
    expect(NotificationCenter.streamProtocols(online: true, mobile: false), [
      'nerdz',
      'nerdz.read',
      'nerdz.feed',
      'nerdz.online',
      'nerdz.desktop',
    ]);
    expect(NotificationCenter.streamProtocols(online: false, mobile: true), ['nerdz', 'nerdz.read']);
  });

  test('the address of the stream has no token: the logs of the servers keep the addresses', () {
    expect(NerdzApi().streamUri().path, endsWith('/stream/me/notifications'));
    expect(NerdzApi().streamUri().hasQuery, isFalse);
  });

  test('the app is on screen when resumed or inactive', () {
    expect(NotificationCenter.isVisible(AppLifecycleState.resumed), isTrue);
    expect(NotificationCenter.isVisible(AppLifecycleState.inactive), isTrue);
    expect(NotificationCenter.isVisible(AppLifecycleState.hidden), isFalse);
    expect(NotificationCenter.isVisible(AppLifecycleState.paused), isFalse);
    expect(NotificationCenter.isVisible(AppLifecycleState.detached), isFalse);
  });

  test('the devices of a profile, none from an API that does not send them', () {
    UserProfile profile(Map<String, Object> personal) => UserProfile.fromJson({
      'info': {'id': 1, 'name': 'ada', 'username': 'ada', 'type': 'user'},
      'personal': personal,
    });
    expect(
      profile({
        'online': true,
        'devices': ['mobile', 'desktop'],
      }).devices,
      ['mobile', 'desktop'],
    );
    expect(profile({'online': true}).devices, isEmpty);
  });

  testWidgets('a profile shows what the user is online with', (tester) async {
    Future<void> show(List<String> devices) =>
        tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.dark), home: OnlineDevices(devices)));
    await show(['mobile']);
    expect(find.byIcon(Icons.smartphone), findsOneWidget);
    expect(find.byIcon(Icons.computer), findsNothing);
    await show(['mobile', 'desktop']);
    expect(find.byIcon(Icons.smartphone), findsOneWidget);
    expect(find.byIcon(Icons.computer), findsOneWidget);
    await show([]);
    expect(find.text('Online'), findsOneWidget);
    expect(find.byType(Icon), findsNothing);
  });
}
