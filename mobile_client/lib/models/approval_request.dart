class ApprovalRequest {
  final String id;
  final String actionType;
  final String command;
  final int timeoutSeconds;

  const ApprovalRequest({
    required this.id,
    required this.actionType,
    required this.command,
    required this.timeoutSeconds,
  });

  factory ApprovalRequest.fromJson(Map<String, dynamic> json) {
    return ApprovalRequest(
      id: json['approval_id'] as String? ?? '',
      actionType: json['action_type'] as String? ?? 'COMMAND',
      command: json['command'] as String? ?? '',
      timeoutSeconds: json['timeout_seconds'] as int? ?? 120,
    );
  }

  ApprovalRequest copyWith({
    String? id,
    String? actionType,
    String? command,
    int? timeoutSeconds,
  }) {
    return ApprovalRequest(
      id: id ?? this.id,
      actionType: actionType ?? this.actionType,
      command: command ?? this.command,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ApprovalRequest &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          actionType == other.actionType &&
          command == other.command &&
          timeoutSeconds == other.timeoutSeconds;

  @override
  int get hashCode => Object.hash(id, actionType, command, timeoutSeconds);
}
