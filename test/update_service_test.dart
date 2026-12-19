import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:personal_hymns_library/services/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('melodiox_update_test');
  });

  tearDown(() async {
    if (await temp.exists()) {
      await temp.delete(recursive: true);
    }
  });

  Future<PackageInfo> installed({String buildNumber = '2'}) async =>
      PackageInfo(
        appName: 'Melodiox',
        packageName: 'com.personalhymns.personal_hymns_library',
        version: '1.1.0',
        buildNumber: buildNumber,
      );

  http.Response release({
    required String tag,
    List<Map<String, Object?>>? assets,
    String body = 'Release notes',
  }) =>
      http.Response(
        jsonEncode({
          'tag_name': tag,
          'assets': assets ??
              [
                {
                  'name': 'melodiox-$tag-release.apk',
                  'browser_download_url': 'https://example.com/update.apk',
                  'size': 6,
                },
              ],
          'body': body,
          'html_url': 'https://github.com/Joseph2310/Melodiox/releases/tag/$tag',
        }),
        200,
      );

  UpdateService service(
    MockClientHandler handler, {
    String buildNumber = '2',
    MethodChannel? channel,
  }) =>
      UpdateService(
        httpClient: MockClient(handler),
        packageInfoProvider: () => installed(buildNumber: buildNumber),
        temporaryDirectoryProvider: () async => temp,
        installChannel: channel,
      );

  group('checking', () {
    test('offers a release with a higher build number', () async {
      final update = await service((_) async => release(tag: 'v1.2.0+3'))
          .checkNow();

      expect(update, isNotNull);
      expect(update!.version, '1.2.0');
      expect(update.buildNumber, 3);
      expect(update.downloadUrl, 'https://example.com/update.apk');
      expect(update.releaseNotes, 'Release notes');
      expect(update.sizeBytes, 6);
    });

    test('ignores the same or an older build', () async {
      expect(
        await service((_) async => release(tag: '1.1.0+2')).checkNow(),
        isNull,
      );
      expect(
        await service((_) async => release(tag: '1.0.0+1')).checkNow(),
        isNull,
      );
    });

    test('ignores tags without a build number', () async {
      expect(
        await service((_) async => release(tag: 'v2.0.0')).checkNow(),
        isNull,
      );
    });

    test('ignores releases without an APK asset', () async {
      final update = await service(
        (_) async => release(
          tag: '1.2.0+3',
          assets: [
            {'name': 'notes.txt', 'browser_download_url': 'https://x/y'},
          ],
        ),
      ).checkNow();
      expect(update, isNull);
    });

    test('treats "no releases yet" as up to date', () async {
      expect(
        await service((_) async => http.Response('{}', 404)).checkNow(),
        isNull,
      );
    });

    test('manual check reports network errors', () async {
      final updates = service((_) async => http.Response('oops', 500));
      expect(updates.checkNow(), throwsA(isA<HttpException>()));
    });

    test('background check stays silent on errors', () async {
      final updates = service((_) async => throw const SocketException('x'));
      expect(await updates.checkInBackground(), isNull);
    });

    test('background check runs at most once per interval', () async {
      var calls = 0;
      final updates = service((_) async {
        calls++;
        return release(tag: '1.2.0+3');
      });

      expect(await updates.checkInBackground(), isNotNull);
      expect(await updates.checkInBackground(), isNull);
      expect(calls, 1);
    });

    test('"Later" hides that build from background checks only', () async {
      final updates = service((_) async => release(tag: '1.2.0+3'));
      await updates.markDismissed(3);

      expect(await updates.checkInBackground(), isNull);
      expect(await updates.checkNow(), isNotNull);
    });
  });

  group('downloading', () {
    const update = AppUpdate(
      version: '1.2.0',
      buildNumber: 3,
      downloadUrl: 'https://example.com/update.apk',
      releaseNotes: '',
      releaseUrl: '',
      sizeBytes: 6,
    );

    test('streams the APK to the updates folder and removes old ones',
        () async {
      final old = File('${temp.path}/updates/melodiox-update-2.apk')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      final progress = <int>[];

      final file = await service(
        (_) async => http.Response.bytes([1, 2, 3, 4, 5, 6], 200),
      ).download(update, onProgress: (received, _) => progress.add(received));

      expect(file.path, endsWith('/updates/melodiox-update-3.apk'));
      expect(file.readAsBytesSync(), [1, 2, 3, 4, 5, 6]);
      expect(progress.last, 6);
      expect(old.existsSync(), isFalse);
    });

    test('rejects an incomplete download', () async {
      final updates = service((_) async => http.Response.bytes([1, 2, 3], 200));

      await expectLater(
        updates.download(update),
        throwsA(isA<HttpException>()),
      );
      expect(
        File('${temp.path}/updates/melodiox-update-3.apk').existsSync(),
        isFalse,
      );
    });

    test('fails on a bad status code', () async {
      final updates = service((_) async => http.Response('', 404));
      expect(updates.download(update), throwsA(isA<HttpException>()));
    });
  });

  group('installing', () {
    const channel = MethodChannel('test/app_update');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('passes the APK path to the native installer', () async {
      MethodCall? received;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        received = call;
        return null;
      });

      await service((_) async => http.Response('', 200), channel: channel)
          .install(File('/cache/updates/melodiox-update-3.apk'));

      expect(received?.method, 'installApk');
      expect(received?.arguments, {
        'path': '/cache/updates/melodiox-update-3.apk',
      });
    });

    test('reports when the install permission is needed', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'INSTALL_PERMISSION_REQUIRED');
      });

      expect(
        service((_) async => http.Response('', 200), channel: channel)
            .install(File('/x.apk')),
        throwsA(isA<InstallPermissionRequired>()),
      );
    });
  });
}
