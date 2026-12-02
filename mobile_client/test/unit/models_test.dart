import 'package:flutter_test/flutter_test.dart';
import 'package:ag_remote_client/models/chat_message.dart';
import 'package:ag_remote_client/models/approval_request.dart';
import 'package:ag_remote_client/models/server_status.dart';
import 'package:ag_remote_client/models/project_info.dart';
import 'package:ag_remote_client/models/conversation_summary.dart';

void main() {
  group('Models Unit Tests', () {
    test('ChatMessage copyWith and equality', () {
      final now = DateTime(2026, 11, 8);
      final msg = ChatMessage(
        id: '1',
        text: 'Hello',
        sender: 'user',
        timestamp: now,
      );

      final updated = msg.copyWith(text: 'Hello World');
      expect(updated.id, '1');
      expect(updated.text, 'Hello World');
      expect(msg.text, 'Hello'); // Original unchanged

      final withTask = msg.copyWith(
        tasks: ['Reading file', 'Running tests'],
        activeTask: 'Running tests',
      );
      expect(withTask.tasks.length, 2);
      expect(withTask.activeTask, 'Running tests');

      final cleared = withTask.copyWith(clearActiveTask: true);
      expect(cleared.activeTask, isNull);
      expect(cleared.tasks.length, 2);

      final identicalMsg = ChatMessage(
        id: '1',
        text: 'Hello',
        sender: 'user',
        timestamp: now,
      );
      expect(msg == identicalMsg, isTrue);
      expect(msg.hashCode == identicalMsg.hashCode, isTrue);
      expect(msg == updated, isFalse);

      // JSON serialization & deserialization
      final jsonMap = withTask.toJson();
      expect(jsonMap['id'], '1');
      expect(jsonMap['text'], 'Hello');
      expect(jsonMap['sender'], 'user');
      expect(jsonMap['tasks'], ['Reading file', 'Running tests']);
      expect(jsonMap['active_task'], 'Running tests');

      final fromJsonMsg = ChatMessage.fromJson(jsonMap);
      expect(fromJsonMsg.id, withTask.id);
      expect(fromJsonMsg.text, withTask.text);
      expect(fromJsonMsg.sender, withTask.sender);
      expect(fromJsonMsg.tasks, withTask.tasks);
      expect(fromJsonMsg.activeTask, withTask.activeTask);
    });

    test('ApprovalRequest copyWith, JSON parsing, and equality', () {
      final json = {
        'approval_id': 'appr-99',
        'action_type': 'SHELL_COMMAND',
        'command': 'flutter test',
        'timeout_seconds': 60,
      };

      final req = ApprovalRequest.fromJson(json);
      expect(req.id, 'appr-99');
      expect(req.actionType, 'SHELL_COMMAND');
      expect(req.command, 'flutter test');
      expect(req.timeoutSeconds, 60);

      final copied = req.copyWith(timeoutSeconds: 30);
      expect(copied.timeoutSeconds, 30);
      expect(copied.command, 'flutter test');

      const identicalReq = ApprovalRequest(
        id: 'appr-99',
        actionType: 'SHELL_COMMAND',
        command: 'flutter test',
        timeoutSeconds: 60,
      );
      expect(req == identicalReq, isTrue);
      expect(req.hashCode == identicalReq.hashCode, isTrue);
      expect(req == copied, isFalse);
    });

    test('ServerStatus copyWith, JSON parsing, and equality', () {
      final json = {
        'system': {
          'cpu_percent': 15.5,
          'ram_used_mb': 8192,
          'ram_total_mb': 16384,
          'os': 'win32'
        },
        'antigravity': {'status': 'ONLINE'},
        'workspace': {'root': r'D:\Project\AI\APK'}
      };

      final status = ServerStatus.fromJson(json);
      expect(status.cpuPercent, 15.5);
      expect(status.ramUsedMb, 8192);
      expect(status.ramTotalMb, 16384);
      expect(status.isOnline, isTrue);
      expect(status.workspaceRoot, r'D:\Project\AI\APK');

      final copied = status.copyWith(cpuPercent: 25.0);
      expect(copied.cpuPercent, 25.0);
      expect(copied.ramUsedMb, 8192);

      final identicalStatus = ServerStatus.fromJson(json);
      expect(status == identicalStatus, isTrue);
      expect(status.hashCode == identicalStatus.hashCode, isTrue);
      expect(status == copied, isFalse);
    });

    test('ProjectInfo and ConversationSummary JSON parsing, copyWith, and equality', () {
      final convJson = {
        'id': 'conv-1',
        'title': 'Test Chat',
        'preview': 'Chat preview',
        'step_count': 5,
        'last_modified': '2026-11-08T08:00:00Z',
        'workspace': r'D:\Project\AI\APK',
      };
      final conv = ConversationSummary.fromJson(convJson);
      expect(conv.id, 'conv-1');
      expect(conv.title, 'Test Chat');
      expect(conv.stepCount, 5);

      final projJson = {
        'id': 'apk',
        'name': 'APK',
        'path': r'D:\Project\AI\APK',
        'conversation_count': 1,
        'latest_modified': '2026-11-08T08:00:00Z',
        'is_active': true,
        'conversations': [convJson],
      };
      final proj = ProjectInfo.fromJson(projJson);
      expect(proj.name, 'APK');
      expect(proj.isActive, isTrue);
      expect(proj.conversations.length, 1);
      expect(proj.conversations.first.id, 'conv-1');

      final projCopy = proj.copyWith(isActive: false);
      expect(projCopy.isActive, isFalse);
      expect(projCopy.name, 'APK');
      expect(proj == projCopy, isFalse);
    });
  });
}
