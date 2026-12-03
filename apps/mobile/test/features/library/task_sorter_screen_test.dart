import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:okuvu/src/features/library/task_sorter_api.dart';
import 'package:okuvu/src/features/library/task_sorter_screen.dart';

/// A stand-in for `/tasks` that keeps the list in memory.
///
/// The screen is what is under test, so the fake records what the screen asked
/// for and answers the way the api does: a move returns the same task with its
/// new box, and a reminder returns the task with the instant it was given.
class _FakeTaskSorterApi extends TaskSorterApi {
  _FakeTaskSorterApi({List<SortedTaskItem> tasks = const []}) : _tasks = [...tasks], super(Dio());

  final List<SortedTaskItem> _tasks;
  final List<(String id, String? quadrant)> moves = [];
  final List<(String id, DateTime at)> reminders = [];
  final List<String> cleared = [];

  int _seq = 0;

  @override
  Future<List<SortedTaskItem>> load() async => [..._tasks];

  @override
  Future<({SortedTaskItem task, bool showHelp, bool helpOffer})> add(String text) async {
    _seq += 1;
    final task = SortedTaskItem(id: 'new-$_seq', text: text);
    _tasks.add(task);
    return (task: task, showHelp: false, helpOffer: false);
  }

  @override
  Future<SortedTaskItem> move(String id, String? quadrant) async {
    moves.add((id, quadrant));
    final index = _tasks.indexWhere((task) => task.id == id);
    final next = _tasks[index].copyWith(quadrant: quadrant);
    _tasks[index] = next;
    return next;
  }

  @override
  Future<SortedTaskItem> setReminder(String id, DateTime at) async {
    reminders.add((id, at));
    final index = _tasks.indexWhere((task) => task.id == id);
    final next = _tasks[index].copyWith(remindAt: at);
    _tasks[index] = next;
    return next;
  }

  @override
  Future<SortedTaskItem> clearReminder(String id) async {
    cleared.add(id);
    final index = _tasks.indexWhere((task) => task.id == id);
    final next = _tasks[index].copyWith(clearReminder: true);
    _tasks[index] = next;
    return next;
  }

  @override
  Future<void> remove(String id) async {
    _tasks.removeWhere((task) => task.id == id);
  }
}

Widget harness(TaskSorterApi api) {
  return ProviderScope(
    overrides: [taskSorterApiProvider.overrideWithValue(api)],
    child: const MaterialApp(home: TaskSorterScreen()),
  );
}

void bigSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('the list, then Sort, then one task at a time', (tester) async {
    bigSurface(tester);
    final api = _FakeTaskSorterApi(
      tasks: const [
        SortedTaskItem(id: 't1', text: 'Reply to the landlord'),
        SortedTaskItem(id: 't2', text: 'Book the dentist'),
      ],
    );

    await tester.pumpWidget(harness(api));
    await tester.pumpAndSettle();

    expect(find.text('Reply to the landlord'), findsOneWidget);
    expect(find.text('Book the dentist'), findsOneWidget);
    // The four boxes are not on the list stage at all: the client writes the
    // list first, in the owner's order.
    expect(find.byKey(const Key('quadrant_do_now')), findsNothing);

    await tester.tap(find.byKey(const Key('task_sort')));
    await tester.pumpAndSettle();

    // One card at a time, and the mini 2x2 with the owner's four names.
    expect(find.byKey(const Key('sort_task_card_t1')), findsOneWidget);
    expect(find.byKey(const Key('sort_task_card_t2')), findsNothing);
    expect(find.text('Do it now'), findsOneWidget);
    expect(find.text('Delegate / take help'), findsOneWidget);
    expect(find.text('Plan it'), findsOneWidget);
    expect(find.text('Skip it'), findsOneWidget);

    await tester.tap(find.byKey(const Key('quadrant_tap_do_now')));
    await tester.pumpAndSettle();

    expect(api.moves, [('t1', 'do_now')]);
    // The next task takes its place.
    expect(find.byKey(const Key('sort_task_card_t2')), findsOneWidget);
    expect(find.text('1 left to sort'), findsOneWidget);
  });

  testWidgets('a card can be dragged into a box', (tester) async {
    bigSurface(tester);
    final api = _FakeTaskSorterApi(
      tasks: const [SortedTaskItem(id: 't1', text: 'Reply to the landlord')],
    );

    await tester.pumpWidget(harness(api));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('task_sort')));
    await tester.pumpAndSettle();

    final card = find.byKey(const Key('sort_task_card_t1'));
    final target = find.byKey(const Key('quadrant_target_delegate'));
    final from = tester.getCenter(card);
    final to = tester.getCenter(target);

    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(api.moves, [('t1', 'delegate')]);
  });

  testWidgets('when the list is sorted, the boxes open and show what is in them', (tester) async {
    bigSurface(tester);
    final api = _FakeTaskSorterApi(
      tasks: const [
        SortedTaskItem(id: 't1', text: 'Reply to the landlord'),
        SortedTaskItem(id: 't2', text: 'Book the dentist'),
      ],
    );

    await tester.pumpWidget(harness(api));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('task_sort')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('quadrant_tap_do_now')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quadrant_tap_skip')));
    await tester.pumpAndSettle();

    // Done sorting: the four boxes, with how many tasks each holds.
    expect(find.text('Your boxes'), findsOneWidget);
    expect(find.byKey(const Key('quadrant_count_do_now')), findsOneWidget);
    expect(find.text('1 task'), findsNWidgets(2));

    await tester.tap(find.byKey(const Key('box_do_now')));
    await tester.pumpAndSettle();

    expect(find.text('Reply to the landlord'), findsOneWidget);
    expect(find.text('Book the dentist'), findsNothing);
    expect(find.byKey(const Key('task_remind_t1')), findsOneWidget);
  });

  testWidgets('a reminder can be set from a box and then removed', (tester) async {
    bigSurface(tester);
    final api = _FakeTaskSorterApi(
      tasks: const [
        SortedTaskItem(id: 't1', text: 'Reply to the landlord', quadrant: 'plan'),
      ],
    );

    await tester.pumpWidget(harness(api));
    await tester.pumpAndSettle();
    // Everything is already sorted, so the doors are "See my boxes" (and Sort
    // is correctly disabled — there is nothing left to sort).
    await tester.tap(find.byKey(const Key('task_open_boxes')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('box_plan')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task_remind_t1')));
    await tester.pumpAndSettle();

    // The platform pickers: keep the date the screen offered, then the time.
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(api.reminders.map((row) => row.$1), ['t1']);

    // The box reopens with the reminder shown on the task.
    await tester.tap(find.byKey(const Key('box_plan')));
    await tester.pumpAndSettle();
    expect(find.text('Reminder set'), findsOneWidget);
    expect(find.text('Change'), findsOneWidget);

    await tester.tap(find.byKey(const Key('task_clear_reminder_t1')));
    await tester.pumpAndSettle();

    expect(api.cleared, ['t1']);
    await tester.tap(find.byKey(const Key('box_plan')));
    await tester.pumpAndSettle();
    expect(find.text('Reminder set'), findsNothing);
    expect(find.text('Remind me'), findsOneWidget);
  });

  testWidgets('Sort is not offered until there is something to sort', (tester) async {
    bigSurface(tester);
    final api = _FakeTaskSorterApi();

    await tester.pumpWidget(harness(api));
    await tester.pumpAndSettle();

    final button = tester.widget<FilledButton>(find.byKey(const Key('task_sort')));
    expect(button.onPressed, isNull);
    expect(find.text('Nothing to sort yet.'), findsOneWidget);
  });

  testWidgets('a typed task is saved and appears in the list', (tester) async {
    bigSurface(tester);
    final api = _FakeTaskSorterApi();

    await tester.pumpWidget(harness(api));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('task_input')), 'Call the bank');
    await tester.pump();
    await tester.tap(find.byKey(const Key('task_add')));
    await tester.pumpAndSettle();

    expect(find.text('Call the bank'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.byKey(const Key('task_sort')));
    expect(button.onPressed, isNotNull);
  });
}
