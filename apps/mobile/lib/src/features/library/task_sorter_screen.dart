import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/providers.dart';
import '../../theme/app_colors.dart';
import '../../widgets/okuvu_app_bar_title.dart';
import 'library_error_message.dart';
import 'task_sorter_api.dart';

/// The task sorter.
///
/// Three stages on one page, in the order the owner described them: write the
/// list, drag each task into one of the four boxes, then open a box to see what
/// is in it and set a reminder for anything that needs one.
///
/// The four box names are the owner's. Everything else on this screen is a
/// control label; there is no clinical wording here, and nothing is scored —
/// the boxes are a place to put a task, not a measure of the person.
///
/// A task is server state (`/tasks`), not a form mailed in at the end: the list
/// survives closing the app, and a reminder is a real row the api's sweep fires
/// rather than a promise the screen makes.
class TaskSorterScreen extends ConsumerStatefulWidget {
  const TaskSorterScreen({super.key});

  @override
  ConsumerState<TaskSorterScreen> createState() => _TaskSorterScreenState();
}

enum _Stage { list, sort, boxes }

/// The quadrants as a grid: important+urgent, important+not urgent, and so on.
/// Row 1 is important, row 2 is not; column 1 is urgent, column 2 is not.
const _quadrants = <List<String>>[
  ['do_now', 'delegate'],
  ['plan', 'skip'],
];

/// The one switch that lets the therapist read this feature.
///
/// The words are the approved sharing copy (9 Nov 2026) applied to a whole
/// feature instead of one row: "Share with my therapist" is the label the app
/// already uses, and the sentence says exactly what becomes visible and that
/// it can be undone. Nothing here is a new promise.
const String taskShareTitle = 'Share with my therapist';
const String taskShareSubtitle =
    'Lets your therapist see your four boxes and the tasks in them. You can stop sharing anytime.';

/// One colour per box, all from the brand kit: honey for the thing that cannot
/// wait, sage for what someone else can carry, orchid for what is being held
/// for later, and a muted neutral for what is being let go. The colour is the
/// box's, and a task carries its box's colour once it is in one — so the list
/// and the grid read as the same object.
class _BoxPalette {
  const _BoxPalette({required this.tint, required this.accent});

  /// The card's fill.
  final Color tint;

  /// The border and the small bar that marks the box.
  final Color accent;
}

const Map<String, _BoxPalette> _boxPalettes = {
  'do_now': _BoxPalette(tint: AppColors.honeyTint, accent: AppColors.honeyDeep),
  'delegate': _BoxPalette(tint: AppColors.sageTint, accent: AppColors.sageDeep),
  'plan': _BoxPalette(tint: AppColors.lavenderWash, accent: AppColors.indigoViolet),
  'skip': _BoxPalette(tint: Color(0xFFF1EFF6), accent: AppColors.inkSoft),
};

_BoxPalette _paletteFor(String? quadrant) =>
    _boxPalettes[quadrant] ??
    const _BoxPalette(tint: AppColors.oatElevated, accent: AppColors.lavenderTint);

String quadrantLabel(String quadrant) {
  switch (quadrant) {
    case 'do_now':
      return 'Do it now';
    case 'delegate':
      return 'Delegate / take help';
    case 'plan':
      return 'Plan it';
    case 'skip':
      return 'Skip it';
    default:
      return quadrant;
  }
}

class _TaskSorterScreenState extends ConsumerState<TaskSorterScreen> {
  final _controller = TextEditingController();

  bool _loading = true;
  bool _adding = false;
  bool _busy = false;
  bool _sharing = false;
  bool _shareBusy = false;
  String? _loadError;
  List<SortedTaskItem> _tasks = const [];
  _Stage _stage = _Stage.list;
  String? _openQuadrant;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<SortedTaskItem> get _unsorted =>
      _tasks.where((task) => task.quadrant == null).toList(growable: false);

  List<SortedTaskItem> _inBox(String quadrant) =>
      _tasks.where((task) => task.quadrant == quadrant).toList(growable: false);

