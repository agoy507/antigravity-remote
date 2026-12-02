import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ag_remote_client/core/remote_controller.dart';
import 'package:ag_remote_client/models/chat_message.dart';
import 'package:ag_remote_client/models/project_info.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('RemoteController Unit Tests', () {
    test('initial state is disconnected and empty', () {
      final controller = RemoteController();
      expect(controller.status, ConnectionStateStatus.disconnected);
      expect(controller.isConnected, isFalse);
      expect(controller.messages, isEmpty);
      expect(controller.terminalLogs, isEmpty);
      expect(controller.pendingApprovals, isEmpty);
      expect(controller.projects, isEmpty);
      expect(controller.errorMessage, isNull);
      controller.dispose();
    });

    test('pairAndConnect succeeds and fetches projects and status', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/auth/pair') {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'token': 'test-session-token-12345'}
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/status') {
          return http.Response(
            jsonEncode({
              'data': {
                'system': {'cpu_percent': 10.0, 'ram_used_mb': 4000, 'ram_total_mb': 16000, 'os': 'Windows'},
                'workspace': {'root': r'D:\Project\AI\APK'},
                'antigravity': {'status': 'ONLINE'},
              }
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/approvals') {
          return http.Response(
            jsonEncode({'data': []}),
            200,
          );
        } else if (request.url.path == '/api/v1/projects') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'apk',
                  'name': 'APK',
                  'path': r'D:\Project\AI\APK',
                  'conversation_count': 3,
                  'latest_modified': '2026-11-08T08:00:00Z',
                  'is_active': true,
                  'conversations': []
                }
              ]
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/conversations') {
          return http.Response(
            jsonEncode({'data': []}),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );
      final ok = await controller.pairAndConnect(
        host: '127.0.0.1',
        port: 8765,
        pin: '123456',
      );

      expect(ok, isTrue);
      expect(controller.isConnected, isTrue);
      expect(controller.token, 'test-session-token-12345');
      expect(controller.serverStatus.isOnline, isTrue);
      expect(controller.projects.length, 1);
      expect(controller.activeProject?.name, 'APK');

      await controller.disconnect();
      expect(controller.isConnected, isFalse);
      expect(controller.token, isNull);
      controller.dispose();
    });

    test('pairAndConnect fails when server returns 401', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'detail': 'Invalid or expired PIN'}),
          401,
        );
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );
      final ok = await controller.pairAndConnect(
        host: '127.0.0.1',
        port: 8765,
        pin: '000000',
      );

      expect(ok, isFalse);
      expect(controller.status, ConnectionStateStatus.error);
      expect(controller.errorMessage, 'Invalid or expired PIN');
      controller.dispose();
    });

    test('selectProject, loadConversationMessages, and startNewChat', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/projects/active') {
          return http.Response(jsonEncode({'success': true}), 200);
        } else if (request.url.path == '/api/v1/conversations') {
          return http.Response(jsonEncode({'data': []}), 200);
        } else if (request.url.path.contains('/messages')) {
          return http.Response(jsonEncode({
            'data': [
              {
                'id': 'm1',
                'sender': 'user',
                'text': 'Halo',
                'timestamp': '2026-11-08T08:00:00Z'
              },
              {
                'id': 'm2',
                'sender': 'agent',
                'text': 'Halo kembali',
                'timestamp': '2026-11-08T08:00:05Z'
              }
            ]
          }), 200);
        } else if (request.url.path == '/api/v1/prompt') {
          return http.Response(jsonEncode({'success': true, 'conversation_id': 'conv-123'}), 200);
        }
        return http.Response('OK', 200);
      });

      final controller = RemoteController(httpClient: mockClient);
      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'token-abc',
        testProjects: [
          const ProjectInfo(
            id: 'bms',
            name: 'BMS',
            path: r'D:\Project\BMS',
            conversationCount: 14,
            latestModified: '2026-11-08T08:00:00Z',
            isActive: false,
          )
        ],
      );

      final success = await controller.selectProject(controller.projects.first);
      expect(success, isTrue);
      expect(controller.activeProject?.name, 'BMS');

      await controller.loadConversationMessages('conv-123');
      expect(controller.messages.length, 2);
      expect(controller.messages.first.text, 'Halo');
      expect(controller.messages.last.text, 'Halo kembali');

      controller.startNewChat();
      expect(controller.messages, isEmpty);
      expect(controller.activeConversationId, isNull);

      // Test sendPrompt sends prompt and updates conversationId
      await controller.sendPrompt('test prompt');
      expect(controller.messages.length, 1);
      expect(controller.messages.first.text, 'test prompt');

      controller.dispose();
    });

    test('controlPower, fetchFileTree, fetchFileContent, and fetchGitDiff succeed', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/system/power/lock') {
          return http.Response(jsonEncode({'success': true, 'message': 'PC locked'}), 200);
        } else if (request.url.path == '/api/v1/files/tree') {
          return http.Response(jsonEncode({
            'success': true,
            'data': {
              'current_path': '',
              'workspace': r'D:\Project\AI\APK',
              'items': [{'name': 'pubspec.yaml', 'path': 'pubspec.yaml', 'is_directory': false, 'size': 1024}]
            }
          }), 200);
        } else if (request.url.path == '/api/v1/files/content') {
          return http.Response(jsonEncode({
            'success': true,
            'data': {'path': 'pubspec.yaml', 'size': 12, 'content': 'name: test'}
          }), 200);
        } else if (request.url.path == '/api/v1/git/diff') {
          return http.Response(jsonEncode({
            'success': true,
            'data': {'diff': '+add line', 'status': ' M pubspec.yaml', 'has_changes': true}
          }), 200);
        }
        return http.Response('Not found', 404);
      });

      final controller = RemoteController(httpClient: mockClient);
      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'token-power-files',
      );

      final lockOk = await controller.controlPower('lock');
      expect(lockOk, isTrue);

      final tree = await controller.fetchFileTree();
      expect(tree, isNotNull);
      expect((tree!['items'] as List).length, 1);

      final content = await controller.fetchFileContent('pubspec.yaml');
      expect(content, 'name: test');

      final diff = await controller.fetchGitDiff();
      expect(diff, isNotNull);
      expect(diff!['diff'], '+add line');
      expect(diff['has_changes'], isTrue);

      controller.dispose();
    });

    test('uploadFile sends multipart request and returns parsed data', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/upload') {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'filename': '20261108_175500_photo.png',
                'original_name': 'photo.png',
                'server_path': 'D:/Project/AI/APK/uploads/20261108_175500_photo.png',
                'rel_path': 'uploads/20261108_175500_photo.png',
                'size': 100,
                'content_type': 'image/png',
                'is_image': true,
                'download_url': '/api/v1/uploads/20261108_175500_photo.png',
              }
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final controller = RemoteController(httpClient: mockClient);
      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'token-upload',
      );

      final result = await controller.uploadFile(
        fileName: 'photo.png',
        fileBytes: [1, 2, 3, 4],
      );

      expect(result, isNotNull);
      expect(result!['filename'], '20261108_175500_photo.png');
      expect(result['is_image'], isTrue);
      expect(result['server_path'], contains('uploads'));

      controller.dispose();
    });

    test('loadSavedConfig restores cached conversation and messages instantly from storage', () async {
      const cachedConvId = 'conv-cache-123';
      final cachedMessages = [
        {
          'id': 'msg-1',
          'text': 'Cached user message',
          'sender': 'user',
          'timestamp': '2026-11-13T01:00:00.000Z',
          'is_thinking': false,
          'tasks': <String>[],
        },
        {
          'id': 'msg-2',
          'text': 'Cached agent reply',
          'sender': 'agent',
          'timestamp': '2026-11-13T01:00:05.000Z',
          'is_thinking': false,
          'tasks': ['Analyzing code'],
          'active_task': null,
        }
      ];

      SharedPreferences.setMockInitialValues({
        'saved_host': '192.168.1.50',
        'saved_port': 9000,
        'cached_active_conv_id': cachedConvId,
        'cached_messages_$cachedConvId': jsonEncode(cachedMessages),
      });

      final controller = RemoteController();
      expect(controller.messages, isEmpty);
      expect(controller.activeConversationId, isNull);

      await controller.loadSavedConfig();

      expect(controller.host, '192.168.1.50');
      expect(controller.port, 9000);
      expect(controller.activeConversationId, cachedConvId);
      expect(controller.messages.length, 2);
      expect(controller.messages[0].text, 'Cached user message');
      expect(controller.messages[1].text, 'Cached agent reply');
      expect(controller.messages[1].tasks, ['Analyzing code']);

      controller.dispose();
    });

    test('syncNow and onAppResumed refresh messages, status, and approvals', () async {
      int messagesFetched = 0;
      int statusFetched = 0;

      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/messages')) {
          messagesFetched++;
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'msg-refreshed',
                  'text': 'Fresh message from sync',
                  'sender': 'agent',
                  'timestamp': '2026-11-20T06:00:00.000Z',
                  'is_thinking': false,
                  'tasks': <String>[],
                }
              ]
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/status') {
          statusFetched++;
          return http.Response(
            jsonEncode({
              'data': {
                'system': {'cpu_percent': 15.0, 'ram_used_mb': 5000, 'ram_total_mb': 16000, 'os': 'Windows'},
                'workspace': {'root': r'D:\Project\AI\APK'},
                'antigravity': {'status': 'ONLINE'},
              }
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/projects') {
          return http.Response(jsonEncode({'data': []}), 200);
        } else if (request.url.path == '/api/v1/approvals') {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('OK', 200);
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );
      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'sync-test-token',
      );
      controller.setActiveConversationForTest('conv-sync-123');

      expect(controller.messages, isEmpty);

      // Trigger syncNow
      await controller.syncNow();

      expect(messagesFetched, 1);
      expect(statusFetched, 1);
      expect(controller.messages.length, 1);
      expect(controller.messages.first.text, 'Fresh message from sync');

      // Trigger onAppResumed
      await controller.onAppResumed();
      expect(messagesFetched, 2);
      expect(statusFetched, 2);

      controller.dispose();
    });

    test('startNewChat sends new_conversation=true with workspace and transitions to returned conversation_id', () async {
      final List<Map<String, dynamic>> postedBodies = [];
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/prompt') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          postedBodies.add(body);
          return http.Response(
            jsonEncode({'success': true, 'conversation_id': 'brand-new-conv-999'}),
            200,
          );
        } else if (request.url.path == '/api/v1/conversations') {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('OK', 200);
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );
      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'token-new-chat',
        testProjects: [
          const ProjectInfo(
            id: 'apk',
            name: 'APK',
            path: r'D:\Project\AI\APK',
            conversationCount: 2,
            latestModified: '2026-11-25T10:00:00Z',
            isActive: true,
          )
        ],
      );
      controller.setActiveConversationForTest('old-conv-111');

      controller.startNewChat();
      expect(controller.activeConversationId, isNull);
      expect(controller.isDraftNewConversation, isTrue);

      await controller.sendPrompt('hello new chat');
      expect(postedBodies.length, 1);
      expect(postedBodies[0]['prompt'], 'hello new chat');
      expect(postedBodies[0]['new_conversation'], isTrue);
      expect(postedBodies[0].containsKey('conversation_id'), isFalse);
      expect(postedBodies[0]['workspace'], r'D:\Project\AI\APK');
      expect(controller.activeConversationId, 'brand-new-conv-999');
      expect(controller.isDraftNewConversation, isFalse);

      await controller.sendPrompt('follow up');
      expect(postedBodies.length, 2);
      expect(postedBodies[1]['conversation_id'], 'brand-new-conv-999');
      expect(postedBodies[1].containsKey('new_conversation'), isFalse);

      controller.dispose();
    });

    test('fetchProjects and WebSocket events do not overwrite active startNewChat draft', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/projects') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'apk',
                  'name': 'APK',
                  'path': r'D:\Project\AI\APK',
                  'conversation_count': 1,
                  'latest_modified': '2026-11-25T10:00:00Z',
                  'is_active': true,
                }
              ]
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/conversations') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'existing-conv-1',
                  'title': 'Existing Chat',
                  'preview': 'Previous msg',
                  'steps': 3,
                  'last_modified': '2026-11-25T10:00:00Z',
                  'status': 'ACTIVE',
                }
              ]
            }),
            200,
          );
        } else if (request.url.path.contains('/messages')) {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('OK', 200);
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );
      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'token-draft-guard',
      );
      controller.startNewChat();

      // WebSocket chunk from an older conversation must be ignored during draft mode
      controller.handleWebSocketMessage(jsonEncode({
        'channel': 'agent',
        'event': 'AGENT_CHUNK',
        'payload': {'conversation_id': 'existing-conv-1', 'chunk': 'Stale response'},
      }));
      expect(controller.messages, isEmpty);

      // fetchProjects must NOT hijack the blank draft with existing-conv-1
      await controller.fetchProjects();
      expect(controller.activeConversationId, isNull);
      expect(controller.isDraftNewConversation, isTrue);

      controller.dispose();
    });

    test('resolveHttpBaseUrl and resolveWsUrl handle LAN, HTTPS Relay, and schemeless URLs', () {
      expect(
        RemoteController.resolveHttpBaseUrl('192.168.1.50', 8765),
        'http://192.168.1.50:8765/api/v1',
      );
      expect(
        RemoteController.resolveWsUrl('192.168.1.50', 8765, 'abc'),
        'ws://192.168.1.50:8765/ws/events?token=abc',
      );

      expect(
        RemoteController.resolveHttpBaseUrl('https://remote.agoy507.my.id/ag/', 8765),
        'https://remote.agoy507.my.id/ag/api/v1',
      );
      expect(
        RemoteController.resolveWsUrl('https://remote.agoy507.my.id/ag/', 8765, 'abc', relayKey: 'k1'),
        'wss://remote.agoy507.my.id/ag/ws/events?token=abc&relay_key=k1',
      );

      expect(
        RemoteController.resolveHttpBaseUrl('remote.agoy507.my.id/ag', 8765),
        'https://remote.agoy507.my.id/ag/api/v1',
      );
      expect(
        RemoteController.resolveWsUrl('remote.agoy507.my.id/ag', 8765, 'abc'),
        'wss://remote.agoy507.my.id/ag/ws/events?token=abc',
      );
    });

    test('pairAndConnect over HTTPS Relay sends X-Relay-Key and hits /ag/api/v1/auth/pair', () async {
      Uri? requestedUrl;
      Map<String, String>? requestedHeaders;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/ag/api/v1/auth/pair') {
          requestedUrl = request.url;
          requestedHeaders = Map<String, String>.from(request.headers);
          return http.Response(
            jsonEncode({'success': true, 'data': {'token': 'relay-tok-123'}}),
            200,
          );
        } else if (request.url.path == '/ag/api/v1/status') {
          return http.Response(
            jsonEncode({
              'data': {
                'system': {'cpu_percent': 10.0, 'ram_used_mb': 1000, 'ram_total_mb': 8000, 'os': 'win32'},
                'workspace': {'root': r'D:\Project\AI\APK'},
                'antigravity': {'status': 'ONLINE'},
              }
            }),
            200,
          );
        } else if (request.url.path == '/ag/api/v1/projects') {
          return http.Response(jsonEncode({'data': []}), 200);
        } else if (request.url.path == '/ag/api/v1/approvals') {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('Not found', 404);
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );

      final ok = await controller.pairAndConnect(
        host: 'https://remote.agoy507.my.id/ag',
        port: 8765,
        pin: '417734',
        relayKey: 'my-key',
      );
      expect(ok, isTrue);
      expect(requestedUrl.toString(), 'https://remote.agoy507.my.id/ag/api/v1/auth/pair');
      expect(requestedHeaders?['X-Relay-Key'], 'my-key');
      expect(controller.token, 'relay-tok-123');

      controller.dispose();
    });

    test('tryAutoConnect preserves saved_token on 502 bridge offline and clears it on 401', () async {
      SharedPreferences.setMockInitialValues({
        'saved_host': 'https://remote.agoy507.my.id/ag',
        'saved_port': 8765,
        'saved_token': 'persistent-tok',
        'saved_relay_key': 'k1',
      });

      int statusToReturn = 502;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/ag/api/v1/status') {
          return http.Response(jsonEncode({'detail': 'Bridge offline'}), statusToReturn);
        }
        return http.Response('OK', 200);
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );

      final res502 = await controller.tryAutoConnect();
      expect(res502, isFalse);
      final prefsAfter502 = await SharedPreferences.getInstance();
      expect(prefsAfter502.getString('saved_token'), 'persistent-tok');

      statusToReturn = 401;
      final res401 = await controller.tryAutoConnect();
      expect(res401, isFalse);
      final prefsAfter401 = await SharedPreferences.getInstance();
      expect(prefsAfter401.getString('saved_token'), isNull);

      controller.dispose();
    });

    test('loadConversationMessages requests limit=120 and caps SharedPreferences cache to 40 messages', () async {
      SharedPreferences.setMockInitialValues({});
      String? capturedLimit;

      final payload = List.generate(
        80,
        (i) => {
          'id': 'msg_$i',
          'sender': i.isEven ? 'user' : 'agent',
          'text': 'Message content $i',
          'timestamp': '2026-11-26T09:00:00Z',
        },
      );

      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/conversations/conv-80/messages') {
          capturedLimit = request.url.queryParameters['limit'];
          return http.Response(
            jsonEncode({'status': 'success', 'data': payload}),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );
      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'tok-80',
      );
      controller.setActiveConversationForTest('conv-80');

      await controller.loadConversationMessages('conv-80');

      expect(capturedLimit, '120');
      expect(controller.messages.length, 80);

      final prefs = await SharedPreferences.getInstance();
      String? rawCached = prefs.getString('cached_messages_conv-80');
      for (var i = 0; i < 40 && rawCached == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        rawCached = prefs.getString('cached_messages_conv-80');
      }
      expect(rawCached, isNotNull);
      final decoded = jsonDecode(rawCached!) as List<dynamic>;
      expect(decoded.length, 40);
      expect((decoded.first as Map<String, dynamic>)['id'], 'msg_40');
      expect((decoded.last as Map<String, dynamic>)['id'], 'msg_79');

      controller.dispose();
    });

    test('appendTerminalLogForTest caps terminalLogs at 400 entries', () {
      SharedPreferences.setMockInitialValues({});
      final controller = RemoteController(
        httpClient: MockClient((_) async => http.Response('OK', 200)),
        autoConnectWebSocket: false,
      );

      for (var i = 0; i < 450; i++) {
        controller.appendTerminalLogForTest('line $i');
      }

      expect(controller.terminalLogs.length, 400);
      expect(controller.terminalLogs.first, 'line 50');
      expect(controller.terminalLogs.last, 'line 449');

      controller.dispose();
    });

    test('hasSessionListenable and messagesListenable only notify on relevant changes', () {
      SharedPreferences.setMockInitialValues({});
      final controller = RemoteController(
        httpClient: MockClient((_) async => http.Response('OK', 200)),
        autoConnectWebSocket: false,
      );

      int sessionHits = 0;
      int messagesHits = 0;
      controller.hasSessionListenable.addListener(() => sessionHits++);
      controller.messagesListenable.addListener(() => messagesHits++);

      expect(controller.hasSessionListenable.value, isFalse);

      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'tok-listen',
      );
      expect(controller.hasSessionListenable.value, isTrue);
      expect(sessionHits, 1);
      expect(messagesHits, 0);

      controller.appendTerminalLogForTest('terminal line');
      expect(sessionHits, 1);
      expect(messagesHits, 0);

      controller.setMessagesForTest([
        ChatMessage(
          id: 'm1',
          sender: 'agent',
          text: 'Hello',
          timestamp: DateTime.utc(2026, 11, 26, 9, 0),
        ),
      ]);
      expect(sessionHits, 1);
      expect(messagesHits, 1);

      controller.dispose();
    });

    test('answerQuestion sends formatted_text and rolls back optimistic message on failure', () async {
      SharedPreferences.setMockInitialValues({});
      Map<String, dynamic>? capturedBody;
      int statusToReturn = 502;

      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/question/answer') {
          capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'detail': 'RPC failed'}), statusToReturn);
        }
        return http.Response('Not Found', 404);
      });

      final controller = RemoteController(
        httpClient: mockClient,
        autoConnectWebSocket: false,
      );
      controller.setSessionForTest(
        host: '127.0.0.1',
        port: 8765,
        token: 'tok-q',
      );

      final failOk = await controller.answerQuestion(
        conversationId: 'conv-q',
        stepIndex: 4947,
        answers: [
          {'question': 'Q1', 'selected_option_ids': ['Opt 1']}
        ],
        formattedText: 'A1: Opt 1',
      );
      expect(failOk, isFalse);
      expect(capturedBody?['formatted_text'], 'A1: Opt 1');
      expect(controller.messages.any((m) => m.sender == 'user'), isFalse);
      expect(controller.messages.last.text, contains('RPC failed'));

      statusToReturn = 200;
      final ok = await controller.answerQuestion(
        conversationId: 'conv-q',
        stepIndex: 4947,
        answers: [
          {'question': 'Q1', 'selected_option_ids': ['Opt 1']}
        ],
        formattedText: 'A1: Opt 1',
      );
      expect(ok, isTrue);
      expect(controller.messages.any((m) => m.sender == 'user' && m.text == 'A1: Opt 1'), isTrue);

      controller.dispose();
    });

    test('browseHostDirectories, openProjectPath, and createProject interact with bridge endpoints', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/projects/browse') {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'current_path': r'D:\Project',
                'parent_path': r'D:\',
                'roots': [r'C:\', r'D:\'],
                'directories': [
                  {'name': 'MyRepo', 'path': r'D:\Project\MyRepo'},
                ],
              },
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/projects/open') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'id': r'd:\project\myrepo',
                'name': 'MyRepo',
                'path': body['path'],
                'active_workspace': body['path'],
                'opened_in_ide': body['open_in_ide'] == true,
              },
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/projects/create') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['name'] == 'ExistingApp') {
            return http.Response(
              jsonEncode({'detail': 'Folder project sudah ada di lokasi tersebut'}),
              409,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'id': r'd:\project\freshapp',
                'name': body['name'],
                'path': r'D:\Project\FreshApp',
                'active_workspace': r'D:\Project\FreshApp',
                'opened_in_ide': true,
              },
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/projects') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'myrepo',
                  'name': 'MyRepo',
                  'path': r'D:\Project\MyRepo',
                  'conversation_count': 0,
                  'latest_modified': '',
                  'is_active': true,
                  'conversations': [],
                },
              ],
            }),
            200,
          );
        } else if (request.url.path == '/api/v1/conversations') {
          return http.Response(jsonEncode({'data': []}), 200);
        } else if (request.url.path == '/api/v1/status') {
          return http.Response(
            jsonEncode({
              'data': {
                'system': {'cpu_percent': 10.0, 'ram_used_mb': 1024, 'ram_total_mb': 8192, 'os': 'Windows'},
                'workspace': {'root': r'D:\Project\MyRepo'},
                'antigravity': {'status': 'ONLINE'},
              },
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final controller = RemoteController(httpClient: mockClient, autoConnectWebSocket: false);
      controller.setSessionForTest(host: '127.0.0.1', port: 8765, token: 'tok-proj');

      final browse = await controller.browseHostDirectories();
      expect(browse, isNotNull);
      expect(browse!['current_path'], r'D:\Project');
      expect((browse['directories'] as List).length, 1);

      final openRes = await controller.openProjectPath(r'D:\Project\MyRepo', openInIde: true);
      expect(openRes.success, isTrue);
      expect(openRes.openedInIde, isTrue);
      expect(controller.activeProject?.name, 'MyRepo');

      final dupRes = await controller.createProject(
        parentPath: r'D:\Project',
        name: 'ExistingApp',
        openInIde: false,
      );
      expect(dupRes.success, isFalse);
      expect(dupRes.error, contains('sudah ada'));

      final createRes = await controller.createProject(
        parentPath: r'D:\Project',
        name: 'FreshApp',
        openInIde: true,
      );
      expect(createRes.success, isTrue);
      expect(createRes.openedInIde, isTrue);

      controller.dispose();
    });
  });
}
