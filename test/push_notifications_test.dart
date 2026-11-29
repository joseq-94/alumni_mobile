import 'package:alumni_mobile/app.dart';
import 'package:alumni_mobile/models/alumni_model.dart';
import 'package:alumni_mobile/models/settings_model.dart';
import 'package:alumni_mobile/services/alumni_datasource.dart';
import 'package:alumni_mobile/services/notification_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'feed_flow_test.dart' show FeedTestSource;
import 'widget_test.dart' show MemoryPreferences;

Future<AlumniModel> openApp(
  WidgetTester tester,
  FeedTestSource source, {
  bool signedIn = false,
}) async {
  final model = AlumniModel(source);

  if (signedIn) {
    await model.signIn('admin', 'Password1');
  }

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AlumniModel>(create: (_) => model),
        ChangeNotifierProvider(
          create: (_) => SettingsModel(MemoryPreferences()),
        ),
      ],
      child: const AlumniApp(),
    ),
  );

  await tester.pumpAndSettle();
  return model;
}

Finder appBarTitle(String title) =>
    find.descendant(of: find.byType(AppBar), matching: find.text(title));

void main() {
  setUp(() {
    NotificationService.feedRequested.value = false;
    NotificationService.foregroundMessages.value = 0;
  });

  tearDown(() {
    NotificationService.feedRequested.value = false;
    NotificationService.foregroundMessages.value = 0;
  });

  test('requestFeed records a pending feed request', () {
    expect(NotificationService.feedRequested.value, isFalse);

    NotificationService.requestFeed();

    expect(NotificationService.feedRequested.value, isTrue);
  });

  test('notification initialisation is skipped on Windows', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    try {
      await NotificationService.initialise();

      expect(NotificationService.feedRequested.value, isFalse);
      expect(NotificationService.foregroundMessages.value, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('foreground notification displays a message', (tester) async {
    final source = FeedTestSource();
    await openApp(tester, source, signedIn: true);

    NotificationService.foregroundMessages.value++;

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('New posts are available in the feed.'), findsOneWidget);
    expect(find.text('View feed'), findsOneWidget);
  });

  testWidgets('View feed action opens and refreshes the feed', (tester) async {
    final source = FeedTestSource();
    await openApp(tester, source, signedIn: true);

    expect(appBarTitle('Home'), findsOneWidget);
    expect(source.requestedPages, [1]);

    NotificationService.foregroundMessages.value++;

    // Wait for the SnackBar animation to finish.
    await tester.pump();
    await tester.pumpAndSettle();

    final action = find.widgetWithText(SnackBarAction, 'View feed');

    expect(action, findsOneWidget);
    expect(action.hitTestable(), findsOneWidget);

    await tester.tap(action);
    await tester.pumpAndSettle();

    expect(appBarTitle('Feed'), findsOneWidget);
    expect(find.text('Latest public posts'), findsOneWidget);
    expect(source.requestedPages, [1, 1]);
    expect(NotificationService.feedRequested.value, isFalse);
  });

  testWidgets('notification tap opens feed when already signed in', (
    tester,
  ) async {
    final source = FeedTestSource();
    await openApp(tester, source, signedIn: true);

    expect(appBarTitle('Home'), findsOneWidget);

    NotificationService.requestFeed();
    await tester.pumpAndSettle();

    expect(appBarTitle('Feed'), findsOneWidget);
    expect(source.requestedPages, [1, 1]);
    expect(NotificationService.feedRequested.value, isFalse);
  });

  testWidgets('feed request stays pending until the user signs in', (
    tester,
  ) async {
    final source = FeedTestSource();
    final model = await openApp(tester, source);

    NotificationService.requestFeed();
    await tester.pumpAndSettle();

    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(NotificationService.feedRequested.value, isTrue);
    expect(source.requestedPages, isEmpty);

    await model.signIn('admin', 'Password1');
    await tester.pumpAndSettle();

    expect(appBarTitle('Feed'), findsOneWidget);
    expect(NotificationService.feedRequested.value, isFalse);
    expect(source.requestedPages, [1, 1]);
  });

  testWidgets('pending notification is handled on app startup', (tester) async {
    final source = FeedTestSource();

    NotificationService.requestFeed();

    await openApp(tester, source, signedIn: true);

    expect(appBarTitle('Feed'), findsOneWidget);
    expect(source.requestedPages, [1, 1]);
    expect(NotificationService.feedRequested.value, isFalse);
  });

  testWidgets('notification closes post details and returns to feed', (
    tester,
  ) async {
    final source = FeedTestSource();
    await openApp(tester, source, signedIn: true);

    await tester.tap(find.text('Read the feed'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Read more').first);
    await tester.pumpAndSettle();

    expect(appBarTitle('Post'), findsOneWidget);

    NotificationService.requestFeed();
    await tester.pumpAndSettle();

    expect(appBarTitle('Post'), findsNothing);
    expect(appBarTitle('Feed'), findsOneWidget);
    expect(NotificationService.feedRequested.value, isFalse);
    expect(source.requestedPages, [1, 1]);
  });

  testWidgets('expired session keeps the feed request until login', (
    tester,
  ) async {
    final source = FeedTestSource();
    final model = await openApp(tester, source, signedIn: true);

    source.feedResponse = (_) async {
      throw DataSourceException(
        'Your session has expired.',
        sessionExpired: true,
      );
    };

    NotificationService.requestFeed();
    await tester.pumpAndSettle();

    expect(model.profile, isNull);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(NotificationService.feedRequested.value, isTrue);

    source.feedResponse = null;

    await model.signIn('admin', 'Password1');
    await tester.pumpAndSettle();

    expect(appBarTitle('Feed'), findsOneWidget);
    expect(NotificationService.feedRequested.value, isFalse);
  });
}
