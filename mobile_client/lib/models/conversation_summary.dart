class ConversationSummary {
  final String id;
  final String title;
  final String preview;
  final int stepCount;
  final String lastModified;
  final String workspace;

  const ConversationSummary({
    required this.id,
    required this.title,
    required this.preview,
    required this.stepCount,
    required this.lastModified,
    this.workspace = '',
  });

  factory ConversationSummary.fromJson(Map<String, dynamic> json) {
    return ConversationSummary(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? 'Percakapan Antigravity',
      preview: json['preview'] as String? ?? '',
      stepCount: (json['steps'] ?? json['step_count']) as int? ?? 0,
      lastModified: json['last_modified'] as String? ?? '',
      workspace: json['workspace'] as String? ?? '',
    );
  }

  ConversationSummary copyWith({
    String? id,
    String? title,
    String? preview,
    int? stepCount,
    String? lastModified,
    String? workspace,
  }) {
    return ConversationSummary(
      id: id ?? this.id,
      title: title ?? this.title,
      preview: preview ?? this.preview,
      stepCount: stepCount ?? this.stepCount,
      lastModified: lastModified ?? this.lastModified,
      workspace: workspace ?? this.workspace,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConversationSummary &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          title == other.title &&
          preview == other.preview &&
          stepCount == other.stepCount &&
          lastModified == other.lastModified &&
          workspace == other.workspace;

  @override
  int get hashCode => Object.hash(
        id,
        title,
        preview,
        stepCount,
        lastModified,
        workspace,
      );
}
