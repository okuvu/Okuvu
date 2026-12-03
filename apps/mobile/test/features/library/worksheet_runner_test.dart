import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:okuvu/src/features/library/library_api.dart';
import 'package:okuvu/src/features/library/worksheet_draft_store.dart';
import 'package:okuvu/src/features/library/worksheet_runner_screen.dart';
import 'package:okuvu/src/features/library/worksheet_spec.dart';

/// The api, with only the one call these tests make answered for them.
class _HelpApi extends LibraryApi {
  _HelpApi(this.answer) : super(Dio());

  final String? answer;

  @override
  Future<String?> help(String toolId, String stepId) async => answer;
}

Map<String, Object?> body() => {
      'version': 1,
      'fields': [
        {'id': 'start', 'type': 'instruction', 'prompt': 'A moment from this week.'},
        {'id': 'facts', 'type': 'short_text', 'prompt': 'What happened?', 'required': true},
        {
          'id': 'can_act',
          'type': 'choice',
          'prompt': 'Anything you can do?',
          'required': true,
          'options': [
            {'value': 'yes', 'label': 'Yes'},
            {'value': 'no', 'label': 'Not right now'},
          ],
        },
        {
          'id': 'step',
          'type': 'short_text',
          'prompt': 'One small step?',
          'visibleWhen': {'field': 'can_act', 'in': ['yes']},
        },
        {
          'id': 'park',
          'type': 'datetime',
          'prompt': 'When will you come back to it?',
          'withDate': true,
          'withTime': true,
          'visibleWhen': {'field': 'can_act', 'in': ['no']},
        },
      ],
      'closing': {
        'text': 'Done.',
        'buttons': [
          {'label': 'Done', 'action': 'done'},
        ],
      },
    };

/// `body()` with the approved explanation the catalogue carries for step 2:
/// the same sentence the api serves as its fallback, so the box has something
/// to say whether or not the model answers.
Map<String, Object?> bodyWithHelper() {
  final map = Map<String, Object?>.from(body());
  final fields = <Object?>[];
  for (final raw in map['fields'] as List) {
    final field = Map<String, Object?>.from(raw as Map);
    if (field['id'] == 'facts') {
      field['helper'] = 'Things that actually happened, not guesses.';
      field['example'] = 'The 9am standup ran long.';
    }
    fields.add(field);
  }
  map['fields'] = fields;
  return map;
}

Widget harness({
  required WorksheetContent content,
  WorksheetDraftStore? store,
  String userId = 'u1',
  String toolId = 'ws_test',
  int? feelingBefore,
  bool isAssigned = false,
  String? personalNote,
  LibraryApi? api,
  Future<void> Function(WorksheetAnswers, WorksheetOutcome)? onFinished,
}) {
  return ProviderScope(
    overrides: [
      if (api != null) libraryApiProvider.overrideWithValue(api),
    ],
    child: MaterialApp(
      home: WorksheetRunnerScreen(
        toolId: toolId,
        userId: userId,
        content: content,
        draftStore: store ?? WorksheetDraftStore(),
        feelingBefore: feelingBefore,
        isAssigned: isAssigned,
        personalNote: personalNote,
        onFinished: onFinished,
      ),
    ),
  );
}

