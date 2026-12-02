import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ag_remote_client/core/remote_controller.dart';
import 'package:ag_remote_client/screens/main_remote_screen.dart';
import 'package:ag_remote_client/models/project_info.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('MainRemoteScreen renders tabs and switches between views', (WidgetTester tester) async {
    final mockClient = MockClient((request) async {
      return http.Response(jsonEncode({'data': []}), 200);
    });

    final controller = RemoteController(httpClient: mockClient);
    controller.setSessionForTest(
      host: '127.0.0.1',
      port: 8765,
      token: 'test-token',
      testProjects: [
        const ProjectInfo(
          id: 'apk',
          name: 'APK',
          path: r'D:\Project\AI\APK',
          conversationCount: 8,
          latestModified: '2026-11-08T08:00:00Z',
          isActive: true,
        )
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MainRemoteScreen(controller: controller),
      ),
    );

    // Verify AppBar title and tabs
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.text('Prompt'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);
    expect(find.text('Console'), findsOneWidget);
    expect(find.text('Approvals'), findsOneWidget);
    expect(find.text('System'), findsOneWidget);

    // Verify active project badge
    expect(find.text('APK'), findsOneWidget);

    // Open Projects Drawer
    await tester.tap(find.byKey(const Key('btn_open_projects_drawer')));
    await tester.pumpAndSettle();
    expect(find.text('Projects Antigravity'), findsOneWidget);
    expect(find.text('Mulai Chat Baru'), findsOneWidget);

    // Close drawer by tapping outside / back
    Navigator.of(tester.element(find.text('Projects Antigravity'))).pop();
    await tester.pumpAndSettle();

    // Switch to Console Tab
    await tester.tap(find.text('Console'));
    await tester.pumpAndSettle();
    expect(find.text('git status'), findsOneWidget);
    expect(find.byKey(const Key('terminal_clear_btn')), findsOneWidget);

    // Switch to Approvals Tab
    await tester.tap(find.text('Approvals'));
    await tester.pumpAndSettle();
    expect(find.text('Tidak ada persetujuan yang tertunda'), findsOneWidget);

    // Simulate an approval incoming via WebSocket
    controller.handleWebSocketMessage(jsonEncode({
      'channel': 'approval',
      'event': 'APPROVAL_REQUESTED',
      'payload': {
        'approval_id': 'appr-test-1',
        'action_type': 'EXEC_CMD',
        'command': 'pytest tests/',
        'timeout_seconds': 90,
      },
    }));
    await tester.pump();

    // Verify approval card appears
    expect(find.text('Permintaan Izin Eksekusi'), findsOneWidget);
    expect(find.text('pytest tests/'), findsOneWidget);
    expect(find.byKey(const Key('btn_approve_appr-test-1')), findsOneWidget);
    expect(find.byKey(const Key('btn_reject_appr-test-1')), findsOneWidget);

    // Switch to System Tab
    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(find.text('Antigravity Host Status'), findsOneWidget);
    expect(find.text('Penggunaan Sumber Daya PC'), findsOneWidget);
    expect(find.text('Kontrol Daya PC (Power Management)'), findsOneWidget);
    expect(find.byKey(const Key('btn_refresh_system')), findsOneWidget);

    controller.dispose();
  });
}
