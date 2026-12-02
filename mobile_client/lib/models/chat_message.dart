import 'package:flutter/foundation.dart';

class ChatMessage {
  final String id;
  final String text;
  final String sender; // 'user', 'agent', 'system'
  final DateTime timestamp;
  final bool isThinking;
  final List<String> tasks;
  final String? activeTask;
  final List<Map<String, dynamic>>? questions;
  final int? stepIndex;

  const ChatMessage({
    required this.id,
    required this.text,
    required this.sender,
    required this.timestamp,
    this.isThinking = false,
    this.tasks = const [],
    this.activeTask,
    this.questions,
    this.stepIndex,
  });

  ChatMessage copyWith({
    String? id,
    String? text,
    String? sender,
    DateTime? timestamp,
    bool? isThinking,
    List<String>? tasks,
    String? activeTask,
    bool clearActiveTask = false,
    List<Map<String, dynamic>>? questions,
    int? stepIndex,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      text: text ?? this.text,
      sender: sender ?? this.sender,
      timestamp: timestamp ?? this.timestamp,
      isThinking: isThinking ?? this.isThinking,
      tasks: tasks ?? this.tasks,
      activeTask: clearActiveTask ? null : (activeTask ?? this.activeTask),
      questions: questions ?? this.questions,
      stepIndex: stepIndex ?? this.stepIndex,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'sender': sender,
        'timestamp': timestamp.toIso8601String(),
        'is_thinking': isThinking,
        'tasks': tasks,
        if (activeTask != null) 'active_task': activeTask,
        if (questions != null) 'questions': questions,
        if (stepIndex != null) 'step_index': stepIndex,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    DateTime ts;
    try {
      ts = DateTime.parse(json['timestamp']?.toString() ?? '');
    } catch (_) {
      ts = DateTime.now();
    }
    final rawTasks = json['tasks'] as List<dynamic>?;
    final taskList = rawTasks != null
        ? rawTasks.map((t) => t.toString()).toList()
        : const <String>[];

    List<Map<String, dynamic>>? parsedQuestions;
    if (json['questions'] is List) {
      parsedQuestions = (json['questions'] as List)
          .whereType<Map<String, dynamic>>()
          .toList();
    }

    return ChatMessage(
      id: json['id']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
      sender: json['sender']?.toString() ?? 'agent',
      timestamp: ts,
      isThinking: json['is_thinking'] == true,
      tasks: taskList,
      activeTask: json['active_task']?.toString(),
      questions: parsedQuestions,
      stepIndex: json['step_index'] is int ? json['step_index'] as int : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatMessage &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          text == other.text &&
          sender == other.sender &&
          timestamp == other.timestamp &&
          isThinking == other.isThinking &&
          activeTask == other.activeTask &&
          stepIndex == other.stepIndex &&
          listEquals(tasks, other.tasks) &&
          listEquals(questions, other.questions);

  @override
  int get hashCode => Object.hash(
        id,
        text,
        sender,
        timestamp,
        isThinking,
        activeTask,
        stepIndex,
        Object.hashAll(tasks),
        questions != null ? Object.hashAll(questions!) : null,
      );
}
