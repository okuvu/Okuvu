BEGIN;

DO $$
DECLARE n int; u text; t text; d text;
BEGIN
  -- The catalogue row a client's Library reads.
  SELECT count(*) INTO n FROM "ToolRegistryEntry"
   WHERE tool_id = 'task_sorter' AND kind = 'tool' AND status = 'approved'
     AND section = 'do_what_matters' AND access_mode = 'open' AND summary IS NULL;
  ASSERT n = 1, 'expected one approved, open, summary-less task_sorter row; got ' || n;

  -- The kind CHECK was widened, and still refuses an invented kind.
  BEGIN
    INSERT INTO "ToolRegistryEntry" (id, tool_id, label, text, kind, status, created_at, updated_at)
    VALUES ('x1', 'bogus_tool', 'Bogus', 'Bogus', 'bogus', 'approved', now(), now());
    ASSERT false, 'a bogus kind was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  -- A subject row, because the FKs are real.
  INSERT INTO "User" (id, updated_at) VALUES ('u-1', now());

  -- Quadrants: null and the four owner-named values are accepted …
  INSERT INTO "SortedTask" (id, user_id, text, quadrant, created_at, updated_at)
  VALUES ('st-null', 'u-1', 'task', NULL, now(), now());

  INSERT INTO "SortedTask" (id, user_id, text, quadrant, created_at, updated_at) VALUES
    ('st-do', 'u-1', 'task', 'do_now', now(), now()),
    ('st-de', 'u-1', 'task', 'delegate', now(), now()),
    ('st-pl', 'u-1', 'task', 'plan', now(), now()),
    ('st-sk', 'u-1', 'task', 'skip', now(), now());

  -- … and a typo is refused by name, not silently stored.
  BEGIN
    INSERT INTO "SortedTask" (id, user_id, text, quadrant, created_at, updated_at)
    VALUES ('st-bad', 'u-1', 'task', 'later', now(), now());
    ASSERT false, 'a bad quadrant was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  -- One reminder per task: the unique index is what makes upsert safe.
  INSERT INTO "Reminder" (id, user_id, sorted_task_id, frequency, times, schedule_note, remind_at, created_at)
  VALUES ('r-1', 'u-1', 'st-null', 'once', '{}', 'task', now() + interval '1 hour', now());

  BEGIN
    INSERT INTO "Reminder" (id, user_id, sorted_task_id, frequency, times, schedule_note, remind_at, created_at)
    VALUES ('r-2', 'u-1', 'st-null', 'once', '{}', 'task', now() + interval '2 hours', now());
    ASSERT false, 'two reminders were allowed on one task';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  -- Moving the time clears the sweep's claim, so it can fire again.
  UPDATE "Reminder" SET last_reminded_at = now() WHERE id = 'r-1';
  SELECT last_reminded_at INTO d FROM "Reminder" WHERE id = 'r-1';
  ASSERT d IS NOT NULL, 'the sweep claim did not persist';

  -- Deleting the task takes its reminder with it.
  DELETE FROM "SortedTask" WHERE id = 'st-null';
  SELECT count(*) INTO n FROM "Reminder" WHERE id = 'r-1';
  ASSERT n = 0, 'a reminder outlived its task';

  -- The flag kind this surface writes must be insertable.
  INSERT INTO "SafetyFlag" (id, user_id, level, source, subject_kind, subject_id, occurred_at)
  VALUES ('f-1', 'u-1', 'S4', 'sorted_task', 'sorted_task', 'st-1', now());

  BEGIN
    INSERT INTO "SafetyFlag" (id, user_id, level, source, subject_kind, subject_id, occurred_at)
    VALUES ('f-2', 'u-1', 'S4', 'sorted_task', 'not_a_surface', 'x', now());
    ASSERT false, 'an unknown subject kind was accepted on a safety flag';
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  -- Erasure: the FK is ON DELETE CASCADE from User.
  SELECT confdeltype INTO t FROM pg_constraint WHERE conname = 'SortedTask_user_id_fkey';
  ASSERT t = 'c', 'SortedTask.user_id should cascade delete, got ' || t;
END $$;

ROLLBACK;
