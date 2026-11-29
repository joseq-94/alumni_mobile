import 'dart:convert';
import 'dart:io';

import 'package:alumni_mobile/models/feed_page.dart';
import 'package:alumni_mobile/models/feed_post.dart';
import 'package:alumni_mobile/models/user_profile.dart';
import 'package:alumni_mobile/services/alumni_datasource.dart';
import 'package:alumni_mobile/services/api_datasource.dart';
import 'package:alumni_mobile/services/offline_cache_datasource.dart';
import 'package:alumni_mobile/views/widgets/offline_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const connectionMessage =
    'Unable to connect. Check your connection and try again.';

FeedPost post(int id) => FeedPost(
  id: id,
  title: 'Post $id',
  body: 'Body of post $id',
  authorName: 'Alumni team',
  createdAt: DateTime.utc(2026, 11, id),
);

// A controllable API stand-in: `offline` simulates a lost connection and
// `failWith` simulates any other server error.
class FakeSource implements AlumniDataSource {
  bool offline = false;
  DataSourceException? failWith;
  int signOutCalls = 0;
  UserProfile profile = UserProfile(
    id: 1,
    name: 'Alex',
    email: 'alex@example.com',
    bio: 'Saved bio',
  );

  Future<T> _call<T>(T Function() value) async {
    if (offline) throw DataSourceException(connectionMessage);
    if (failWith case final error?) throw error;
    return value();
  }

  @override
  Future<UserProfile> signIn(String email, String password) =>
      _call(() => profile);

  @override
  Future<void> signOut() async => signOutCalls++;

  @override
  Future<UserProfile> readProfile() => _call(() => profile);

  @override
  Future<UserProfile> updateProfile(String name, String bio) => _call(
    () => profile = UserProfile(
      id: profile.id,
      name: name,
      email: profile.email,
      bio: bio,
    ),
  );

  @override
  Future<FeedPage> readFeed(int page) => _call(
    () => FeedPage(
      posts: [post(page * 10)],
      nextPage: page < 2 ? page + 1 : null,
    ),
  );

  @override
  Future<FeedPost> readPost(int id) => _call(() => post(id));

  @override
  void dispose() {}
}

