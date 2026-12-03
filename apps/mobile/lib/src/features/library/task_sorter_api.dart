import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';

/// One task the client typed, and where it ended up.
///
/// `quadrant` is null until it is dragged into a box. The four values are the
/// owner's own names for the boxes; nothing here scores or ranks them.
class SortedTaskItem {
  const SortedTaskItem({
    required this.id,
    required this.text,
    this.quadrant,
    this.remindAt,
    this.reminded = false,
  });

  final String id;
  final String text;
  final String? quadrant;

  /// When the client asked to be reminded, or null.
  final DateTime? remindAt;

  /// True once the reminder has actually gone out.
  final bool reminded;

  factory SortedTaskItem.fromJson(Map<String, dynamic> json) {
    final rawRemindAt = json['remindAt'] as String?;
    return SortedTaskItem(
      id: json['id'] as String? ?? '',
      text: json['text'] as String? ?? '',
      quadrant: json['quadrant'] as String?,
      remindAt: rawRemindAt == null ? null : DateTime.tryParse(rawRemindAt),
      reminded: json['reminded'] as bool? ?? false,
    );
  }

  SortedTaskItem copyWith({
    String? quadrant,
    DateTime? remindAt,
    bool clearReminder = false,
    bool? reminded,
  }) {
    return SortedTaskItem(
      id: id,
      text: text,
      quadrant: quadrant ?? this.quadrant,
      remindAt: clearReminder ? null : (remindAt ?? this.remindAt),
      reminded: clearReminder ? false : (reminded ?? this.reminded),
    );
  }
}

/// What `GET /tasks` answers: the list, and whether it is shared.
///
/// The switch's state comes from the server with the list rather than from a
/// local flag, so a share turned on from one phone reads as on everywhere and a
/// share that failed to save cannot look like a share that happened.
class TaskSorterSnapshot {
  const TaskSorterSnapshot({
    required this.tasks,
    required this.shared,
    this.sharedAt,
  });

  final List<SortedTaskItem> tasks;
  final bool shared;
  final DateTime? sharedAt;
}

/// The client's half of the task sorter.
///
/// The list is server state (`/tasks`), not a form mailed in at the end: a task
/// added at 11am is still there at 7pm with the app closed in between, and the
/// reminder the client set is a real row a sweep will fire.
class TaskSorterApi {
  TaskSorterApi(this._dio);

  final Dio _dio;

  Future<TaskSorterSnapshot> load() async {
    final res = await _dio.get<Map<String, dynamic>>('/tasks');
    final body = res.data ?? const <String, dynamic>{};
    final rows = body['tasks'];
    final rawSharedAt = body['sharedAt'] as String?;
    return TaskSorterSnapshot(
      tasks: rows is List
          ? rows
              .whereType<Map<String, dynamic>>()
              .map(SortedTaskItem.fromJson)
              .toList(growable: false)
          : const [],
      // An older api (before the switch existed) answers no key at all. Absent
      // is "not shared", which is the private default, never an error.
      shared: body['shared'] as bool? ?? false,
      sharedAt: rawSharedAt == null ? null : DateTime.tryParse(rawSharedAt),
    );
  }

  /// The sorter's one sharing switch. Returns what the server stored, so the
  /// screen shows the server's answer rather than what it hoped for.
  Future<bool> setShared(bool shared) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/tasks/share',
      data: {'shared': shared},
    );
    final stored = res.data?['shared'];
    if (stored is! bool) {
      throw StateError('sharing was not saved');
    }
    return stored;
  }

  /// Adds one task. The api screens the text on the way in and answers with the
  /// help flags, exactly as a journal entry does.
  Future<({SortedTaskItem task, bool showHelp, bool helpOffer})> add(String text) async {
    final res = await _dio.post<Map<String, dynamic>>('/tasks', data: {'text': text});
    final body = res.data ?? const <String, dynamic>{};
    final task = body['task'];
    if (task is! Map<String, dynamic>) {
      throw StateError('the task was not saved');
    }
    final safety = body['safety'];
    return (
      task: SortedTaskItem.fromJson(task),
      showHelp: safety is Map && safety['showHelp'] == true,
      helpOffer: safety is Map && safety['helpOffer'] == true,
    );
  }

  /// Moves a task into one of the four boxes. `null` puts it back in the list.
  Future<SortedTaskItem> move(String id, String? quadrant) async {
    final res = await _dio.patch<Map<String, dynamic>>('/tasks/$id', data: {'quadrant': quadrant});
    final task = res.data?['task'];
    if (task is! Map<String, dynamic>) {
      throw StateError('the task was not moved');
    }
    return SortedTaskItem.fromJson(task);
  }

  Future<SortedTaskItem> setReminder(String id, DateTime at) async {
    final res = await _dio.put<Map<String, dynamic>>(
      '/tasks/$id/reminder',
      data: {'remindAt': at.toUtc().toIso8601String()},
    );
    final task = res.data?['task'];
    if (task is! Map<String, dynamic>) {
      throw StateError('the reminder was not saved');
    }
    return SortedTaskItem.fromJson(task);
  }

  Future<SortedTaskItem> clearReminder(String id) async {
    final res = await _dio.delete<Map<String, dynamic>>('/tasks/$id/reminder');
    final task = res.data?['task'];
    if (task is! Map<String, dynamic>) {
      throw StateError('the reminder was not cleared');
    }
    return SortedTaskItem.fromJson(task);
  }

  Future<void> remove(String id) async {
    await _dio.delete<Map<String, dynamic>>('/tasks/$id');
  }
}

final taskSorterApiProvider = Provider<TaskSorterApi>((ref) {
  return TaskSorterApi(ref.watch(dioClientProvider));
});
