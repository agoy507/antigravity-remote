import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/chat_message.dart';
import '../models/approval_request.dart';
import '../models/server_status.dart';
import '../models/project_info.dart';
import '../models/conversation_summary.dart';
import 'notification_service.dart';

enum ConnectionStateStatus {
  disconnected,
  connecting,
  connected,
  error,
}

List<ChatMessage> _parseMessagesFromListJson(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! List) return const [];
  return decoded
      .whereType<Map>()
      .map((item) => ChatMessage.fromJson(Map<String, dynamic>.from(item)))
      .toList();
}

List<ChatMessage> _parseMessagesFromApiJson(String rawBody) {
  final body = jsonDecode(rawBody);
  if (body is! Map) return const [];
  final list = (body['data'] as List<dynamic>?) ?? const [];
  return list
      .whereType<Map>()
      .map((item) => ChatMessage.fromJson(Map<String, dynamic>.from(item)))
      .toList();
}

String _encodeMessagesForCacheJson(List<Map<String, dynamic>> rawList) {
  return jsonEncode(rawList);
}

class RemoteController extends ChangeNotifier {
  static const int _maxCachedMessages = 40;
  static const int _maxCacheBytes = 180000;
  static const int _maxTerminalLogs = 400;
  static const int _isolateThresholdChars = 16384;

  final http.Client _httpClient;
  final bool _autoConnectWebSocket;

  ConnectionStateStatus _status = ConnectionStateStatus.disconnected;
  String _host = '127.0.0.1';
  int _port = 8765;
  String _relayKey = '';
  String? _token;
  String? _errorMessage;

  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSubscription;
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  DateTime _lastMessageReceived = DateTime.now();
  DateTime? _lastResumeSyncAt;
  bool _isManualDisconnect = false;
  int _reconnectAttempts = 0;
  String? _ongoingNotifiedEndpoint;

  List<ChatMessage> _messages = const [];
  List<String> _terminalLogs = const [];
  List<ApprovalRequest> _pendingApprovals = const [];
  ServerStatus _serverStatus = const ServerStatus();
  List<ProjectInfo> _projects = const [];
  ProjectInfo? _activeProject;
  List<ConversationSummary> _conversations = const [];
  String? _activeConversationId;
  bool _isDraftNewConversation = false;
  String? _currentTask;
  bool _isDisposed = false;
  bool _isFetchingStatus = false;
  DateTime? _lastStatusUpdatedAt;

  Timer? _cacheDebounceTimer;
  String _lastSavedCacheSignature = '';
  String? _inFlightMessagesConvId;
  Future<void>? _inFlightMessagesFuture;

  final ValueNotifier<bool> _hasSessionNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<List<ChatMessage>> _messagesNotifier =
      ValueNotifier<List<ChatMessage>>(const []);
  final ValueNotifier<ServerStatus> _serverStatusNotifier =
      ValueNotifier<ServerStatus>(const ServerStatus());

  RemoteController({
    http.Client? httpClient,
    bool autoConnectWebSocket = true,
  })  : _httpClient = httpClient ?? http.Client(),
        _autoConnectWebSocket = autoConnectWebSocket;

  // Getters
  ConnectionStateStatus get status => _status;
  bool get isConnected => _status == ConnectionStateStatus.connected;
  bool get hasSession => _token != null && _token!.isNotEmpty;
  ValueListenable<bool> get hasSessionListenable => _hasSessionNotifier;
  ValueListenable<List<ChatMessage>> get messagesListenable => _messagesNotifier;
  bool get isReconnecting => _status == ConnectionStateStatus.connecting && hasSession;
  String get host => _host;
  int get port => _port;
  String get relayKey => _relayKey;
  String? get token => _token;
  String? get errorMessage => _errorMessage;
  List<ChatMessage> get messages => _messages;
  List<String> get terminalLogs => _terminalLogs;
  List<ApprovalRequest> get pendingApprovals => _pendingApprovals;
  ServerStatus get serverStatus => _serverStatus;
  ValueListenable<ServerStatus> get serverStatusListenable => _serverStatusNotifier;
  DateTime? get lastStatusUpdatedAt => _lastStatusUpdatedAt;
  List<ProjectInfo> get projects => _projects;
  ProjectInfo? get activeProject => _activeProject;
  List<ConversationSummary> get conversations => _conversations;
  String? get activeConversationId => _activeConversationId;
  bool get isDraftNewConversation => _isDraftNewConversation;
  String? get currentTask => _currentTask;

  void _syncNotifiers() {
    final nextHasSession = hasSession;
    if (_hasSessionNotifier.value != nextHasSession) {
      _hasSessionNotifier.value = nextHasSession;
    }
    if (!identical(_messagesNotifier.value, _messages)) {
      _messagesNotifier.value = _messages;
    }
    if (_serverStatusNotifier.value != _serverStatus) {
      _serverStatusNotifier.value = _serverStatus;
    }
  }

  void _applyServerStatus(ServerStatus nextStatus) {
    if (_isDisposed) return;
    _lastStatusUpdatedAt = DateTime.now();
    final structuralChanged = nextStatus.workspaceRoot != _serverStatus.workspaceRoot ||
        nextStatus.isOnline != _serverStatus.isOnline ||
        nextStatus.osName != _serverStatus.osName;
    _serverStatus = nextStatus;
    if (structuralChanged) {
      notifyListeners();
    } else if (_serverStatusNotifier.value != nextStatus) {
      _serverStatusNotifier.value = nextStatus;
    }
  }

  @override
  void notifyListeners() {
    _syncNotifiers();
    super.notifyListeners();
  }

