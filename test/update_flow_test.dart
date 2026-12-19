import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:personal_hymns_library/core/localization/app_localizations.dart';
import 'package:personal_hymns_library/presentation/widgets/update_flow.dart';
import 'package:personal_hymns_library/services/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late UpdateService service;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = UpdateService(
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'tag_name': 'v1.3.0+4',
            'body': 'New things',
            'assets': [
              {
                'name': 'melodiox-1.3.0+4-release.apk',
                'browser_download_url': 'https://example.com/a.apk',
                'size': 3,
              },
            ],
          }),
          200,
        ),
      ),
      packageInfoProvider: () async => PackageInfo(
        appName: 'Melodiox',
        packageName: 'com.personalhymns.personal_hymns_library',
        version: '1.2.0',
        buildNumber: '3',
      ),
      temporaryDirectoryProvider: () async => Directory.systemTemp,
    );
  });

  Future<void> openDialog(WidgetTester tester, {required bool manual}) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  checkAndPresentUpdate(context, service, manual: manual),
              child: const Text('check'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('check'));
    await tester.pumpAndSettle();
  }

  testWidgets('offers Later, Save APK and Update', (tester) async {
    await openDialog(tester, manual: true);

    expect(find.text('Melodiox 1.3.0 is available.'), findsOneWidget);
    expect(find.text('New things'), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);
    expect(find.text('Save APK'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
  });

  testWidgets('Later on the launch check skips that build next time',
      (tester) async {
    await openDialog(tester, manual: false);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getInt('update.dismissedBuild'), 4);
  });
}