/// The last piece answered: straight to the wrap-up screen (This helped, and
/// for an assigned worksheet did-you-do-it), then Finish.
///
/// There is no after-rating screen in between any more — the before/after
/// sliders were removed on the owner's instruction of 3 Dec 2026.
Future<void> walkToClosing(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('worksheet_finish')));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('shows one piece per screen and gates Next on a required answer', (tester) async {
    final content = parseWorksheetContent(body());
    await tester.pumpWidget(harness(content: content));
    await tester.pumpAndSettle();

    // The first screen is a piece: the optional opening rating that used to sit
    // here was removed on 3 Dec 2026.
    expect(find.text("How strong is what you're feeling right now?"), findsNothing);

    // Only the pieces that apply yet: both branches are still hidden.
    expect(find.text('A moment from this week.'), findsOneWidget);
    expect(find.text('1 of 3'), findsOneWidget);

    // An instruction is not a question, so it never blocks.
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(find.text('What happened?'), findsOneWidget);
    final next = find.widgetWithText(FilledButton, 'Next');
    expect(tester.widget<FilledButton>(next).onPressed, isNull);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('What happened?'), findsOneWidget, reason: 'a required piece must hold the step');

    await tester.enterText(find.byKey(const ValueKey('worksheet_field_facts')), 'A thing happened');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(next).onPressed, isNotNull);

    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('Anything you can do?'), findsOneWidget);

    // This is the last piece that applies, so the button reads Finish — and it
    // stays shut because the choice is required and unanswered.
    final finish = find.widgetWithText(FilledButton, 'Finish');
    expect(finish, findsOneWidget);
    expect(tester.widget<FilledButton>(finish).onPressed, isNull);
    await tester.tap(finish, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Anything you can do?'), findsOneWidget);
  });

  testWidgets('follows the branch the answer picks', (tester) async {
    final content = parseWorksheetContent(body());
    await tester.pumpWidget(harness(content: content));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('worksheet_field_facts')), 'A thing happened');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(find.text('One small step?'), findsOneWidget);
    expect(find.text('When will you come back to it?'), findsNothing);
  });

  testWidgets('restores a draft saved before the app was closed', (tester) async {
    final content = parseWorksheetContent(body());
    final store = WorksheetDraftStore();
    await store.save(
      'u1',
      'ws_test',
      WorksheetDraft(
        answers: {'facts': 'Written before closing', 'can_act': 'no'},
        stepIndex: 4,
        updatedAt: DateTime.now(),
      ),
    );

    await tester.pumpWidget(harness(content: content, store: store));
    await tester.pumpAndSettle();

    // A draft means the client already started, so they land on the piece they
    // left, not on an opening screen.
    expect(find.byKey(const Key('worksheet_feeling_before')), findsNothing);

    // The "no" branch is the step the client left on, and the "yes" branch is
    // not in the step list at all, so the set is four pieces, not five.
    expect(find.text('When will you come back to it?'), findsOneWidget);
    expect(find.text('4 of 4'), findsOneWidget);
  });

  testWidgets('keeps what was typed when the screen is rebuilt', (tester) async {
    final content = parseWorksheetContent(body());
    final store = WorksheetDraftStore();
    await tester.pumpWidget(harness(content: content, store: store));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('worksheet_field_facts')), 'Typed once');
    await tester.pumpAndSettle();

    // A rebuild (here: a hot-reload-shaped one) must not lose the text.
    await tester.pump();
    final field = tester.widget<TextField>(find.byKey(const ValueKey('worksheet_field_facts')));
    expect(field.controller?.text, 'Typed once');

    final draft = await store.load('u1', 'ws_test');
    expect(draft?.answers['facts'], 'Typed once');
  });

  testWidgets('ends on the closing line and its buttons', (tester) async {
    final content = parseWorksheetContent({
      'version': 1,
      'fields': [
        {'id': 'only', 'type': 'short_text', 'prompt': 'One thing?'},
      ],
      'closing': {
        'text': 'Kept safe.',
        'buttons': [
          {'label': 'Done', 'action': 'done'},
          {'label': 'Open my Treasure Box', 'action': 'treasure_box'},
        ],
      },
    });

    await tester.pumpWidget(harness(content: content));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();
    // "Finish" on the last piece goes straight to the wrap-up screen: the
    // after-rating question that used to sit here was removed on 3 Dec 2026.
    expect(find.byKey(const Key('worksheet_feeling_after')), findsNothing);
    expect(find.byKey(const Key('worksheet_finish')), findsOneWidget);
    await walkToClosing(tester);

    expect(find.text('Kept safe.'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Open my Treasure Box'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Done'), findsOneWidget);
  });

  // ─── Step 5 — the optional ratings, the barrier question, "This helped" ───

  testWidgets('no rating is asked for, and none is invented', (tester) async {
    final content = parseWorksheetContent({
      'version': 1,
      'fields': [
        {'id': 'only', 'type': 'short_text', 'prompt': 'One thing?'},
      ],
    });

    WorksheetOutcome? outcome;
    await tester.pumpWidget(harness(
      content: content,
      onFinished: (answers, result) async => outcome = result,
    ));
    await tester.pumpAndSettle();

    // The worksheet opens on its first piece: no "Before you start" screen.
    expect(find.byKey(const Key('worksheet_feeling_before')), findsNothing);
    expect(find.text('One thing?'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('worksheet_field_only')), 'Something');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();

    // And no "How are you feeling now?" between the last piece and the wrap-up.
    expect(find.byKey(const Key('worksheet_feeling_after')), findsNothing);
    expect(find.text('How are you feeling now?'), findsNothing);

    await tester.tap(find.byKey(const Key('worksheet_finish')));
    await tester.pumpAndSettle();

    // Nothing was asked, so nothing is stored: a number nobody gave must not
    // be filled in on the client's behalf.
    expect(outcome, isNotNull);
    expect(outcome!.feelingBefore, isNull);
    expect(outcome!.feelingAfter, isNull);
  });

  testWidgets('a gate answer is never asked for twice', (tester) async {
    final content = parseWorksheetContent({
      'version': 1,
      'fields': [
        {'id': 'only', 'type': 'short_text', 'prompt': 'One thing?'},
      ],
    });

    WorksheetOutcome? outcome;
    await tester.pumpWidget(harness(
      content: content,
      feelingBefore: 3,
      onFinished: (answers, result) async => outcome = result,
    ));
    await tester.pumpAndSettle();

    // Straight into the pieces, and the demanding-worksheet gate's answer is
    // still the "before" — it is carried through, not asked again.
    expect(find.byKey(const Key('worksheet_feeling_before')), findsNothing);
    expect(find.text('One thing?'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('worksheet_field_only')), 'Something');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();
    await walkToClosing(tester);

    expect(outcome!.feelingBefore, 3);
  });

  testWidgets('an assigned worksheet asks what got in the way only when it was not done',
      (tester) async {
    final content = parseWorksheetContent({
      'version': 1,
      'fields': [
        {'id': 'only', 'type': 'short_text', 'prompt': 'One thing?'},
      ],
    });

    WorksheetOutcome? outcome;
    await tester.pumpWidget(harness(
      content: content,
      isAssigned: true,
      onFinished: (answers, result) async => outcome = result,
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('worksheet_field_only')), 'Something');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();

    expect(find.text('Did you do it?'), findsOneWidget);
    expect(find.text('What got in the way?'), findsNothing);

    await tester.tap(find.byKey(const Key('worksheet_did_it_no')));
    await tester.pumpAndSettle();
    expect(find.text('What got in the way?'), findsOneWidget);
    expect(
      find.text('No judgement. This helps you and your therapist plan better.'),
      findsOneWidget,
    );

    await tester.enterText(find.byKey(const Key('worksheet_barriers')), 'Ran out of time');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('worksheet_finish')));
    await tester.pumpAndSettle();

    expect(outcome!.didIt, isFalse);
    expect(outcome!.barriers, 'Ran out of time');
  });

  testWidgets('an open worksheet never asks what got in the way', (tester) async {
    final content = parseWorksheetContent({
      'version': 1,
      'fields': [
        {'id': 'only', 'type': 'short_text', 'prompt': 'One thing?'},
      ],
    });

    await tester.pumpWidget(harness(content: content));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('worksheet_field_only')), 'Something');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();

    expect(find.text('Did you do it?'), findsNothing);
    expect(find.text('What got in the way?'), findsNothing);
  });

  testWidgets('"This helped" is one tap and travels with the answers', (tester) async {
    final content = parseWorksheetContent({
      'version': 1,
      'fields': [
        {'id': 'only', 'type': 'short_text', 'prompt': 'One thing?'},
      ],
    });

    WorksheetOutcome? outcome;
    await tester.pumpWidget(harness(
      content: content,
      onFinished: (answers, result) async => outcome = result,
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('worksheet_field_only')), 'Something');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('worksheet_this_helped')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('worksheet_finish')));
    await tester.pumpAndSettle();

    expect(outcome!.helped, isTrue);
  });
  // Step 8 — the therapist's personal line. It belongs under the one piece the
  // worksheet marks `therapistNote`, and nowhere else: a line pinned to the top
  // of every screen would read as the worksheet talking, not the therapist.
  testWidgets('shows the personal line under the piece marked for it, and only there',
      (tester) async {
    final content = parseWorksheetContent({
      'version': 1,
      'fields': [
        {'id': 'start', 'type': 'instruction', 'prompt': 'A moment from this week.'},
        {
          'id': 'facts',
          'type': 'short_text',
          'prompt': 'What happened?',
          'therapistNote': true,
        },
        {'id': 'later', 'type': 'short_text', 'prompt': 'And then?'},
      ],
    });

    await tester.pumpWidget(harness(
      content: content,
      isAssigned: true,
      personalNote: 'for when the 9am standup starts',
    ));
    await tester.pumpAndSettle();

    // The instruction piece does not carry it.
    expect(find.text('Your therapist’s note'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    expect(find.text('Your therapist’s note'), findsOneWidget);
    expect(find.text('for when the 9am standup starts'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('worksheet_field_facts')), 'The standup');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    // And it does not follow the client to the next piece.
    expect(find.text('for when the 9am standup starts'), findsNothing);
  });

  // ─── The help box (28 Nov 2026) ──────────────────────────────────────────
  //
  // It used to wait for the api and return silently on a null reply — and the
  // api withholds the model entirely while a client's safety state is S3 or S4,
  // so on a bad week *every* step's button was dead. The box now opens at once
  // with the step's own approved line, and the reviewed explanation is added
  // underneath it when it arrives. A step the catalogue has no words for has no
  // button, because there would be nothing to put in the box. The owner's rule
  // still holds: never "help isn't available right now".
  testWidgets('opens the box with the approved line even when the api says nothing', (tester) async {
    final content = parseWorksheetContent(bodyWithHelper());
    await tester.pumpWidget(harness(content: content, api: _HelpApi(null)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('worksheetHelpButton')));
    await tester.pumpAndSettle();

    // The box is open, and it says something true even with no model.
    expect(find.byKey(const Key('worksheet_help_sheet')), findsOneWidget);
    expect(find.text('Things that actually happened, not guesses.'), findsWidgets);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.textContaining("isn't available"), findsNothing);
    expect(find.textContaining('not available'), findsNothing);
  });

  testWidgets('adds the reviewed explanation under the approved line', (tester) async {
    final content = parseWorksheetContent(bodyWithHelper());
    await tester.pumpWidget(
      harness(
        content: content,
        api: _HelpApi('A fact is something that happened; a guess is what you think it means.'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('worksheetHelpButton')));
    await tester.pumpAndSettle();

    expect(
      find.text('A fact is something that happened; a guess is what you think it means.'),
      findsOneWidget,
    );
    // The approved lines stay: the model's paragraph is an addition, not a
    // replacement for copy the clinical lead signed off.
    expect(find.byKey(const Key('worksheet_help_sheet')), findsOneWidget);
    expect(find.text('Things that actually happened, not guesses.'), findsWidgets);
    expect(find.textContaining('available'), findsNothing);
  });

  testWidgets('draws no help button where the catalogue has no words for the step',
      (tester) async {
    final content = parseWorksheetContent(body());
    await tester.pumpWidget(harness(content: content, api: _HelpApi('unused')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pumpAndSettle();

    // 'facts' carries no helper and no example, so a tap could not have opened
    // anything: the button is not drawn rather than drawn and dead.
    expect(find.text('What happened?'), findsOneWidget);
    expect(find.byKey(const Key('worksheetHelpButton')), findsNothing);
  });

  // ─── A save that fails says so, and never shows the closing screen ───

  /// The shortest worksheet that can reach the Finish button.
  WorksheetContent singlePiece() => parseWorksheetContent({
        'version': 1,
        'fields': [
          {'id': 'only', 'type': 'short_text', 'prompt': 'One thing?'},
        ],
        'closing': {
          'text': 'Kept safe.',
          'buttons': [
            {'label': 'Done', 'action': 'done'},
          ],
        },
      });

  testWidgets('a save that fails keeps the answers on screen and says so', (tester) async {
    var calls = 0;
    await tester.pumpWidget(harness(
      content: singlePiece(),
      onFinished: (answers, result) async {
        calls += 1;
        throw Exception('offline');
      },
    ));
    await tester.pumpAndSettle();
    // Finish on the last piece asks the after-rating question; walkToClosing
    // skips that and taps Finish on the wrap-up screen.
    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();
    await walkToClosing(tester);

    expect(calls, 1);
    expect(find.byKey(const Key('worksheet_save_failed')), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    // The bug this guards: the closing line is a confirmation of a save that
    // never happened. The client must still be standing on their answers.
    expect(find.text('Kept safe.'), findsNothing);
    expect(find.text('Almost done'), findsOneWidget);
  });

  testWidgets('tapping Try again after a failure finishes the worksheet', (tester) async {
    var calls = 0;
    await tester.pumpWidget(harness(
      content: singlePiece(),
      onFinished: (answers, result) async {
        calls += 1;
        if (calls == 1) throw Exception('offline');
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();
    await walkToClosing(tester);

    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(calls, 2);
    expect(find.byKey(const Key('worksheet_save_failed')), findsNothing);
    expect(find.text('Kept safe.'), findsOneWidget);
  });

  testWidgets('a second tap while the save is in flight does not post twice', (tester) async {
    final gate = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(harness(
      content: singlePiece(),
      onFinished: (answers, result) async {
        calls += 1;
        await gate.future;
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('worksheet_finish')));
    await tester.pump();
    // In flight: the button is disabled and spinning, so a second tap lands on
    // a dead control instead of a second write.
    await tester.tap(find.byKey(const Key('worksheet_finish')), warnIfMissed: false);
    await tester.pump();
    expect(calls, 1);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Kept safe.'), findsOneWidget);
  });

  testWidgets('a choice column labels one row and stores only the option tapped', (tester) async {
    final listed = {
      'version': 1,
      'fields': [
        {
          'id': 'tasks',
          'type': 'row_list',
          'prompt': 'Add the things you are carrying.',
          'columns': [
            {'id': 'what', 'label': 'What', 'type': 'text'},
            {
              'id': 'box',
              'label': 'Which box',
              'type': 'choice',
              'options': [
                {'value': 'urgent_important', 'label': 'Urgent and important'},
                {'value': 'neither', 'label': 'Neither'},
              ],
            },
          ],
        },
      ],
      'closing': {
        'text': 'Done.',
        'buttons': [
          {'label': 'Done', 'action': 'done'},
        ],
      },
    };
    final content = parseWorksheetContent(listed);
    WorksheetAnswers? sent;
    await tester.pumpWidget(harness(
      content: content,
      onFinished: (answers, result) async => sent = answers,
    ));
    await tester.pumpAndSettle();

    // The list starts empty: the client adds a row, then fills and labels it.
    await tester.tap(find.widgetWithText(OutlinedButton, 'Add a row'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Finish the report');
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Neither'));
    await tester.pump();

    await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
    await tester.pumpAndSettle();
    await walkToClosing(tester);

    expect(sent, isNotNull);
    final rows = sent!['tasks'];
    expect(rows, isA<List<dynamic>>());
    expect((rows as List).single, {'what': 'Finish the report', 'box': 'neither'});
  });
}
