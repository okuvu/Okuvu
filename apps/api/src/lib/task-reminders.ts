/**
 * The one-off reminder behind a sorted task, and the sweep that fires it.
 *
 * This is the same shape as the safety-recheck loop: an in-process interval in
 * the api, because there is no scheduler in this deployment. It is honest about
 * what that means — a reminder fires while an api task is up, which in beta is
 * always, and the row stays due until it does, so a restart or an outage delays
 * a reminder instead of losing it.
 *
 * Two properties matter more than the send:
 *
 *  1. **One row, claimed by one UPDATE.** Every api task runs this loop, so the
 *     send is gated on `updateMany({ last_reminded_at: null })` and only the
 *     call whose `count === 1` proceeds. Two tasks therefore cannot both buzz
 *     the same phone for the same reminder.
 *  2. **The inbox row is the record; the push is a courtesy.** The row is
 *     written first (idempotent on `dedupe_key`), and a push failure never
 *     undoes it. It carries the client's own task text — their own words on
 *     their own phone — while the lock-screen push stays the generic care-team
 *     line, because `buildPushCopy` only ever knows the kind.
 */

import { prisma } from './prisma.js';
import { sendPushToUser } from './push.js';
import { identityRef } from './log-identity.js';

/** How many due reminders one sweep handles. Keeps a backlog from blocking boot. */
export const TASK_REMINDER_BATCH = 50;

/** Default cadence: a reminder goes out within about a minute of its time. */
export const TASK_REMINDER_INTERVAL_MS = 60_000;

/** The inbox row's fixed label; the task's own words go in the body. */
export const TASK_REMINDER_TITLE = 'Reminder';

function clip(text: string, limit = 200): string {
  const clean = text.replace(/\s+/g, ' ').trim();
  return clean.length <= limit ? clean : `${clean.slice(0, limit - 1).trimEnd()}…`;
}

export interface TaskReminderSweepResult {
  due: number;
  claimed: number;
  notified: number;
  pushed: number;
}

/**
 * Fire every reminder whose time has come and that nobody has claimed yet.
 *
 * Never throws: one bad reminder must not stop the sweep, and the caller is an
 * interval callback where an unhandled rejection would take the process down.
 */
export async function runTaskReminderSweep(
  options: { now?: Date; limit?: number } = {},
): Promise<TaskReminderSweepResult> {
  const now = options.now ?? new Date();
  const limit = options.limit ?? TASK_REMINDER_BATCH;

  const due = await prisma.reminder.findMany({
    where: {
      active: true,
      sorted_task_id: { not: null },
      remind_at: { not: null, lte: now },
      last_reminded_at: null,
    },
    orderBy: { remind_at: 'asc' },
    take: limit,
    select: {
      id: true,
      user_id: true,
      remind_at: true,
      sorted_task: { select: { id: true, text: true } },
    },
  });

  const result: TaskReminderSweepResult = { due: due.length, claimed: 0, notified: 0, pushed: 0 };

  for (const reminder of due) {
    try {
      const claim = await prisma.reminder.updateMany({
        where: { id: reminder.id, last_reminded_at: null },
        data: { last_reminded_at: now },
      });
      if (claim.count !== 1) continue;
      result.claimed += 1;

      const text = reminder.sorted_task?.text ?? null;
      if (!text) continue;

      const firedAt = (reminder.remind_at ?? now).toISOString();
      try {
        await prisma.notification.create({
          data: {
            user_id: reminder.user_id,
            kind: 'task_reminder',
            title: TASK_REMINDER_TITLE,
            body: clip(text),
            // One row per reminder per scheduled time: a re-run after a crash,
            // or a retried sweep, cannot stack a second row.
            dedupe_key: `task_reminder:${reminder.id}:${firedAt}`,
          },
          select: { id: true },
        });
        result.notified += 1;
      } catch (err) {
        console.error('[task-reminder] could not write the inbox row', {
          userRef: identityRef('c', reminder.user_id),
          err: err instanceof Error ? err.message : String(err),
        });
      }

      try {
        const push = await sendPushToUser({ userId: reminder.user_id, kind: 'task_reminder' });
        if (push.sent > 0) result.pushed += 1;
      } catch (err) {
        console.error('[task-reminder] push failed; the inbox row stands', {
          userRef: identityRef('c', reminder.user_id),
          err: err instanceof Error ? err.message : String(err),
        });
      }
    } catch (err) {
      console.error('[task-reminder] sweep failed for one reminder', {
        id: reminder.id,
        err: err instanceof Error ? err.message : String(err),
      });
    }
  }

  return result;
}

let loopTimer: ReturnType<typeof setInterval> | null = null;

/**
 * Start the in-process sweep.
 *
 * Off when `TASK_REMINDER_INTERVAL_MS` is `0` (tests, and any deployment that
 * would rather drive it itself), and unref'd so it never keeps the process
 * alive on shutdown.
 */
export function startTaskReminderLoop(log: {
  info: (obj: Record<string, unknown>, msg?: string) => void;
}): void {
  if (loopTimer) return;

  const raw = process.env.TASK_REMINDER_INTERVAL_MS;
  const interval = raw === undefined ? TASK_REMINDER_INTERVAL_MS : Number(raw);
  if (!Number.isFinite(interval) || interval <= 0) {
    log.info({ event: 'task_reminder_loop_disabled' }, 'Task reminder loop is disabled');
    return;
  }

  loopTimer = setInterval(() => {
    void runTaskReminderSweep()
      .then((summary) => {
        if (summary.claimed > 0) {
          log.info({ event: 'task_reminders_fired', ...summary }, 'Task reminders fired');
        }
      })
      .catch((err: unknown) => {
        log.info(
          {
            event: 'task_reminder_sweep_failed',
            err: err instanceof Error ? err.message : String(err),
          },
          'Task reminder sweep failed',
        );
      });
  }, interval);
  loopTimer.unref?.();

  log.info(
    { event: 'task_reminder_loop_started', interval_ms: interval },
    'Task reminder loop started',
  );
}
