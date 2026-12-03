# Step 1 — the Task sorter (Library tool)

Status: **built, tested, not merged, not built into an APK.** Branch `feat/task-sorter`
off `develop` (`f1f2dc5`), worktree `/opt/data/okuvu/wt/task-sorter`.

## What it is, in the owner's words

A Library card called **Task sorter**. Opening it:

1. The client writes a list of tasks.
2. Presses **Sort**.
3. Sees each task one at a time, above a small 2×2 box labelled **Do it now**,
   **Delegate / take help**, **Plan it**, **Skip it**, and drags each task into
   the box it belongs in.
4. Can tap any box to see the tasks in it.
5. Can set a reminder on any task — the api then sends it at that time (push to
   the phone, plus a row in the client's Updates list).

The four box names are the owner's. A task can also be tapped into a box (drag is
not the only way in), moved back to the list, or deleted.

## Where it lives in the app

- The Library is entirely data-driven, so the card is a catalogue row:
  `ToolRegistryEntry` `tool_id = 'task_sorter'`, `kind = 'tool'`, section
  `do_what_matters`, `status = 'approved'`, `summary` **NULL** (no one-line
  description was approved, and one is not invented here).
- `openLibraryTool` / `libraryRoutePath` map `task_sorter` to
  `/library/task-sorter`; the card opens the new screen and never touches
  `GET /library/:toolId` (there is no worksheet body).

## Data

- New table `SortedTask` (`text` ≤ 500 chars, `quadrant` nullable, `CHECK` on the
  four values). Client's own words, private: no therapist column, no therapist
  read, not in the agent context.
- A reminder is a `Reminder` row — the same table the today card already reads —
  extended with `sorted_task_id` (unique), `remind_at`, `last_reminded_at`. So a
  task reminder shows on the today card and the homework list as well as its own
  screen, and there is no second reminder system.
- Erasure: `SortedTask` is in `SUBJECT_TABLES` and `deleteAccount`'s delete list,
  before nothing that points at it survives (reminders are deleted first).

## Delivery — what actually fires

`lib/task-reminders.ts` runs an in-process sweep (60 s, `TASK_REMINDER_INTERVAL_MS`,
started from `server.ts` beside the safety-recheck loop). Per due reminder it:

1. claims the row with one conditional `UPDATE … WHERE last_reminded_at IS NULL`,
   so two api tasks cannot both buzz the same phone;
2. writes one `Notification` row (`kind = 'task_reminder'`, body = the client's
   own words, `dedupe_key` per reminder+time);
3. calls `sendPushToUser`.

A push failure never rolls back the inbox row.

**Known gap (see below): push needs the FCM credential in the container.**

## Safety

A task is client-typed free text, so the write path runs `checkClientText` — the
same check the journal and worry time use — and records through
`flagSafetyEvent` with `subject_kind = 'sorted_task'` (pointer, no words) or
queues a `SafetyRecheck` when the classifier cannot answer. Registered in all
five sites: `SafetyFlagSource`, `surfacePhraseFor`, `RecheckSurface` +
`SUBJECT_KIND_BY_SURFACE`, the `SafetyFlag_subject_kind_check` migration, the
erasure path and its count pin. `loadSubjectText` re-reads the task row.

The screen shows the crisis card on `showHelp` and the gentle offer on
`helpOffer`, never silence.

## Verification actually run

- `tsc -p tsconfig.json --noEmit` (apps/api): clean apart from
  `care-plan-labels-migration.test.ts`'s `@electric-sql/pglite` import, which is
  not installed in this environment (pre-existing; that file is untouched here).
- `vitest run src/__tests__/tasks.test.ts`: **15/15 pass**.
- Full api suite: **2316 pass**, 3 files red before the fix and all now green
  except `care-plan-labels-migration.test.ts` (missing dev dependency).
  - `library.test.ts` — the approved-rows filter pin widened to include `'tool'`.
  - `account-delete.test.ts` — the User-FK count pin moved 32 → 33.
- Migration applied to a **fresh** Postgres 17 database (local cluster,
  port 55433): all migrations applied; then
  `docs/task-sorter/migration-assertions.sql` (BEGIN/ROLLBACK) with
  `ON_ERROR_STOP=1`: **DO / ROLLBACK, no assertion failed**. It asserts: the
  catalogue row shape, a bogus `kind` refused, all four quadrants + NULL accepted,
  a bad quadrant refused, one reminder per task (unique), the sweep claim
  persists, deleting a task deletes its reminder, `subject_kind='sorted_task'`
  accepted on a SafetyFlag and an unknown kind refused, and the User FK cascades.
- `prisma migrate diff --from-config-datasource --to-schema`: **0 statements
  naming `SortedTask`, `sorted_task_id`, `remind_at`, `last_reminded_at`**.
- `flutter analyze` on the new files: **no issues**.
- `flutter test test/features/library/`: **105/105 pass**. New widget test file:
  6 tests — list → Sort → one card at a time, a real drag into a box, boxes with
  counts and a box's task list, reminder set through the date/time pickers then
  removed, Sort disabled with an empty list, and a typed task saved.
- Full `flutter test` (whole app): see the step report in chat.

## What this step deliberately did not do

- **No build.** No APK, no deploy, no merge: the branch is the deliverable until
  the owner names a build step.
- **No therapist-side surface.** Tasks are private; there is no portal page and
  no clinical read.
- **No email reminder.** Push + in-app row only; an email would be a second
  sender for one event.
- **No cross-device sync problem to solve** — everything is server state.

## Known gaps / decisions only the owner can settle

1. **Copy.** The four box names, "Sort" and "Task sorter" are the owner's. The
   control labels this screen adds are: *Your tasks*, *Add a task*, *Nothing to
   sort yet.*, *Sorted already*, *Your boxes*, *See my boxes*, *Sort N more*,
   *Drag the task into a box*, *N left to sort*, *Remind me*, *Change*,
   *Remove*, *Move back*, *Reminder set*, *Reminder sent*, *Nothing here yet.*,
   the date/time pickers' own platform strings, and the inbox row label
   **Reminder**. They are structural controls, not advice — but none has been
   through the clinical owner, and replacing any of them is a one-line change.
2. **Push reach.** `sendPushToUser` is inert until `FCM_SERVICE_ACCOUNT_JSON` is
   mapped into the api container (the owner's Firebase service-account key). With
   it missing the reminder still writes its Updates row; nothing buzzes.
3. **The sweep runs in the api process.** There is no scheduler in this
   deployment, so a reminder fires while an api task is up. A restart delays it
   (the row stays due) rather than losing it.
4. **The inbox icon.** The app maps known notification kinds to icons; a new
   `task_reminder` renders as a generic row. One icon mapping is a later polish
   item, not a behaviour.
