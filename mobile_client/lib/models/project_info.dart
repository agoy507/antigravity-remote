import 'conversation_summary.dart';

class ProjectInfo {
  final String id;
  final String name;
  final String path;
  final int conversationCount;
  final String latestModified;
  final bool isActive;
  final List<ConversationSummary> conversations;

  const ProjectInfo({
    required this.id,
    required this.name,
    required this.path,
    required this.conversationCount,
    required this.latestModified,
    this.isActive = false,
    this.conversations = const [],
  });

  factory ProjectInfo.fromJson(Map<String, dynamic> json) {
    final rawConvs = (json['conversations'] as List<dynamic>?) ?? [];
    final convs = rawConvs
        .map((c) => ConversationSummary.fromJson(c as Map<String, dynamic>))
        .toList();

    return ProjectInfo(
      id: json['id'] as String? ?? json['path'] as String? ?? '',
      name: json['name'] as String? ?? 'Workspace',
      path: json['path'] as String? ?? '',
      conversationCount: json['conversation_count'] as int? ?? 0,
      latestModified: json['latest_modified'] as String? ?? '',
      isActive: json['is_active'] as bool? ?? false,
      conversations: convs,
    );
  }

  ProjectInfo copyWith({
    String? id,
    String? name,
    String? path,
    int? conversationCount,
    String? latestModified,
    bool? isActive,
    List<ConversationSummary>? conversations,
  }) {
    return ProjectInfo(
      id: id ?? this.id,
      name: name ?? this.name,
      path: path ?? this.path,
      conversationCount: conversationCount ?? this.conversationCount,
      latestModified: latestModified ?? this.latestModified,
      isActive: isActive ?? this.isActive,
      conversations: conversations ?? this.conversations,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProjectInfo &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          path == other.path &&
          conversationCount == other.conversationCount &&
          latestModified == other.latestModified &&
          isActive == other.isActive;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        path,
        conversationCount,
        latestModified,
        isActive,
      );
}
