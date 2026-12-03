-- The task sorter: the client's own task list, sorted into an importance /
-- urgency 2x2, plus the one-off reminder a sorted task can carry.
--
-- Additive only. Nothing here is therapist-visible and nothing is backfilled:
-- a new table has no rows, and the two new Reminder columns are nullable so
-- every existing (therapist-set, recurring) reminder keeps meaning exactly what
-- it meant.
--
-- Three properties the schema alone cannot hold:
--
--   1. `quadrant` is a value set, and the repo avoids Postgres enums, so a
--      TEXT column plus the CHECK below is what stops a typo saving a task no
--      box will ever show.
--   2. `text` is client-typed free text, so the write path in
--      `apps/api/src/routes/tasks.ts` runs the same safety check as the journal
--      and records a flag that points at the row and carries no content. The
--      SafetyFlag CHECK is widened here so that flag can be written at all.
--   3. A reminder lives in "Reminder", not in a second table: the same row the
--      today card already reads, so the client sees it there, and the sweep
--      claims it with one conditional UPDATE on `last_reminded_at`.

CREATE TABLE "SortedTask" (
    "id" TEXT NOT NULL,
    "user_id" TEXT NOT NULL,
    "text" TEXT NOT NULL,
    "quadrant" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "SortedTask_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "SortedTask_quadrant_check"
        CHECK ("quadrant" IS NULL OR "quadrant" IN ('do_now', 'delegate', 'plan', 'skip'))
);

CREATE INDEX "SortedTask_user_id_quadrant_idx" ON "SortedTask"("user_id", "quadrant");

ALTER TABLE "SortedTask" ADD CONSTRAINT "SortedTask_user_id_fkey"
    FOREIGN KEY ("user_id") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- One-off, client-set reminders. `remind_at` is the instant; the recurring
-- therapist rows keep it null. `last_reminded_at` is the sweep's claim.
ALTER TABLE "Reminder" ADD COLUMN "sorted_task_id" TEXT,
    ADD COLUMN "remind_at" TIMESTAMP(3),
    ADD COLUMN "last_reminded_at" TIMESTAMP(3);

CREATE UNIQUE INDEX "Reminder_sorted_task_id_key" ON "Reminder"("sorted_task_id");
CREATE INDEX "Reminder_active_remind_at_idx" ON "Reminder"("active", "remind_at");

ALTER TABLE "Reminder" ADD CONSTRAINT "Reminder_sorted_task_id_fkey"
    FOREIGN KEY ("sorted_task_id") REFERENCES "SortedTask"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- A flag from this surface must be insertable, or the write 500s after the
-- client's task was already saved — the worst order.
ALTER TABLE "SafetyFlag" DROP CONSTRAINT IF EXISTS "SafetyFlag_subject_kind_check";
ALTER TABLE "SafetyFlag"
    ADD CONSTRAINT "SafetyFlag_subject_kind_check"
    CHECK (
        "subject_kind" IS NULL
        OR "subject_kind" IN (
            'journal_entry', 'worksheet_response', 'treasure_note', 'worry_parked',
            'sorted_task'
        )
    );

-- The Library card. `kind = 'tool'` is a client-owned, self-serve screen with
-- no clinical body and no approved one-line description, so `summary` stays
-- NULL rather than inventing copy beside approved copy. The label is the
-- owner's own name for it. Client reads filter status='approved', so the row is
-- approved explicitly; `library_group` stays null so it is its own card.
-- The kind CHECK has to admit the new kind or this insert fails at deploy time.
ALTER TABLE "ToolRegistryEntry" DROP CONSTRAINT IF EXISTS "ToolRegistryEntry_kind_check";
ALTER TABLE "ToolRegistryEntry" ADD CONSTRAINT "ToolRegistryEntry_kind_check"
    CHECK ("kind" IN ('exercise', 'worksheet', 'group', 'tool'));

INSERT INTO "ToolRegistryEntry" (
    "id", "tool_id", "label", "text", "chat_guidable", "kind", "summary", "section",
    "access_mode", "load_level", "est_minutes", "status", "approved_at", "sort_order",
    "library_group", "updated_at"
) VALUES (
    'c1b2a3d4-0000-4e00-9000-0000000000f1',
    'task_sorter',
    'Task sorter',
    'Task sorter',
    false,
    'tool',
    NULL,
    'do_what_matters',
    'open',
    'light',
    NULL,
    'approved',
    '2026-12-03'::timestamp,
    30,
    NULL,
    CURRENT_TIMESTAMP
)
ON CONFLICT ("tool_id") DO NOTHING;
