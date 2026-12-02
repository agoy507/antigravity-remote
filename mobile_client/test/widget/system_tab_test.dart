import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ag_remote_client/core/remote_controller.dart';
import 'package:ag_remote_client/screens/tabs/system_tab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SystemTab Real-Time Telemetry Tests', () {
    testWidgets(
      'auto-polls telemetry periodically without manual refresh and stops on dispose',
      (WidgetTester tester) async {
        final samples = <Map<String, dynamic>>[
          {'cpu': 12.5, 'ram': 2048, 'total': 16384},
          {'cpu': 47.0, 'ram': 4096, 'total': 16384},
          {'cpu': 78.5, 'ram': 8192, 'total': 16384},
        ];
        int callCount = 0;

        final mockClient = MockClient((request) async {
          if (request.url.path == '/api/v1/status') {
            final idx = callCount < samples.length ? callCount : samples.length - 1;
            final sample = samples[idx];
            callCount++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'system': {
                    'cpu_percent': sample['cpu'],
                    'ram_used_mb': sample['ram'],
                    'ram_total_mb': sample['total'],
                    'os': 'Windows',
                  },
                  'antigravity': {'status': 'ONLINE', 'active': true},
                  'workspace': {'root': r'D:\Project\AI\APK'},
                },
              }),
              200,
            );
          }
          return http.Response('Not found', 404);
        });

        final controller = RemoteController(
          httpClient: mockClient,
          autoConnectWebSocket: false,
        );
        controller.setSessionForTest(
          host: '127.0.0.1',
          port: 8765,
          token: 'test-token',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SystemTab(
                controller: controller,
                pollInterval: const Duration(milliseconds: 200),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('system_live_badge')), findsOneWidget);
        expect(find.text('LIVE'), findsOneWidget);
        expect(find.text('12.5%'), findsOneWidget);
        expect(find.text('2048 MB / 16384 MB'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 220));
        expect(find.text('47.0%'), findsOneWidget);
        expect(find.text('4096 MB / 16384 MB'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 220));
        expect(find.text('78.5%'), findsOneWidget);
        expect(find.text('8192 MB / 16384 MB'), findsOneWidget);

        final countAtDispose = callCount;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
        expect(callCount, countAtDispose);

        controller.dispose();
      },
    );

    test(
      'WebSocket SYSTEM_STATUS updates serverStatusListenable without global notifyListeners when only metrics change',
      () {
        final controller = RemoteController(autoConnectWebSocket: false);
        controller.setSessionForTest(
          host: '127.0.0.1',
          port: 8765,
          token: 'test-token',
        );

        int globalNotifyCount = 0;
        int statusNotifyCount = 0;
        controller.addListener(() => globalNotifyCount++);
        controller.serverStatusListenable.addListener(() => statusNotifyCount++);

        // First push changes structural fields (osName / workspaceRoot / isOnline) -> notifies both
        controller.handleWebSocketMessage(jsonEncode({
          'channel': 'system',
          'event': 'SYSTEM_STATUS',
          'payload': {
            'system': {
              'cpu_percent': 15.0,
              'ram_used_mb': 3000,
              'ram_total_mb': 16000,
              'os': 'linux',
            },
            'antigravity': {'status': 'ONLINE'},
            'workspace': {'root': '/opt/workspace'},
          },
        }));
        expect(globalNotifyCount, 1);
        expect(statusNotifyCount, 1);
        expect(controller.serverStatus.cpuPercent, 15.0);

        // Second push changes only CPU/RAM -> notifies ONLY serverStatusListenable
        controller.handleWebSocketMessage(jsonEncode({
          'channel': 'system',
          'event': 'SYSTEM_STATUS',
          'payload': {
            'system': {
              'cpu_percent': 62.4,
              'ram_used_mb': 6400,
              'ram_total_mb': 16000,
              'os': 'linux',
            },
            'antigravity': {'status': 'ONLINE'},
            'workspace': {'root': '/opt/workspace'},
          },
        }));
        expect(globalNotifyCount, 1);
        expect(statusNotifyCount, 2);
        expect(controller.serverStatusListenable.value.cpuPercent, 62.4);
        expect(controller.serverStatusListenable.value.ramUsedMb, 6400);

        controller.dispose();
      },
    );
  });
}
