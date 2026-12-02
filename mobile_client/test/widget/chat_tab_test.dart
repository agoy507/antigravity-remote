import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ag_remote_client/core/remote_controller.dart';
import 'package:ag_remote_client/models/chat_message.dart';
import 'package:ag_remote_client/screens/tabs/chat_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('ChatTab renders scroll-to-bottom button when scrolled up and scrolls down on tap', (WidgetTester tester) async {
    final mockClient = MockClient((request) async {
      return http.Response(jsonEncode({'status': 'ok'}), 200);
    });

    final controller = RemoteController(httpClient: mockClient);
    addTearDown(controller.dispose);

    // Create 30 messages to enable scrolling
    final testMessages = List<ChatMessage>.generate(
      30,
      (i) => ChatMessage(
        id: 'msg-$i',
        text: 'Pesan percakapan testing ke-$i dengan konten yang cukup panjang untuk mengisi ruang layar.',
        sender: i.isEven ? 'user' : 'agent',
        timestamp: DateTime.now(),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatTab(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Now send messages to trigger _onControllerUpdated and initial _scrollToBottom
    controller.setMessagesForTest(testMessages);
    await tester.pumpAndSettle();

    // Initially scrolled to the bottom, button should not be visible
    expect(find.byKey(const Key('btn_scroll_to_bottom')), findsNothing);

    // Scroll up by dragging the ListView downwards (away from bottom)
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();

    // Now button should be visible
    expect(find.byKey(const Key('btn_scroll_to_bottom')), findsOneWidget);

    // Tap the scroll-to-bottom button
    await tester.tap(find.byKey(const Key('btn_scroll_to_bottom')));
    await tester.pumpAndSettle();

    // After scrolling back to bottom, the button should disappear
    expect(find.byKey(const Key('btn_scroll_to_bottom')), findsNothing);
  });

  testWidgets('ChatTab with pre-existing cached messages starts at bottom on mount', (WidgetTester tester) async {
    final controller = RemoteController();
    addTearDown(controller.dispose);

    final testMessages = List<ChatMessage>.generate(
      25,
      (i) => ChatMessage(
        id: 'msg-$i',
        text: 'Pre-existing cached message $i with ample height content.',
        sender: i.isEven ? 'user' : 'agent',
        timestamp: DateTime.now(),
      ),
    );
    controller.setMessagesForTest(testMessages);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatTab(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Since it immediately jumps to the bottom on mount, the scroll-to-bottom button should not be displayed
    expect(find.byKey(const Key('btn_scroll_to_bottom')), findsNothing);

    // Verify last message is in view
    expect(find.textContaining('Pre-existing cached message 24'), findsOneWidget);
  });

  testWidgets('ChatTab formats message timestamps in explicit WIB (UTC+7)', (WidgetTester tester) async {
    final controller = RemoteController(
      httpClient: MockClient((_) async => http.Response('{}', 200)),
      autoConnectWebSocket: false,
    );
    addTearDown(controller.dispose);

    controller.setMessagesForTest([
      ChatMessage(
        id: 'msg-wib-1',
        text: 'Cek jam WIB',
        sender: 'agent',
        timestamp: DateTime.utc(2026, 11, 26, 3, 32),
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatTab(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('10:32 WIB'), findsOneWidget);
    expect(formatWibTime(DateTime.utc(2026, 11, 26, 20, 15)), '03:15 WIB');
  });
}