  Future<void> _load() async {
    try {
      final snapshot = await ref.read(taskSorterApiProvider).load();
      if (!mounted) return;
      setState(() {
        _tasks = snapshot.tasks;
        _sharing = snapshot.shared;
        _loading = false;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = serverErrorMessage(error);
      });
    }
  }

  /// The sharing switch. Shown as moved the moment it is tapped, and put back
  /// with the reason beside it when the server refuses — a switch that keeps
  /// the new position after a failed save is a privacy claim the app cannot
  /// keep, and the next launch would quietly disagree with it.
  Future<void> _setShared(bool next) async {
    if (_shareBusy) return;
    final previous = _sharing;
    setState(() {
      _shareBusy = true;
      _sharing = next;
    });
    try {
      final stored = await ref.read(taskSorterApiProvider).setShared(next);
      if (!mounted) return;
      setState(() {
        _sharing = stored;
        _shareBusy = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            stored
                ? 'Sharing on. Your therapist can see your boxes.'
                : 'Sharing off. Your therapist can no longer see your boxes.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sharing = previous;
        _shareBusy = false;
      });
      final message = serverErrorMessage(error);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            message ??
                (next
                    ? "Couldn't turn sharing on. Please try again."
                    : "Couldn't turn sharing off. Please try again."),
          ),
        ),
      );
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    // The api's own sentence when it sent one; null means there was no sentence
    // to show, and this screen does not invent one. A task that did not move
    // stays where it was, which is the visible half of the failure.
    final message = serverErrorMessage(error);
    if (message == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _addTask() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _adding) return;

    setState(() => _adding = true);
    try {
      final result = await ref.read(taskSorterApiProvider).add(text);
      if (!mounted) return;
      setState(() {
        _tasks = [..._tasks, result.task];
        _controller.clear();
        _adding = false;
      });
      if (result.showHelp) {
        ref.read(crisisOverlayProvider.notifier).show();
      } else if (result.helpOffer) {
        // The check could not run. A gentle offer, never the crisis card and
        // never silence — the same second field the journal surfaces.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Help is here if you need it.')),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _adding = false);
      _showError(error);
    }
  }

  Future<void> _assign(SortedTaskItem task, String quadrant) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final saved = await ref.read(taskSorterApiProvider).move(task.id, quadrant);
      if (!mounted) return;
      setState(() {
        _tasks = _tasks.map((row) => row.id == saved.id ? saved : row).toList();
        _busy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showError(error);
    }
  }

  /// Deleting a task, with one question first.
  ///
  /// The owner asked for a way to delete a task; the question is there because
  /// a delete cannot be undone and the same gesture on a list of one's own
  /// worries is easy to mis-tap. Both halves — the list stage and a box — go
  /// through this one path, so the wording cannot drift.
  Future<void> _deleteTask(SortedTaskItem task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this task?'),
        content: Text(task.text),
        actions: [
          TextButton(
            key: const Key('task_delete_cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('task_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await ref.read(taskSorterApiProvider).remove(task.id);
      if (!mounted) return;
      setState(() => _tasks = _tasks.where((row) => row.id != task.id).toList());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Task deleted.')),
      );
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    }
  }

  Future<void> _setReminder(SortedTaskItem task) async {
    final now = DateTime.now();
    final initialDate = task.remindAt?.toLocal() ??
        DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 1),
    );
    if (date == null || !mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: task.remindAt == null
          ? const TimeOfDay(hour: 9, minute: 0)
          : TimeOfDay.fromDateTime(task.remindAt!.toLocal()),
    );
    if (time == null || !mounted) return;

    final at = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    try {
      final saved = await ref.read(taskSorterApiProvider).setReminder(task.id, at);
      if (!mounted) return;
      setState(() {
        _tasks = _tasks.map((row) => row.id == saved.id ? saved : row).toList();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reminder set.')),
      );
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _clearReminder(SortedTaskItem task) async {
    try {
      final saved = await ref.read(taskSorterApiProvider).clearReminder(task.id);
      if (!mounted) return;
      setState(() {
        _tasks = _tasks.map((row) => row.id == saved.id ? saved : row).toList();
      });
    } catch (error) {
      _showError(error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/library');
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: const Key('task_sorter_back'),
            icon: const Icon(LucideIcons.arrowLeft),
            onPressed: () => context.go('/library'),
          ),
          title: const OkuvuAppBarTitle('Task sorter'),
        ),
        body: _body(),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.cloudOff, size: 32),
              const SizedBox(height: 12),
              Text(_loadError!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('task_sorter_retry'),
                onPressed: () {
                  setState(() => _loading = true);
                  _load();
                },
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }

    switch (_stage) {
      case _Stage.list:
        return _listStage();
      case _Stage.sort:
        return _sortStage();
      case _Stage.boxes:
        return _boxesStage();
    }
  }

  // ─── Stage 1: write the list ─────────────────────────────────────────────

  Widget _listStage() {
    final unsorted = _unsorted;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        const Text(
          'Your tasks',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: AppColors.charcoalInk,
          ),
        ),
        const SizedBox(height: 4),
        SwitchListTile(
          key: const Key('task_share_switch'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _sharing,
          onChanged: _shareBusy ? null : (value) => _setShared(value),
          title: const Text(
            taskShareTitle,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.charcoalInk,
            ),
          ),
          subtitle: Text(
            taskShareSubtitle,
            style: TextStyle(
              fontSize: 12,
              height: 1.3,
              color: AppColors.charcoalInk.withValues(alpha: 0.6),
            ),
          ),
        ),
        const Divider(color: AppColors.hairline, height: 20),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                key: const Key('task_input'),
                controller: _controller,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 500,
                decoration: const InputDecoration(
                  hintText: 'Add a task',
                  counterText: '',
                ),
                onSubmitted: (_) => _addTask(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              key: const Key('task_add'),
              onPressed: _adding ? null : _addTask,
              icon: const Icon(LucideIcons.plus),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (unsorted.isEmpty)
          Text(
            'Nothing to sort yet.',
            style: TextStyle(
              fontSize: 14,
              color: AppColors.charcoalInk.withValues(alpha: 0.55),
            ),
          )
        else
          for (final task in unsorted) _taskRow(task, trailing: [
            IconButton(
              key: Key('task_delete_${task.id}'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(LucideIcons.x, size: 18),
              onPressed: () => _deleteTask(task),
            ),
          ]),
        if (_inBoxAny()) ...[
          const SizedBox(height: 20),
          Text(
            'Sorted already',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.charcoalInk.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: 8),
          for (final task in _tasks.where((row) => row.quadrant != null))
            _taskRow(task, subtitle: quadrantLabel(task.quadrant!), trailing: [
              IconButton(
                key: Key('task_delete_${task.id}'),
                visualDensity: VisualDensity.compact,
                tooltip: 'Delete',
                icon: const Icon(LucideIcons.trash2, size: 18),
                onPressed: () => _deleteTask(task),
              ),
            ]),
        ],
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('task_sort'),
            onPressed: unsorted.isEmpty
                ? null
                : () => setState(() => _stage = _Stage.sort),
            child: const Text('Sort'),
          ),
        ),
        // A client who sorted everything last time needs a way back into the
        // boxes without re-sorting; without this the only door is a Sort button
        // that has nothing left to sort.
        if (_inBoxAny()) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              key: const Key('task_open_boxes'),
              onPressed: () => setState(() => _stage = _Stage.boxes),
              child: const Text('See my boxes'),
            ),
          ),
        ],
      ],
    );
  }

  bool _inBoxAny() => _tasks.any((task) => task.quadrant != null);

  // ─── Stage 2: drag each task into a box ──────────────────────────────────

  Widget _sortStage() {
    final unsorted = _unsorted;
    if (unsorted.isEmpty) {
      // Sorting done. The boxes take over without a tap: the client asked to be
      // able to open them next, not to press another button first.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _stage == _Stage.sort) {
          setState(() => _stage = _Stage.boxes);
        }
      });
      return const SizedBox.shrink();
    }

    final current = unsorted.first;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        Text(
          'Drag the task into a box',
          style: TextStyle(
            fontSize: 14,
            color: AppColors.charcoalInk.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 12),
        _boxGrid(compact: true, onAssign: (quadrant) => _assign(current, quadrant)),
        const SizedBox(height: 20),
        Draggable<String>(
          data: current.id,
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(width: 300, child: _taskCard(current, dragging: true)),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: _taskCard(current)),
          child: _taskCard(current, draggable: true),
        ),
        const SizedBox(height: 16),
        Text(
          '${unsorted.length} left to sort',
          key: const Key('task_sort_remaining'),
          style: TextStyle(
            fontSize: 13,
            color: AppColors.charcoalInk.withValues(alpha: 0.55),
          ),
        ),
      ],
    );
  }

  // ─── Stage 3: open a box, and set a reminder ─────────────────────────────

  Widget _boxesStage() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        const Text(
          'Your boxes',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: AppColors.charcoalInk,
          ),
        ),
        const SizedBox(height: 12),
        _boxGrid(compact: false),
        if (_unsorted.isNotEmpty) ...[
          const SizedBox(height: 20),
          OutlinedButton(
            key: const Key('task_back_to_sort'),
            onPressed: () => setState(() => _stage = _Stage.sort),
            child: Text('Sort ${_unsorted.length} more'),
          ),
        ],
      ],
    );
  }

  // ─── Shared pieces ───────────────────────────────────────────────────────

  /// The 2x2. In the sort stage each box is a drop target (and tappable, so a
  /// drag is not the only way in); in the boxes stage each box opens its list.
  Widget _boxGrid({required bool compact, void Function(String quadrant)? onAssign}) {
    return Column(
      children: [
        for (final row in _quadrants)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final quadrant in row)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: _box(
                        quadrant: quadrant,
                        compact: compact,
                        onAssign: onAssign,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _box({
    required String quadrant,
    required bool compact,
    void Function(String quadrant)? onAssign,
  }) {
    final count = _inBox(quadrant).length;
    final label = quadrantLabel(quadrant);
    final palette = _paletteFor(quadrant);

    Widget content = Container(
      key: Key('quadrant_$quadrant'),
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: compact ? 14 : 18),
      decoration: BoxDecoration(
        color: palette.tint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: palette.accent,
            ),
          ),
          if (!compact) ...[
            const SizedBox(height: 6),
            Text(
              count == 1 ? '1 task' : '$count tasks',
              key: Key('quadrant_count_$quadrant'),
              style: TextStyle(
                fontSize: 12,
                color: AppColors.charcoalInk.withValues(alpha: 0.55),
              ),
            ),
          ],
        ],
      ),
    );

    if (onAssign != null) {
      // Captured before the reassignment below: a closure that read `content`
      // after it is replaced would build the DragTarget inside itself, one
      // level deeper on every frame, and take the app down with a stack
      // overflow the first time the sort stage drew.
      final boxContent = content;
      content = DragTarget<String>(
        key: Key('quadrant_target_$quadrant'),
        onAcceptWithDetails: (details) => onAssign(quadrant),
        builder: (context, candidate, rejected) {
          final hovering = candidate.isNotEmpty;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: hovering ? palette.accent : Colors.transparent,
                width: 2,
              ),
            ),
            child: boxContent,
          );
        },
      );
      return GestureDetector(
        key: Key('quadrant_tap_$quadrant'),
        onTap: () => onAssign(quadrant),
        child: content,
      );
    }

    // Boxes stage: the whole box opens its list.
    return InkWell(
      key: Key('box_$quadrant'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => _openBox(quadrant),
      child: content,
    );
  }

  void _openBox(String quadrant) {
    setState(() => _openQuadrant = quadrant);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.oatElevated,
      builder: (sheetContext) => _BoxSheet(
        quadrant: quadrant,
        tasks: _inBox(quadrant),
        onRemind: (task) async {
          Navigator.of(sheetContext).pop();
          await _setReminder(task);
        },
        onClearReminder: (task) async {
          Navigator.of(sheetContext).pop();
          await _clearReminder(task);
        },
        onMoveBack: (task) async {
          Navigator.of(sheetContext).pop();
          await ref.read(taskSorterApiProvider).move(task.id, null);
          if (!mounted) return;
          await _load();
        },
        onDelete: (task) async {
          // The sheet closes first: the delete asks its own question, and a
          // dialog stacked on a bottom sheet leaves the sheet behind it after
          // the row is gone.
          Navigator.of(sheetContext).pop();
          await _deleteTask(task);
        },
      ),
    ).whenComplete(() {
      if (mounted && _openQuadrant == quadrant) {
        setState(() => _openQuadrant = null);
      }
    });
  }

  Widget _taskCard(SortedTaskItem task, {bool draggable = false, bool dragging = false}) {
    return Container(
      key: Key('sort_task_card_${task.id}'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.oatElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.lavenderTint),
        boxShadow: dragging
            ? const [BoxShadow(color: Color(0x22000000), blurRadius: 10, offset: Offset(0, 4))]
            : null,
      ),
      child: Row(
        children: [
          if (draggable) ...[
            Icon(
              LucideIcons.gripVertical,
              size: 18,
              color: AppColors.charcoalInk.withValues(alpha: 0.4),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              task.text,
              style: const TextStyle(
                fontSize: 15,
                height: 1.35,
                color: AppColors.charcoalInk,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _taskRow(
    SortedTaskItem task, {
    String? subtitle,
    List<Widget> trailing = const [],
  }) {
    final palette = _paletteFor(task.quadrant);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: palette.tint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.text,
                  style: const TextStyle(fontSize: 14, color: AppColors.charcoalInk),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.charcoalInk.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ],
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// The tasks in one box, with the reminder control on each of them.
class _BoxSheet extends StatelessWidget {
  const _BoxSheet({
    required this.quadrant,
    required this.tasks,
    required this.onRemind,
    required this.onClearReminder,
    required this.onMoveBack,
    required this.onDelete,
  });

  final String quadrant;
  final List<SortedTaskItem> tasks;
  final Future<void> Function(SortedTaskItem task) onRemind;
  final Future<void> Function(SortedTaskItem task) onClearReminder;
  final Future<void> Function(SortedTaskItem task) onMoveBack;
  final Future<void> Function(SortedTaskItem task) onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = _paletteFor(quadrant);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              quadrantLabel(quadrant),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: palette.accent,
              ),
            ),
            const SizedBox(height: 12),
            if (tasks.isEmpty)
              Text(
                'Nothing here yet.',
                style: TextStyle(
                  fontSize: 14,
                  color: AppColors.charcoalInk.withValues(alpha: 0.55),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final task in tasks)
                      Container(
                        key: Key('box_task_${task.id}'),
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: palette.tint,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              task.text,
                              style: const TextStyle(fontSize: 14, color: AppColors.charcoalInk),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (task.remindAt != null)
                                  Text(
                                    task.reminded
                                        ? 'Reminder sent'
                                        : 'Reminder set',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.charcoalInk.withValues(alpha: 0.6),
                                    ),
                                  ),
                                TextButton.icon(
                                  key: Key('task_remind_${task.id}'),
                                  onPressed: () => onRemind(task),
                                  icon: const Icon(LucideIcons.bell, size: 16),
                                  label: Text(task.remindAt == null ? 'Remind me' : 'Change'),
                                ),
                                if (task.remindAt != null)
                                  TextButton(
                                    key: Key('task_clear_reminder_${task.id}'),
                                    onPressed: () => onClearReminder(task),
                                    child: const Text('Remove'),
                                  ),
                                TextButton(
                                  key: Key('task_unsort_${task.id}'),
                                  onPressed: () => onMoveBack(task),
                                  child: const Text('Move back'),
                                ),
                                TextButton.icon(
                                  key: Key('task_sheet_delete_${task.id}'),
                                  onPressed: () => onDelete(task),
                                  style: TextButton.styleFrom(foregroundColor: AppColors.crisis),
                                  icon: const Icon(LucideIcons.trash2, size: 16),
                                  label: const Text('Delete'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
