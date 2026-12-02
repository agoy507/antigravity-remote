import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ag_remote_client/core/remote_controller.dart';
import 'package:ag_remote_client/models/project_info.dart';
import 'package:ag_remote_client/screens/drawer/projects_drawer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ProjectsDrawer Open & Create Project Tests', () {
    testWidgets(
      'browses host folders and opens selected folder via Buka Folder dialog',
      (WidgetTester tester) async {
        Map<String, dynamic>? openedBody;
        final mockClient = MockClient((request) async {
          if (request.url.path == '/api/v1/projects/browse') {
            final requestedPath = request.url.queryParameters['path'] ?? r'D:\Project';
            if (requestedPath.endsWith('TargetRepo')) {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {
                    'current_path': r'D:\Project\TargetRepo',
                    'parent_path': r'D:\Project',
                    'roots': [r'D:\'],
                    'directories': [],
                  },
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'current_path': r'D:\Project',
                  'parent_path': r'D:\',
                  'roots': [r'C:\', r'D:\'],
                  'directories': [
                    {'name': 'TargetRepo', 'path': r'D:\Project\TargetRepo'},
                  ],
                },
              }),
              200,
            );
          } else if (request.url.path == '/api/v1/projects/open') {
            openedBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'id': r'd:\project\targetrepo',
                  'name': 'TargetRepo',
                  'path': openedBody!['path'],
                  'active_workspace': openedBody!['path'],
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
                    'id': r'd:\project\targetrepo',
                    'name': 'TargetRepo',
                    'path': r'D:\Project\TargetRepo',
                    'conversation_count': 0,
                    'latest_modified': '',
                    'is_active': true,
                    'conversations': [],
                  },
                ],
              }),
              200,
            );
          } else if (request.url.path == '/api/v1/conversations' ||
              request.url.path == '/api/v1/status') {
            return http.Response(jsonEncode({'data': {}}), 200);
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
          token: 'tok-drawer',
          testProjects: [
            const ProjectInfo(
              id: 'apk',
              name: 'APK',
              path: r'D:\Project\AI\APK',
              conversationCount: 1,
              latestModified: '',
              isActive: true,
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProjectsDrawer(controller: controller),
            ),
          ),
        );

        expect(find.byKey(const Key('btn_open_project_folder')), findsOneWidget);
        expect(find.byKey(const Key('btn_create_project')), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_open_project_folder')));
        await tester.pumpAndSettle();

        expect(find.text('Buka Folder Project PC'), findsOneWidget);
        expect(find.text('TargetRepo'), findsOneWidget);

        // Tap folder inside browser to navigate into TargetRepo
        await tester.tap(find.text('TargetRepo'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_confirm_open_project')));
        await tester.pumpAndSettle();

        expect(openedBody?['path'], r'D:\Project\TargetRepo');
        expect(openedBody?['open_in_ide'], isTrue);
        expect(controller.activeProject?.name, 'TargetRepo');

        controller.dispose();
      },
    );

    testWidgets(
      'creates new project via Project Baru dialog and resets to new chat',
      (WidgetTester tester) async {
        Map<String, dynamic>? createdBody;
        final mockClient = MockClient((request) async {
          if (request.url.path == '/api/v1/projects/browse') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'current_path': r'D:\Project\AI',
                  'parent_path': r'D:\Project',
                  'roots': [r'D:\'],
                  'directories': [],
                },
              }),
              200,
            );
          } else if (request.url.path == '/api/v1/projects/create') {
            createdBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'id': r'd:\project\ai\myapp',
                  'name': createdBody!['name'],
                  'path': r'D:\Project\AI\MyApp',
                  'active_workspace': r'D:\Project\AI\MyApp',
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
                    'id': r'd:\project\ai\myapp',
                    'name': 'MyApp',
                    'path': r'D:\Project\AI\MyApp',
                    'conversation_count': 0,
                    'latest_modified': '',
                    'is_active': true,
                    'conversations': [],
                  },
                ],
              }),
              200,
            );
          } else if (request.url.path == '/api/v1/conversations' ||
              request.url.path == '/api/v1/status') {
            return http.Response(jsonEncode({'data': {}}), 200);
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
          token: 'tok-create',
          testProjects: [
            const ProjectInfo(
              id: 'apk',
              name: 'APK',
              path: r'D:\Project\AI\APK',
              conversationCount: 1,
              latestModified: '',
              isActive: true,
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProjectsDrawer(controller: controller),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('btn_create_project')));
        await tester.pumpAndSettle();

        expect(find.text('Buat Project Baru di PC'), findsOneWidget);
        await tester.enterText(find.byKey(const Key('input_create_project_name')), 'MyApp');
        await tester.pump();

        await tester.tap(find.byKey(const Key('btn_confirm_create_project')));
        await tester.pumpAndSettle();

        expect(createdBody?['parent_path'], r'D:\Project\AI');
        expect(createdBody?['name'], 'MyApp');
        expect(createdBody?['open_in_ide'], isTrue);
        expect(controller.activeConversationId, isNull);
        expect(controller.isDraftNewConversation, isTrue);

        controller.dispose();
      },
    );
  });
}