void main() {
  late Directory directory;
  late Box<dynamic> box;
  late FakeSource fake;
  late OfflineStatus status;
  late OfflineCacheDataSource source;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('alumni_offline_test_');
    Hive.init(directory.path);
    box = await Hive.openBox(OfflineCacheDataSource.boxName);
    fake = FakeSource();
    status = OfflineStatus();
    source = OfflineCacheDataSource(fake, box, status);
  });

  tearDown(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('saved profile, feed pages and opened posts are used offline', () async {
    await source.signIn('alex@example.com', 'secret');
    await source.readFeed(1);
    await source.readFeed(2);
    await source.readPost(10);
    expect(status.showingSavedData, isFalse);

    fake.offline = true;
    expect((await source.readProfile()).bio, 'Saved bio');
    final first = await source.readFeed(1);
    expect(first.posts.map((item) => item.id), [10]);
    expect(first.nextPage, 2);
    expect((await source.readFeed(2)).posts.single.id, 20);
    expect((await source.readPost(10)).body, 'Body of post 10');
    expect(status.showingSavedData, isTrue);

    fake.offline = false;
    await source.readFeed(1);
    expect(status.showingSavedData, isFalse);
  });

  test('a fresh first page replaces older saved pages', () async {
    await source.signIn('alex@example.com', 'secret');
    await source.readFeed(1);
    await source.readFeed(2);
    await source.readFeed(1);

    fake.offline = true;
    expect((await source.readFeed(1)).posts.single.id, 10);
    await expectLater(source.readFeed(2), throwsA(isA<DataSourceException>()));
  });

  test('saving the profile offline is refused and changes nothing', () async {
    await source.signIn('alex@example.com', 'secret');
    fake.offline = true;
    await expectLater(
      source.updateProfile('Offline name', 'Offline bio'),
      throwsA(
        isA<DataSourceException>().having(
          (error) => error.message,
          'message',
          OfflineCacheDataSource.offlineSaveMessage,
        ),
      ),
    );
    expect(fake.profile.name, 'Alex');
    expect((await source.readProfile()).name, 'Alex');
  });

  test('without saved data the normal connection error is shown', () async {
    await source.signIn('alex@example.com', 'secret');
    fake.offline = true;
    await expectLater(
      source.readPost(99),
      throwsA(
        isA<DataSourceException>().having(
          (error) => error.message,
          'message',
          connectionMessage,
        ),
      ),
    );
    expect(status.showingSavedData, isFalse);
  });

  test(
    'expired sessions and server errors are not hidden by saved data',
    () async {
      await source.signIn('alex@example.com', 'secret');
      await source.readFeed(1);

      fake.failWith = DataSourceException(
        'Your session has expired.',
        sessionExpired: true,
      );
      await expectLater(
        source.readFeed(1),
        throwsA(
          isA<DataSourceException>().having(
            (error) => error.sessionExpired,
            'sessionExpired',
            isTrue,
          ),
        ),
      );

      fake.failWith = DataSourceException('This item is no longer available.');
      await expectLater(
        source.readFeed(1),
        throwsA(isA<DataSourceException>()),
      );
      expect(status.showingSavedData, isFalse);
    },
  );

  test('logout and a different account delete saved data', () async {
    await source.signIn('alex@example.com', 'secret');
    await source.readFeed(1);
    await source.signOut();
    expect(box.isEmpty, isTrue);
    expect(fake.signOutCalls, 1);

    await source.signIn('alex@example.com', 'secret');
    await source.readFeed(1);
    fake.profile = UserProfile(id: 2, name: 'Sam', email: 'sam@example.com');
    await source.signIn('sam@example.com', 'secret');
    expect(box.get('feed:1'), isNull);
    expect(box.get('owner'), 2);
  });

  test(
    'restored sessions are recorded; a rejected token clears saved data',
    () async {
      final restored = await source.restoreSession(() async => fake.profile);
      expect(restored?.id, 1);
      expect(box.get('owner'), 1);
      await source.readFeed(1);

      expect(await source.restoreSession(() async => null), isNull);
      expect(box.isEmpty, isTrue);
    },
  );

  test('ApiDataSource network failures fall back to saved data', () async {
    var connected = true;
    final api = ApiDataSource(
      'https://example.com/api/mobile',
      client: MockClient((request) async {
        if (!connected) throw http.ClientException('No route to host');
        final body = switch (request.url.path) {
          '/api/mobile/login' => {
            'token': 'fictional-token',
            'data': {
              'id': 1,
              'name': 'Alex',
              'email': 'alex@example.com',
              'bio': '',
              'picture_url': null,
            },
          },
          _ => {
            'data': [post(5).toMap()],
            'next_page': null,
          },
        };
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final cached = OfflineCacheDataSource(api, box, status);
    await cached.signIn('alex@example.com', 'secret');
    await cached.readFeed(1);

    connected = false;
    // Locks the message this cache relies on to recognise a lost connection.
    await expectLater(
      api.readFeed(1),
      throwsA(predicate<Object>(OfflineCacheDataSource.isOfflineError)),
    );
    expect((await cached.readFeed(1)).posts.single.id, 5);
    expect(status.showingSavedData, isTrue);
    api.dispose();
  });

  testWidgets('banner shows only while saved data is displayed', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: OfflineBanner())),
    );
    expect(find.text(OfflineBanner.message), findsNothing);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: status,
        child: const MaterialApp(home: Scaffold(body: OfflineBanner())),
      ),
    );
    expect(find.text(OfflineBanner.message), findsNothing);

    await tester.runAsync(() async {
      await source.signIn('alex@example.com', 'secret');
      await source.readFeed(1);
      fake.offline = true;
      await source.readFeed(1);
    });
    await tester.pump();
    expect(find.text(OfflineBanner.message), findsOneWidget);

    await tester.runAsync(() async {
      fake.offline = false;
      await source.readFeed(1);
    });
    await tester.pump();
    expect(find.text(OfflineBanner.message), findsNothing);
  });
}