  static String _resolveOriginBase(String host, int port) {
    final trimmed = host.trim().replaceAll(RegExp(r'/+$'), '');
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('https://') || lower.startsWith('http://')) {
      return trimmed;
    }
    if (trimmed.contains('/')) {
      return 'https://$trimmed';
    }
    return 'http://$trimmed:$port';
  }

  @visibleForTesting
  static String resolveHttpBaseUrl(String host, int port) {
    return '${_resolveOriginBase(host, port)}/api/v1';
  }

  @visibleForTesting
  static String resolveWsUrl(
    String host,
    int port,
    String? token, {
    String relayKey = '',
  }) {
    final origin = _resolveOriginBase(host, port);
    final lower = origin.toLowerCase();
    final wsOrigin = lower.startsWith('https://')
        ? 'wss://${origin.substring(8)}'
        : lower.startsWith('http://')
            ? 'ws://${origin.substring(7)}'
            : 'ws://$origin';
    final uri = Uri.parse('$wsOrigin/ws/events');
    return uri.replace(
      queryParameters: {
        'token': token ?? '',
        if (relayKey.trim().isNotEmpty) 'relay_key': relayKey.trim(),
      },
    ).toString();
  }

  String get _baseUrl => resolveHttpBaseUrl(_host, _port);
  String get _wsUrl =>
      resolveWsUrl(_host, _port, _token, relayKey: _relayKey);

  Map<String, String> get _authHeaders => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
        if (_relayKey.isNotEmpty) 'X-Relay-Key': _relayKey,
      };

  /// Load saved host, port, relay key, and cached conversation from SharedPreferences
  Future<void> loadSavedConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedHost = prefs.getString('saved_host');
      final savedPort = prefs.getInt('saved_port');
      final savedRelayKey = prefs.getString('saved_relay_key');
      if (savedHost != null && savedHost.isNotEmpty) {
        _host = savedHost;
      }
      if (savedPort != null && savedPort > 0) {
        _port = savedPort;
      }
      if (savedRelayKey != null) {
        _relayKey = savedRelayKey;
      }

      // Restore locally cached conversation and messages for instant rendering on app launch
      final cachedConvId = prefs.getString('cached_active_conv_id');
      if (cachedConvId != null && cachedConvId.isNotEmpty) {
        _activeConversationId = cachedConvId;
        final rawJson = prefs.getString('cached_messages_$cachedConvId');
        if (rawJson != null && rawJson.isNotEmpty) {
          _messages = rawJson.length > _isolateThresholdChars
              ? await compute(_parseMessagesFromListJson, rawJson)
              : _parseMessagesFromListJson(rawJson);
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  void _scheduleSaveCache() {
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = Timer(const Duration(milliseconds: 2500), () {
      if (_activeConversationId != null) {
        _saveConversationCache(_activeConversationId, _messages);
      }
    });
  }

  Future<void> _saveConversationCache(String? conversationId, List<ChatMessage> messages) async {
    if (conversationId == null || conversationId.isEmpty) return;
    try {
      final tail = messages.length > _maxCachedMessages
          ? messages.sublist(messages.length - _maxCachedMessages)
          : messages;
      final sig =
          '$conversationId:${tail.length}:${tail.isNotEmpty ? tail.last.id : ''}:${tail.isNotEmpty ? tail.last.text.length : 0}:${tail.isNotEmpty ? (tail.last.activeTask ?? '') : ''}';
      if (sig == _lastSavedCacheSignature) {
        return;
      }

      var rawMaps = tail.map((m) => m.toJson()).toList();
      var encoded = rawMaps.length > 10
          ? await compute(_encodeMessagesForCacheJson, rawMaps)
          : _encodeMessagesForCacheJson(rawMaps);

      while (encoded.length > _maxCacheBytes && rawMaps.length > 1) {
        rawMaps = rawMaps.sublist(rawMaps.length ~/ 2);
        encoded = _encodeMessagesForCacheJson(rawMaps);
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cached_active_conv_id', conversationId);
      await prefs.setString('cached_messages_$conversationId', encoded);
      _lastSavedCacheSignature = sig;
    } catch (_) {}
  }

  /// Attempts to automatically restore session using saved token
  Future<bool> tryAutoConnect() async {
    _isManualDisconnect = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedToken = prefs.getString('saved_token');
      final savedHost = prefs.getString('saved_host');
      final savedPort = prefs.getInt('saved_port');
      final savedRelayKey = prefs.getString('saved_relay_key');

      if (savedToken == null || savedToken.isEmpty) {
        return false;
      }

      if (savedHost != null && savedHost.isNotEmpty) _host = savedHost;
      if (savedPort != null && savedPort > 0) _port = savedPort;
      if (savedRelayKey != null) _relayKey = savedRelayKey;
      _token = savedToken;
      _status = ConnectionStateStatus.connecting;
      notifyListeners();

      // Verify token with status endpoint
      final res = await _httpClient
          .get(Uri.parse('$_baseUrl/status'), headers: _authHeaders)
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        _serverStatus = ServerStatus.fromJson(body['data']);
        _status = ConnectionStateStatus.connected;
        if (_autoConnectWebSocket) {
          _connectWebSocket();
        }
        await fetchProjects();
        await fetchApprovals();
        notifyListeners();
        return true;
      } else if (res.statusCode == 401) {
        // Token expired or invalid, clear saved token
        await prefs.remove('saved_token');
        _token = null;
        _status = ConnectionStateStatus.disconnected;
        notifyListeners();
        return false;
      } else {
        // Temporary gateway / bridge offline (e.g. 502/503) -> preserve token for retry
        _status = ConnectionStateStatus.disconnected;
        notifyListeners();
        return false;
      }
    } catch (_) {
      _status = ConnectionStateStatus.disconnected;
      notifyListeners();
      return false;
    }
  }

  Future<bool> pairAndConnect({
    required String host,
    required int port,
    required String pin,
    String relayKey = '',
    String deviceName = 'Android Mobile',
  }) async {
    _isManualDisconnect = false;
    _host = host.trim();
    _port = port;
    _relayKey = relayKey.trim();
    _status = ConnectionStateStatus.connecting;
    _errorMessage = null;
    notifyListeners();

    try {
      final pairUrl = Uri.parse('$_baseUrl/auth/pair');
      final pairHeaders = <String, String>{
        'Content-Type': 'application/json',
        if (_relayKey.isNotEmpty) 'X-Relay-Key': _relayKey,
      };
      final response = await _httpClient
          .post(
            pairUrl,
            headers: pairHeaders,
            body: jsonEncode({
              'pin': pin.trim(),
              'device_id': 'android-${DateTime.now().millisecondsSinceEpoch}',
              'device_name': deviceName,
            }),
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        _token = data['data']['token'];
        _status = ConnectionStateStatus.connected;

        // Persist host, port, relay key, and token
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('saved_host', _host);
          await prefs.setInt('saved_port', _port);
          await prefs.setString('saved_relay_key', _relayKey);
          if (_token != null) {
            await prefs.setString('saved_token', _token!);
          }
        } catch (_) {}

        if (_autoConnectWebSocket) {
          _connectWebSocket();
        }
        await fetchStatus();
        await fetchProjects();
        await fetchApprovals();
        notifyListeners();
        return true;
      } else {
        String errMsg = 'Pairing failed (HTTP ${response.statusCode})';
        try {
          final err = jsonDecode(response.body);
          if (err is Map && err['detail'] != null) {
            errMsg = err['detail'].toString();
          } else if (err is Map && err['error'] != null) {
            errMsg = err['error'].toString();
          }
        } catch (_) {}
        _errorMessage = errMsg;
        _status = ConnectionStateStatus.error;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _errorMessage = 'Connection error: $e';
      _status = ConnectionStateStatus.error;
      notifyListeners();
      return false;
    }
  }

  void _appendTerminalLog(String text) {
    final next = [..._terminalLogs, text];
    _terminalLogs = next.length > _maxTerminalLogs
        ? next.sublist(next.length - _maxTerminalLogs)
        : next;
  }

  void _connectWebSocket() {
    _wsSubscription?.cancel();
    _wsSubscription = null;
    _wsChannel?.sink.close();
    _wsChannel = null;
    _heartbeatTimer?.cancel();

    try {
      _lastMessageReceived = DateTime.now();
      _wsChannel = WebSocketChannel.connect(Uri.parse(_wsUrl));
      _reconnectAttempts = 0;
      _wsSubscription = _wsChannel!.stream.listen(
        (data) {
          handleWebSocketMessage(data);
        },
        onError: (err) {
          _appendTerminalLog('[WS ERROR] $err\n');
          _wsSubscription?.cancel();
          _wsSubscription = null;
          _heartbeatTimer?.cancel();
          if (_token != null && !_isManualDisconnect) {
            _scheduleReconnect();
          } else {
            _status = ConnectionStateStatus.disconnected;
            _ongoingNotifiedEndpoint = null;
            NotificationService().cancelOngoingConnectionNotification();
          }
          notifyListeners();
        },
        onDone: () {
          _wsSubscription?.cancel();
          _wsSubscription = null;
          _heartbeatTimer?.cancel();
          if (_token != null && !_isManualDisconnect) {
            _scheduleReconnect();
          } else {
            _status = ConnectionStateStatus.disconnected;
            _ongoingNotifiedEndpoint = null;
            NotificationService().cancelOngoingConnectionNotification();
          }
          notifyListeners();
        },
      );
      _startHeartbeat();
      final endpointKey = '$_host:$_port';
      if (_ongoingNotifiedEndpoint != endpointKey) {
        _ongoingNotifiedEndpoint = endpointKey;
        NotificationService().showOngoingConnectionNotification(host: _host, port: _port);
      }
    } catch (e) {
      _appendTerminalLog('[WS EXCEPTION] $e\n');
      _heartbeatTimer?.cancel();
      if (_token != null && !_isManualDisconnect) {
        _scheduleReconnect();
      } else {
        _status = ConnectionStateStatus.disconnected;
        _ongoingNotifiedEndpoint = null;
        NotificationService().cancelOngoingConnectionNotification();
      }
      notifyListeners();
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (timer) {
      if (_status != ConnectionStateStatus.connected || _wsChannel == null) {
        timer.cancel();
        return;
      }

      final silentDuration = DateTime.now().difference(_lastMessageReceived).inSeconds;
      if (silentDuration > 35) {
        debugPrint('[RemoteController] Stale WebSocket detected ($silentDuration s silent), reconnecting...');
        _scheduleReconnect();
        return;
      }

      try {
        _wsChannel?.sink.add('ping');
      } catch (e) {
        debugPrint('[RemoteController] Heartbeat ping failed: $e');
        _scheduleReconnect();
      }
    });
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    if (_token == null || _isManualDisconnect) return;

    _status = ConnectionStateStatus.connecting;
    notifyListeners();

    final delaySeconds = _reconnectAttempts == 0 ? 3 : (_reconnectAttempts == 1 ? 6 : 12);
    if (_reconnectAttempts < 3) {
      _reconnectAttempts++;
    }

    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () async {
      if (_token != null && !_isManualDisconnect) {
        await reconnectWebSocket();
      }
    });
  }

  Future<void> onAppResumed() async {
    if (_token == null || _isManualDisconnect) return;

    final now = DateTime.now();
    if (_lastResumeSyncAt != null && now.difference(_lastResumeSyncAt!).inSeconds < 3) {
      return;
    }
    _lastResumeSyncAt = now;

    bool statusRefreshed = false;
    final isStale = now.difference(_lastMessageReceived).inSeconds > 25;
    if (_wsSubscription == null || _status != ConnectionStateStatus.connected || isStale) {
      await reconnectWebSocket();
      statusRefreshed = true;
    }
    if (_activeConversationId != null && _activeConversationId!.isNotEmpty) {
      await loadConversationMessages(_activeConversationId!);
    }
    if (!statusRefreshed) {
      fetchStatus();
    }
    fetchProjects(loadActiveConversation: _activeConversationId == null || _activeConversationId!.isEmpty);
    fetchApprovals();
  }

  Future<void> syncNow() async {
    if (_token == null || _isManualDisconnect) return;
    bool statusRefreshed = false;
    if (_status != ConnectionStateStatus.connected) {
      await reconnectWebSocket();
      statusRefreshed = true;
    }
    if (_activeConversationId != null && _activeConversationId!.isNotEmpty) {
      await loadConversationMessages(_activeConversationId!);
    }
    if (!statusRefreshed) {
      await fetchStatus();
    }
    await fetchProjects(loadActiveConversation: _activeConversationId == null || _activeConversationId!.isEmpty);
    await fetchApprovals();
  }

  Future<void> reconnectWebSocket() async {
    if (_token == null || _isManualDisconnect) return;
    _reconnectTimer?.cancel();
    _status = ConnectionStateStatus.connecting;
    notifyListeners();

    try {
      final res = await _httpClient
          .get(Uri.parse('$_baseUrl/status'), headers: _authHeaders)
          .timeout(const Duration(seconds: 6));

      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        _serverStatus = ServerStatus.fromJson(body['data']);
        _status = ConnectionStateStatus.connected;
        if (_autoConnectWebSocket) {
          _connectWebSocket();
        }
        notifyListeners();
      } else if (res.statusCode == 401) {
        await disconnect(clearSavedConfig: true);
      } else {
        _scheduleReconnect();
      }
    } catch (_) {
      _scheduleReconnect();
    }
  }

  bool _shouldIgnoreAgentEvent(String? convId) {
    if (convId == null) return false;
    if (_isDraftNewConversation && _activeConversationId == null) return true;
    if (_activeConversationId != null && convId != _activeConversationId) return true;
    return false;
  }

  @visibleForTesting
  void handleWebSocketMessage(dynamic data) {
    try {
      final raw = data.toString().trim();
      _lastMessageReceived = DateTime.now();
      if (raw == 'pong') {
        return;
      }
      final json = jsonDecode(raw);
      final channel = json['channel'];
      final event = json['event'];
      final payload = json['payload'] ?? {};

      if (channel == 'terminal' && event == 'TERMINAL_DATA') {
        final text = payload['text'] ?? '';
        _appendTerminalLog(text);
        notifyListeners();
      } else if (channel == 'agent' && event == 'AGENT_TASK') {
        final convId = payload['conversation_id']?.toString();
        if (_shouldIgnoreAgentEvent(convId)) return;
        final taskName = payload['task']?.toString() ?? payload['summary']?.toString() ?? 'Menjalankan tugas';
        _currentTask = taskName;
        _updateOrCreateAgentTask(taskName, stepIndex: payload['step_index'] is int ? payload['step_index'] as int : null);
        notifyListeners();
      } else if (channel == 'agent' && event == 'AGENT_TASK_DONE') {
        final convId = payload['conversation_id']?.toString();
        if (_shouldIgnoreAgentEvent(convId)) return;
        _currentTask = null;
        _completeCurrentAgentTask();
        notifyListeners();
      } else if (channel == 'agent' && event == 'AGENT_CHUNK') {
        final convId = payload['conversation_id']?.toString();
        if (_shouldIgnoreAgentEvent(convId)) return;
        _currentTask = null;
        final chunk = payload['chunk'] ?? '';
        final stepIndex = payload['step_index'] is int ? payload['step_index'] as int : null;
        _appendAgentMessage(chunk, stepIndex: stepIndex);
      } else if (channel == 'agent' && event == 'ASK_QUESTION') {
        final convId = payload['conversation_id']?.toString();
        if (_shouldIgnoreAgentEvent(convId)) return;
        _currentTask = null;
        final rawQuestions = payload['questions'];
        final List<Map<String, dynamic>> parsedQuestions = [];
        if (rawQuestions is List) {
          for (final q in rawQuestions) {
            if (q is Map) {
              parsedQuestions.add(Map<String, dynamic>.from(q));
            }
          }
        }
        String qText = 'Pertanyaan dari Antigravity:';
        if (parsedQuestions.isNotEmpty && parsedQuestions[0]['question'] != null) {
          qText = parsedQuestions[0]['question'].toString();
        }
        final qStepIndex = payload['step_index'] is int ? payload['step_index'] as int : null;
        final qMsg = ChatMessage(
          id: 'q-${payload['step_index'] ?? DateTime.now().millisecondsSinceEpoch}',
          text: qText,
          sender: 'agent',
          timestamp: DateTime.now(),
          questions: parsedQuestions,
          stepIndex: qStepIndex,
        );
        _messages = [..._messages, qMsg];
        if (_activeConversationId != null) {
          _saveConversationCache(_activeConversationId, _messages);
        }
        notifyListeners();
      } else if (channel == 'approval' && event == 'APPROVAL_REQUESTED') {
        final req = ApprovalRequest.fromJson(payload);
        _pendingApprovals = [..._pendingApprovals, req];
        notifyListeners();
        NotificationService().showNotification(
          id: 101,
          title: 'Izin Eksekusi Diperlukan 🛡️',
          body: req.command.isNotEmpty ? req.command : 'Permintaan persetujuan baru dari PC.',
        );
      } else if (channel == 'approval' && event == 'APPROVAL_RESOLVED') {
        final resolvedId = payload['approval_id'];
        _pendingApprovals =
            _pendingApprovals.where((r) => r.id != resolvedId).toList();
        notifyListeners();
      } else if (channel == 'agent' && event == 'TASK_COMPLETED') {
        final convId = payload['conversation_id']?.toString();
        if (convId != null && _activeConversationId != null && convId != _activeConversationId) {
          return;
        }
        _currentTask = null;
        _completeCurrentAgentTask();
        final msg = payload['message']?.toString() ?? 'Antigravity telah menyelesaikan respon.';
        NotificationService().showNotification(
          id: 102,
          title: 'Tugas Selesai ✅',
          body: msg,
        );
      } else if (channel == 'system' && event == 'WORKSPACE_CHANGED') {
        final newPath = payload['workspace'];
        if (newPath != null) {
          fetchProjects();
        }
      } else if (channel == 'system' && event == 'SYSTEM_STATUS' && payload is Map) {
        _applyServerStatus(
          ServerStatus.fromJson(Map<String, dynamic>.from(payload)),
        );
      }
    } catch (_) {}
  }

  void _updateOrCreateAgentTask(String task, {int? stepIndex}) {
    final lastUserIndex = _messages.lastIndexWhere((m) => m.sender == 'user');
    final lastAgentIndex = _messages.lastIndexWhere((m) => m.sender == 'agent');

    // Only update existing agent message if it was created AFTER the last user prompt
    if (lastAgentIndex >= 0 && (lastUserIndex == -1 || lastAgentIndex > lastUserIndex)) {
      final current = _messages[lastAgentIndex];
      final updatedTasks = current.tasks.contains(task) ? current.tasks : [...current.tasks, task];
      _messages = [
        ..._messages.sublist(0, lastAgentIndex),
        current.copyWith(
          tasks: updatedTasks,
          activeTask: task,
        ),
        ..._messages.sublist(lastAgentIndex + 1),
      ];
    } else {
      _messages = [
        ..._messages,
        ChatMessage(
          id: stepIndex != null ? 'step-$stepIndex' : 'agent-${DateTime.now().millisecondsSinceEpoch}',
          text: '',
          sender: 'agent',
          timestamp: DateTime.now(),
          tasks: [task],
          activeTask: task,
        ),
      ];
    }
  }

  void _completeCurrentAgentTask() {
    final lastUserIndex = _messages.lastIndexWhere((m) => m.sender == 'user');
    final lastAgentIndex = _messages.lastIndexWhere((m) => m.sender == 'agent');
    if (lastAgentIndex >= 0 && (lastUserIndex == -1 || lastAgentIndex > lastUserIndex)) {
      final current = _messages[lastAgentIndex];
      _messages = [
        ..._messages.sublist(0, lastAgentIndex),
        current.copyWith(clearActiveTask: true),
        ..._messages.sublist(lastAgentIndex + 1),
      ];
      if (_activeConversationId != null) {
        _saveConversationCache(_activeConversationId, _messages);
      }
    }
  }

  void _appendAgentMessage(String chunk, {int? stepIndex}) {
    if (chunk.trim().isEmpty) return;

    if (stepIndex != null) {
      final existingIndex = _messages.indexWhere((m) => m.id == 'step-$stepIndex');
      if (existingIndex >= 0) {
        final existing = _messages[existingIndex];
        _messages = [
          ..._messages.sublist(0, existingIndex),
          existing.copyWith(text: chunk, clearActiveTask: true),
          ..._messages.sublist(existingIndex + 1),
        ];
        if (_activeConversationId != null) {
          _scheduleSaveCache();
        }
        notifyListeners();
        return;
      }
    }

    final lastUserIndex = _messages.lastIndexWhere((m) => m.sender == 'user');
    final pendingAgentIndex = _messages.lastIndexWhere(
      (m) => m.sender == 'agent' && m.text.isEmpty && (lastUserIndex == -1 || _messages.indexOf(m) > lastUserIndex),
    );
    if (pendingAgentIndex >= 0) {
      final existing = _messages[pendingAgentIndex];
      _messages = [
        ..._messages.sublist(0, pendingAgentIndex),
        existing.copyWith(text: chunk, clearActiveTask: true),
        ..._messages.sublist(pendingAgentIndex + 1),
      ];
      if (_activeConversationId != null) {
        _scheduleSaveCache();
      }
      notifyListeners();
      return;
    }

    _messages = [
      ..._messages,
      ChatMessage(
        id: stepIndex != null ? 'step-$stepIndex' : 'msg-${DateTime.now().millisecondsSinceEpoch}',
        text: chunk,
        sender: 'agent',
        timestamp: DateTime.now(),
      ),
    ];
    if (_activeConversationId != null) {
      _scheduleSaveCache();
    }
    notifyListeners();
  }

  Future<void> sendPrompt(String text) async {
    if (text.trim().isEmpty) return;

    _messages = [
      ..._messages,
      ChatMessage(
        id: 'usr-${DateTime.now().millisecondsSinceEpoch}',
        text: text,
        sender: 'user',
        timestamp: DateTime.now(),
      ),
    ];
    if (_activeConversationId != null) {
      _saveConversationCache(_activeConversationId, _messages);
    }
    notifyListeners();

    try {
      final isNewConv = _isDraftNewConversation || _activeConversationId == null;
      final res = await _httpClient.post(
        Uri.parse('$_baseUrl/prompt'),
        headers: _authHeaders,
        body: jsonEncode({
          'prompt': text,
          if (!isNewConv && _activeConversationId != null)
            'conversation_id': _activeConversationId,
          if (isNewConv) 'new_conversation': true,
          if (_activeProject != null) 'workspace': _activeProject!.path,
        }),
      );
      if (res.statusCode == 200) {
        try {
          final body = jsonDecode(res.body);
          if (body is Map) {
            final cid = body['conversation_id'];
            if (cid != null) {
              _isDraftNewConversation = false;
              if (_activeConversationId != cid) {
                _activeConversationId = cid.toString();
              }
              _saveConversationCache(cid.toString(), _messages);
              notifyListeners();
              if (isNewConv && _activeProject != null) {
                fetchConversationsForWorkspace(_activeProject!.path);
              }
            }
          }
        } catch (_) {}
      } else {
        String detail = 'Gagal mengirim instruksi ke Antigravity';
        try {
          final body = jsonDecode(res.body);
          if (body is Map && body['detail'] != null) {
            detail = body['detail'].toString();
          }
        } catch (_) {}
        _messages = [
          ..._messages,
          ChatMessage(
            id: 'err-${DateTime.now().millisecondsSinceEpoch}',
            text: '[Error] $detail',
            sender: 'system',
            timestamp: DateTime.now(),
          ),
        ];
        notifyListeners();
      }
    } catch (e) {
      _messages = [
        ..._messages,
        ChatMessage(
          id: 'sys-${DateTime.now().millisecondsSinceEpoch}',
          text: 'Error sending prompt: $e',
          sender: 'system',
          timestamp: DateTime.now(),
        ),
      ];
      notifyListeners();
    }
  }

  Future<bool> answerQuestion({
    required String conversationId,
    required int stepIndex,
    required List<Map<String, dynamic>> answers,
    required String formattedText,
  }) async {
    final optimisticId = 'usr-${DateTime.now().millisecondsSinceEpoch}';
    _messages = [
      ..._messages,
      ChatMessage(
        id: optimisticId,
        text: formattedText,
        sender: 'user',
        timestamp: DateTime.now(),
      ),
    ];
    if (_activeConversationId != null) {
      _saveConversationCache(_activeConversationId, _messages);
    }
    notifyListeners();

    bool failAnswer(String errorText) {
      _messages = [
        ..._messages.where((m) => m.id != optimisticId),
        ChatMessage(
          id: 'err-${DateTime.now().millisecondsSinceEpoch}',
          text: errorText,
          sender: 'system',
          timestamp: DateTime.now(),
        ),
      ];
      if (_activeConversationId != null) {
        _saveConversationCache(_activeConversationId, _messages);
      }
      notifyListeners();
      return false;
    }

    try {
      final res = await _httpClient.post(
        Uri.parse('$_baseUrl/question/answer'),
        headers: _authHeaders,
        body: jsonEncode({
          'conversation_id': conversationId,
          'step_index': stepIndex,
          'answers': answers,
          'formatted_text': formattedText,
        }),
      );
      if (res.statusCode == 200) {
        try {
          final body = jsonDecode(res.body);
          if (body is Map && body['rpc_success'] == false) {
            return failAnswer('[Error] ${body['detail']?.toString() ?? 'Dialog PC tidak merespons jawaban'}');
          }
        } catch (_) {}
        return true;
      }

      String detail = 'Gagal mengirim jawaban dialog ke PC';
      try {
        final body = jsonDecode(res.body);
        if (body is Map && body['detail'] != null) {
          detail = body['detail'].toString();
        }
      } catch (_) {}
      return failAnswer('[Error] $detail');
    } catch (e) {
      return failAnswer('Error answering question: $e');
    }
  }

  Future<void> executeCommand(String command) async {
    if (command.trim().isEmpty) return;

    _appendTerminalLog('\$ $command\n');
    notifyListeners();

    try {
      await _httpClient.post(
        Uri.parse('$_baseUrl/terminal/execute'),
        headers: _authHeaders,
        body: jsonEncode({
          'command': command,
          'cwd': _activeProject?.path,
        }),
      );
    } catch (e) {
      _appendTerminalLog('[ERROR] $e\n');
      notifyListeners();
    }
  }

  Future<bool> resolveApproval(
    String approvalId,
    String decision, [
    String? feedback,
  ]) async {
    try {
      final res = await _httpClient.post(
        Uri.parse('$_baseUrl/approval'),
        headers: _authHeaders,
        body: jsonEncode({
          'approval_id': approvalId,
          'decision': decision,
          'feedback': feedback ?? '',
        }),
      );
      if (res.statusCode == 200) {
        _pendingApprovals =
            _pendingApprovals.where((r) => r.id != approvalId).toList();
        notifyListeners();
        return true;
      }
      return false;
    } catch (e) {
      _appendTerminalLog('[APPROVAL ERROR] $e\n');
      notifyListeners();
      return false;
    }
  }

  Future<void> fetchStatus() async {
    if (_isDisposed || _isFetchingStatus || !hasSession) return;
    _isFetchingStatus = true;
    try {
      final res = await _httpClient
          .get(
            Uri.parse('$_baseUrl/status'),
            headers: _authHeaders,
          )
          .timeout(const Duration(seconds: 5));
      if (_isDisposed) return;
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body is Map && body['data'] is Map) {
          _applyServerStatus(
            ServerStatus.fromJson(
              Map<String, dynamic>.from(body['data'] as Map),
            ),
          );
        }
      }
    } catch (_) {
    } finally {
      _isFetchingStatus = false;
    }
  }

  Future<void> fetchProjects({bool loadActiveConversation = true}) async {
    try {
      final res = await _httpClient.get(
        Uri.parse('$_baseUrl/projects'),
        headers: _authHeaders,
      );
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final list = (body['data'] as List<dynamic>?) ?? [];
        _projects = list
            .map((item) => ProjectInfo.fromJson(item as Map<String, dynamic>))
            .toList();

        // Update active project
        final activeMatch = _projects.where((p) => p.isActive);
        if (activeMatch.isNotEmpty) {
          _activeProject = activeMatch.first;
        } else if (_projects.isNotEmpty && _activeProject == null) {
          _activeProject = _projects.first;
        }

        if (_activeProject != null) {
          await fetchConversationsForWorkspace(_activeProject!.path);
          if (loadActiveConversation && _conversations.isNotEmpty && !_isDraftNewConversation) {
            final targetId = (_activeConversationId != null &&
                    _conversations.any((c) => c.id == _activeConversationId))
                ? _activeConversationId!
                : _conversations.first.id;
            await loadConversationMessages(targetId);
          }
        }
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<bool> selectProject(ProjectInfo project) async {
    try {
      final res = await _httpClient.post(
        Uri.parse('$_baseUrl/projects/active'),
        headers: _authHeaders,
        body: jsonEncode({'path': project.path}),
      );
      if (res.statusCode == 200) {
        _isDraftNewConversation = false;
        _activeProject = project.copyWith(isActive: true);
        _projects = _projects
            .map((p) => p.copyWith(isActive: p.path == project.path))
            .toList();
        await fetchConversationsForWorkspace(project.path);
        if (_conversations.isNotEmpty) {
          await loadConversationMessages(_conversations.first.id);
        } else {
          startNewChat();
        }
        notifyListeners();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  String _extractApiError(http.Response res, String fallback) {
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        if (decoded['detail'] != null && decoded['detail'].toString().trim().isNotEmpty) {
          return decoded['detail'].toString();
        }
        if (decoded['error'] != null && decoded['error'].toString().trim().isNotEmpty) {
          return decoded['error'].toString();
        }
      }
    } catch (_) {}
    return '$fallback (HTTP ${res.statusCode})';
  }

  Future<Map<String, dynamic>?> browseHostDirectories([String? path]) async {
    if (!hasSession) return null;
    try {
      final cleanPath = path?.trim() ?? '';
      final uri = Uri.parse('$_baseUrl/projects/browse').replace(
        queryParameters: cleanPath.isNotEmpty ? {'path': cleanPath} : null,
      );
      final res = await _httpClient
          .get(uri, headers: _authHeaders)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body is Map && body['data'] is Map) {
          return Map<String, dynamic>.from(body['data'] as Map);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<({bool success, String? error, bool openedInIde})> openProjectPath(
    String path, {
    bool openInIde = false,
  }) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      return (success: false, error: 'Path folder tidak boleh kosong', openedInIde: false);
    }
    try {
      final res = await _httpClient
          .post(
            Uri.parse('$_baseUrl/projects/open'),
            headers: _authHeaders,
            body: jsonEncode({
              'path': trimmed,
              'open_in_ide': openInIde,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final data = (body is Map && body['data'] is Map)
            ? Map<String, dynamic>.from(body['data'] as Map)
            : const <String, dynamic>{};
        _isDraftNewConversation = false;
        await fetchProjects(loadActiveConversation: true);
        if (_conversations.isEmpty) {
          startNewChat();
        }
        await fetchStatus();
        notifyListeners();
        return (
          success: true,
          error: null,
          openedInIde: data['opened_in_ide'] == true,
        );
      }
      return (
        success: false,
        error: _extractApiError(res, 'Gagal membuka folder project'),
        openedInIde: false,
      );
    } catch (e) {
      return (success: false, error: 'Gagal menghubungi server: $e', openedInIde: false);
    }
  }

  Future<({bool success, String? error, bool openedInIde})> createProject({
    required String parentPath,
    required String name,
    bool openInIde = false,
  }) async {
    final trimmedParent = parentPath.trim();
    final trimmedName = name.trim();
    if (trimmedParent.isEmpty) {
      return (success: false, error: 'Folder induk tidak boleh kosong', openedInIde: false);
    }
    if (trimmedName.isEmpty) {
      return (success: false, error: 'Nama project tidak boleh kosong', openedInIde: false);
    }
    try {
      final res = await _httpClient
          .post(
            Uri.parse('$_baseUrl/projects/create'),
            headers: _authHeaders,
            body: jsonEncode({
              'parent_path': trimmedParent,
              'name': trimmedName,
              'open_in_ide': openInIde,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final data = (body is Map && body['data'] is Map)
            ? Map<String, dynamic>.from(body['data'] as Map)
            : const <String, dynamic>{};
        await fetchProjects(loadActiveConversation: false);
        startNewChat();
        await fetchStatus();
        notifyListeners();
        return (
          success: true,
          error: null,
          openedInIde: data['opened_in_ide'] == true,
        );
      }
      return (
        success: false,
        error: _extractApiError(res, 'Gagal membuat folder project'),
        openedInIde: false,
      );
    } catch (e) {
      return (success: false, error: 'Gagal menghubungi server: $e', openedInIde: false);
    }
  }

  Future<void> fetchConversationsForWorkspace(String workspacePath) async {
    try {
      final uri = Uri.parse('$_baseUrl/conversations')
          .replace(queryParameters: {'workspace': workspacePath});
      final res = await _httpClient.get(uri, headers: _authHeaders);
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final list = (body['data'] as List<dynamic>?) ?? [];
        _conversations = list
            .map((item) =>
                ConversationSummary.fromJson(item as Map<String, dynamic>))
            .toList();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> loadConversationMessages(String conversationId) async {
    if (_inFlightMessagesConvId == conversationId && _inFlightMessagesFuture != null) {
      return _inFlightMessagesFuture!;
    }
    _inFlightMessagesConvId = conversationId;
    final future = _loadConversationMessagesInternal(conversationId);
    _inFlightMessagesFuture = future;
    try {
      await future;
    } finally {
      if (_inFlightMessagesConvId == conversationId) {
        _inFlightMessagesConvId = null;
        _inFlightMessagesFuture = null;
      }
    }
  }

  bool _messagesSnapshotEquals(List<ChatMessage> a, List<ChatMessage> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    if (a.isEmpty) return true;
    return a.first.id == b.first.id &&
        a.last.id == b.last.id &&
        a.last.text == b.last.text &&
        a.last.activeTask == b.last.activeTask;
  }

  Future<void> _loadConversationMessagesInternal(String conversationId) async {
    try {
      _isDraftNewConversation = false;
      final isSwitch = _activeConversationId != conversationId;
      _activeConversationId = conversationId;

      // 1. Immediately restore cached messages only when switching conversations or empty
      if (isSwitch || _messages.isEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final rawJson = prefs.getString('cached_messages_$conversationId');
          if (rawJson != null && rawJson.isNotEmpty) {
            final cachedList = rawJson.length > _isolateThresholdChars
                ? await compute(_parseMessagesFromListJson, rawJson)
                : _parseMessagesFromListJson(rawJson);
            if (_activeConversationId == conversationId && cachedList.isNotEmpty) {
              _messages = cachedList;
              notifyListeners();
            }
          }
        } catch (_) {}
      }

      // 2. Fetch fresh messages (bounded to recent 120 to prevent multi-MB stalls)
      final uri = Uri.parse('$_baseUrl/conversations/$conversationId/messages')
          .replace(queryParameters: {'limit': '120'});
      final res = await _httpClient
          .get(uri, headers: _authHeaders)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final freshMessages = res.body.length > _isolateThresholdChars
            ? await compute(_parseMessagesFromApiJson, res.body)
            : _parseMessagesFromApiJson(res.body);

        if (_activeConversationId != conversationId) return;
        if (_messagesSnapshotEquals(_messages, freshMessages)) {
          return;
        }
        _messages = freshMessages;
        _saveConversationCache(conversationId, _messages);
        notifyListeners();
      }
    } catch (_) {}
  }

  void startNewChat() {
    _isDraftNewConversation = true;
    _activeConversationId = null;
    _currentTask = null;
    _messages = const [];
    try {
      SharedPreferences.getInstance().then((prefs) {
        prefs.remove('cached_active_conv_id');
      }).catchError((_) {});
    } catch (_) {}
    notifyListeners();
  }

  Future<bool> deleteConversation(String conversationId) async {
    try {
      final res = await _httpClient.delete(
        Uri.parse('$_baseUrl/conversations/$conversationId'),
        headers: _authHeaders,
      );
      if (res.statusCode == 200) {
        _conversations =
            _conversations.where((c) => c.id != conversationId).toList();
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove('cached_messages_$conversationId');
          if (_activeConversationId == conversationId) {
            await prefs.remove('cached_active_conv_id');
          }
        } catch (_) {}

        if (_activeConversationId == conversationId) {
          if (_conversations.isNotEmpty) {
            await loadConversationMessages(_conversations.first.id);
          } else {
            startNewChat();
          }
        } else {
          notifyListeners();
        }
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> fetchApprovals() async {
    try {
      final res = await _httpClient.get(
        Uri.parse('$_baseUrl/approvals'),
        headers: _authHeaders,
      );
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final list = (body['data'] as List<dynamic>?) ?? [];
        _pendingApprovals =
            list.map((item) => ApprovalRequest.fromJson(item)).toList();
        notifyListeners();
      }
    } catch (_) {}
  }

  void clearTerminal() {
    _terminalLogs = const [];
    notifyListeners();
  }

  // Power Controls (Feature 6)
  Future<bool> controlPower(String action) async {
    try {
      final res = await _httpClient.post(
        Uri.parse('$_baseUrl/system/power/$action'),
        headers: _authHeaders,
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // File Explorer & Diff Viewer (Feature 4)
  Future<Map<String, dynamic>?> fetchFileTree([String path = '']) async {
    try {
      final uri = Uri.parse('$_baseUrl/files/tree').replace(
        queryParameters: path.isNotEmpty ? {'path': path} : null,
      );
      final res = await _httpClient.get(uri, headers: _authHeaders);
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        return body['data'] as Map<String, dynamic>?;
      }
    } catch (_) {}
    return null;
  }

  Future<String?> fetchFileContent(String path) async {
    try {
      final uri = Uri.parse('$_baseUrl/files/content').replace(
        queryParameters: {'path': path},
      );
      final res = await _httpClient.get(uri, headers: _authHeaders);
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        return body['data']?['content'] as String?;
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> fetchGitDiff() async {
    try {
      final res = await _httpClient.get(
        Uri.parse('$_baseUrl/git/diff'),
        headers: _authHeaders,
      );
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        return body['data'] as Map<String, dynamic>?;
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> uploadFile({
    String? filePath,
    String? fileName,
    List<int>? fileBytes,
  }) async {
    if (_token == null) return null;
    try {
      final uploadUrl = Uri.parse('$_baseUrl/upload');
      final request = http.MultipartRequest('POST', uploadUrl);
      request.headers.addAll({
        'Authorization': 'Bearer $_token',
        if (_relayKey.isNotEmpty) 'X-Relay-Key': _relayKey,
      });

      final name = fileName ?? (filePath != null ? filePath.split(RegExp(r'[\\/]')).last : 'upload');

      if (fileBytes != null) {
        request.files.add(
          http.MultipartFile.fromBytes('file', fileBytes, filename: name),
        );
      } else if (filePath != null) {
        request.files.add(
          await http.MultipartFile.fromPath('file', filePath, filename: name),
        );
      } else {
        return null;
      }

      final streamedResponse = await _httpClient.send(request).timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map && body['success'] == true) {
          return Map<String, dynamic>.from(body['data']);
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> disconnect({bool clearSavedConfig = true}) async {
    _isManualDisconnect = true;
    _ongoingNotifiedEndpoint = null;
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    NotificationService().cancelOngoingConnectionNotification();
    _wsSubscription?.cancel();
    _wsSubscription = null;
    _wsChannel?.sink.close();
    _wsChannel = null;
    _status = ConnectionStateStatus.disconnected;
    _token = null;

    if (clearSavedConfig) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('saved_token');
      } catch (_) {}
    }

    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _isManualDisconnect = true;
    _ongoingNotifiedEndpoint = null;
    _cacheDebounceTimer?.cancel();
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    NotificationService().cancelOngoingConnectionNotification();
    _wsSubscription?.cancel();
    _wsChannel?.sink.close();
    _httpClient.close();
    _hasSessionNotifier.dispose();
    _messagesNotifier.dispose();
    _serverStatusNotifier.dispose();
    super.dispose();
  }

  // Testing helper
  @visibleForTesting
  void setSessionForTest({
    required String host,
    required int port,
    required String token,
    ConnectionStateStatus status = ConnectionStateStatus.connected,
    List<ProjectInfo>? testProjects,
  }) {
    _host = host;
    _port = port;
    _token = token;
    _status = status;
    if (testProjects != null) {
      _projects = testProjects;
      if (testProjects.isNotEmpty) {
        _activeProject = testProjects.first;
      }
    }
    _syncNotifiers();
  }

  @visibleForTesting
  void setActiveConversationForTest(String convId) {
    _isDraftNewConversation = false;
    _activeConversationId = convId;
  }

  @visibleForTesting
  void appendTerminalLogForTest(String text) {
    _appendTerminalLog(text);
    notifyListeners();
  }

  @visibleForTesting
  void setMessagesForTest(List<ChatMessage> testMessages) {
    _messages = List.from(testMessages);
    notifyListeners();
  }
}
