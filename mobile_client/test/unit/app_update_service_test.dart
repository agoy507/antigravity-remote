import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ag_remote_client/core/app_update_service.dart';
import 'package:ag_remote_client/widgets/update_dialog.dart';

class _FakePlatformBridge implements AppUpdatePlatformBridge {
  final Directory updatesDir;
  String shaToReturn;
  bool installAllowed = true;
  String? lastInstalledPath;
  bool openedSettings = false;

  _FakePlatformBridge({
    required this.updatesDir,
    this.shaToReturn = 'deadbeef',
  });

  @override
  Future<AppVersionInfo> getAppVersion() async =>
      const AppVersionInfo(versionCode: 2, versionName: '1.1.0');

  @override
  Future<String> getUpdatesDir() async => updatesDir.path;

  @override
  Future<String> sha256File(String filePath) async => shaToReturn;

  @override
  Future<bool> canInstallPackages() async => installAllowed;

  @override
  Future<void> openInstallPermissionSettings() async {
    openedSettings = true;
  }

  @override
  Future<void> installApk(String filePath) async {
    lastInstalledPath = filePath;
  }
}

class _StreamingMockClient extends http.BaseClient {
  final Future<http.Response> Function(http.Request) handler;
  _StreamingMockClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.Request;
    final resp = await handler(req);
    return http.StreamedResponse(
      Stream<List<int>>.fromIterable([resp.bodyBytes]),
      resp.statusCode,
      headers: resp.headers,
      contentLength: resp.bodyBytes.length,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AppUpdateParser Unit Tests', () {
    test('parses valid manifest matching odd2 screen schema', () {
      const raw = '''
      {
        "versionCode": 5,
        "versionName": "1.2.0",
        "apkUrl": "https://files.agoy507.my.id/download.php?f=APK%2FAntigravityRemote.apk",
        "fileSizeBytes": 123456,
        "sha256": "  ABCDEF123456  ",
        "mandatory": true,
        "releasedAt": "2026-12-02",
        "changelog": ["Fix auto update", ""]
      }
      ''';
      final manifest = AppUpdateParser.parseManifest(raw);
      expect(manifest.versionCode, 5);
      expect(manifest.versionName, '1.2.0');
      expect(manifest.fileSizeBytes, 123456);
      expect(manifest.sha256, 'abcdef123456');
      expect(manifest.mandatory, isTrue);
      expect(manifest.changelog, ['Fix auto update']);
      expect(AppUpdateParser.isNewerVersion(manifest, 2), isTrue);
      expect(AppUpdateParser.isNewerVersion(manifest, 5), isFalse);
      expect(AppUpdateParser.matchesSha256('ABCDEF123456', manifest.sha256), isTrue);
      expect(AppUpdateParser.matchesSha256('wrong', manifest.sha256), isFalse);
    });

    test('rejects invalid versionCode or non-http apkUrl', () {
      expect(
        () => AppUpdateParser.parseManifest('{"versionCode":0,"versionName":"1.0","apkUrl":"https://x/a.apk"}'),
        throwsFormatException,
      );
      expect(
        () => AppUpdateParser.parseManifest('{"versionCode":3,"versionName":"1.2","apkUrl":"ftp://x/a.apk"}'),
        throwsFormatException,
      );
    });
  });

  group('AppUpdateService Tests', () {
    test('checkForUpdates transitions to updateAvailable, upToDate, and idle', () async {
      final tmpDir = Directory.systemTemp.createTempSync('ag_upd_test_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      int remoteVersionCode = 5;
      final client = MockClient((req) async => http.Response(
            jsonEncode({
              'versionCode': remoteVersionCode,
              'versionName': '1.3.0',
              'apkUrl': 'https://files.agoy507.my.id/download.php?f=APK%2FAntigravityRemote.apk',
              'changelog': ['Peningkatan performa'],
            }),
            200,
          ));
      final bridge = _FakePlatformBridge(updatesDir: tmpDir);
      final service = AppUpdateService(
        httpClient: client,
        platformBridge: bridge,
        autoCheckDelay: Duration.zero,
      );
      addTearDown(service.dispose);
      await service.loadSettings();

      await service.checkForUpdates(silentIfUpToDate: true);
      expect(service.state.status, AppUpdateStatus.updateAvailable);
      expect(service.state.manifest?.versionCode, 5);

      service.dismissPrompt();
      remoteVersionCode = 2; // same as current
      await service.checkForUpdates(silentIfUpToDate: true);
      expect(service.state.status, AppUpdateStatus.idle);

      await service.checkForUpdates(silentIfUpToDate: false);
      expect(service.state.status, AppUpdateStatus.upToDate);
    });

    test('downloadAndVerifyUpdate verifies byte size and sha256 before readyToInstall', () async {
      final tmpDir = Directory.systemTemp.createTempSync('ag_dl_test_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final fakeApkBytes = utf8.encode('FAKE_APK_BINARY_PAYLOAD');
      final client = _StreamingMockClient((req) async => http.Response.bytes(fakeApkBytes, 200));
      final bridge = _FakePlatformBridge(updatesDir: tmpDir, shaToReturn: 'abc123');
      final service = AppUpdateService(
        httpClient: client,
        platformBridge: bridge,
        autoCheckDelay: Duration.zero,
      );
      addTearDown(service.dispose);

      // 1. Wrong SHA-256 must fail and clean partial file
      await service.downloadAndVerifyUpdate(UpdateManifest(
        versionCode: 3,
        versionName: '1.2.0',
        apkUrl: 'https://files.agoy507.my.id/download.php?f=APK%2FAntigravityRemote.apk',
        fileSizeBytes: fakeApkBytes.length,
        sha256: 'expected_different_sha',
      ));
      expect(service.state.status, AppUpdateStatus.error);
      expect(service.state.errorMessage, contains('SHA-256'));

      // 2. Matching size & SHA-256 transitions to readyToInstall and installs cleanly
      await service.downloadAndVerifyUpdate(UpdateManifest(
        versionCode: 3,
        versionName: '1.2.0',
        apkUrl: 'https://files.agoy507.my.id/download.php?f=APK%2FAntigravityRemote.apk',
        fileSizeBytes: fakeApkBytes.length,
        sha256: 'abc123',
      ));
      expect(service.state.status, AppUpdateStatus.readyToInstall);
      expect(File(service.state.apkFilePath!).existsSync(), isTrue);

      final installed = await service.installReadyApk();
      expect(installed, isTrue);
      expect(bridge.lastInstalledPath, service.state.apkFilePath);
    });
  });

  group('UpdateDialog Widget Tests', () {
    testWidgets('renders changelog, progress, and readyToInstall permission prompt', (tester) async {
      const manifest = UpdateManifest(
        versionCode: 4,
        versionName: '1.2.0',
        apkUrl: 'https://files.agoy507.my.id/download.php?f=APK%2FAntigravityRemote.apk',
        fileSizeBytes: 5 * 1024 * 1024,
        mandatory: true,
        releasedAt: '2026-12-02',
        changelog: ['Fitur Auto-Update'],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateDialog(
              state: const AppUpdateState(
                status: AppUpdateStatus.updateAvailable,
                manifest: manifest,
              ),
              canInstallPackages: true,
              onDownload: (_) {},
              onInstall: (_) {},
              onOpenInstallPermission: () {},
              onDismiss: () {},
            ),
          ),
        ),
      );

      expect(find.text('Pembaruan Tersedia · v1.2.0'), findsOneWidget);
      expect(find.textContaining('Fitur Auto-Update'), findsOneWidget);
      expect(find.text('Unduh & Pasang'), findsOneWidget);
      expect(find.text('Nanti'), findsNothing); // mandatory hides Nanti

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateDialog(
              state: const AppUpdateState(
                status: AppUpdateStatus.readyToInstall,
                manifest: manifest,
                apkFilePath: '/tmp/app.apk',
              ),
              canInstallPackages: false,
              onDownload: (_) {},
              onInstall: (_) {},
              onOpenInstallPermission: () {},
              onDismiss: () {},
            ),
          ),
        ),
      );
      expect(find.text('Beri Izin'), findsOneWidget);
      expect(find.text('Pasang Sekarang'), findsOneWidget);
    });
  });
}
