import { z } from 'zod';
import { router, therapistProcedure, assertLiveLink, logClinicalAccess } from '../trpc';
import { moodLabel } from '@okuvu/shared-types/mood';

/**
 * What the client chose to share, item by item — plus the two things a
 * therapist may see around it without any content at all.
 *
 * This router is the only place a therapist can read a client's journal entry,
 * worksheet answers or Treasure notes. Three rules shape every query:
 *
 *  1. `shared_with_therapist = true` is in the WHERE clause, always. Stopping a
 *     share therefore removes the item from the next read with no cleanup step
 *     and no copy to erase — the row itself is the visibility.
 *  2. a live `TherapistClient` link (ended_at null) is required, so a former
 *     therapist loses access the moment care ends, even to items shared while
 *     they were linked.
 *  3. the read is logged as clinical access, like the safety plan, because it
 *     is one.
 *
 * Rounding out the picture (Step 9, 9 Nov 2026) are two reads that carry no
 * client writing:
 *
 *  - `patterns`: the same before/after ratings and "what got in the way" text
 *    the tab already shows, grouped by exercise so a change over time is
 *    visible. Built from shared rows ONLY — an unshared response contributes
 *    nothing, not even a count.
 *  - `assignments`: whether an assigned exercise was done. This is the one
 *    thing a therapist may know about work the client did not share: the ask
 *    was theirs, and "done" is not the client's words. No answers, no ratings,
 *    no barriers, no response titles — just the assignment and its state.
 *
 * Chat is deliberately absent: a chat transcript has its own approval switch
 * and 30-day window, and it is read by a different router. "Shared item" here
 * never means "chat access".
 */

export interface SharedItem {
  kind: 'journal_entry' | 'worksheet_response' | 'treasure_note';
  id: string;
  at: string;
  /** Worksheet label, note title, or "Journal". */
  title: string;
  /** What the client wrote, as plain text for reading. */
  body: string;
  /** Worksheet self-ratings, 0-10, when the client gave them. */
  feelingBefore: number | null;
  feelingAfter: number | null;
  /** True when the client marked the worksheet as having helped. */
  helped: boolean | null;
  /** "What got in the way", when the client wrote one. Shared rows only. */
  barriers: string | null;
}

/** One rated point in an exercise's series. */
export interface PatternPoint {
  at: string;
  before: number | null;
  after: number | null;
  helped: boolean | null;
}

/**
 * One exercise, described. No score, no grade, no direction word: the numbers
 * the client gave, in order, so the therapist reads the shape for themselves.
 */
export interface ExercisePattern {
  worksheetId: string;
  label: string;
  /** How many shared responses this exercise has. Never counts private ones. */
  occurrences: number;
  /** True when no point has a rating (only free text was shared). */
  textOnly: boolean;
  /** Oldest first — the order a trend is read in. */
  points: PatternPoint[];
  /** Lowest and highest "before" the client gave, when any exist. */
  beforeRange: { low: number; high: number } | null;
  afterRange: { low: number; high: number } | null;
  /** "What got in the way", newest first, one line per shared response. */
  barriers: string[];
}

/** An assignment and whether it was done. Never the client's words. */
export interface AssignmentStatus {
  homeworkId: string;
  /** The exercise label, or the therapist's own written homework line. */
  label: string;
  assignedAt: string;
  dueAt: string | null;
  done: boolean;
  /** Last time the client marked it done, when done. */
  lastDoneAt: string | null;
  /** True when the assignment repeats, so "done" is per day, not final. */
  repeating: boolean;
}

/**
 * The client's task sorter, as the therapist reads it — one list in four boxes.
 *
 * Gated on the client's own switch (`User.task_sorter_shared`), not on a
 * per-row share: the sorter gains rows all day, and a task typed after the
 * client said yes must appear without them saying yes again. Turning the
 * switch off answers an empty board on the very next read, because the read
 * asks the column first and queries nothing while it is false.
 */
export interface SharedTaskBoard {
  shared: boolean;
  sharedAt: string | null;
  /** The four boxes in the client's order, each with what is in it. */
  boxes: {
    quadrant: 'do_now' | 'delegate' | 'plan' | 'skip';
    label: string;
    tasks: { id: string; text: string; at: string; reminderAt: string | null }[];
  }[];
  /** Typed but not yet put in a box. Empty is normal, not a failure. */
  unsorted: { id: string; text: string; at: string }[];
}

/** The four box names, exactly as the client's app labels them. */
const TASK_BOX_LABELS: Record<SharedTaskBoard['boxes'][number]['quadrant'], string> = {
  do_now: 'Do it now',
  delegate: 'Delegate / take help',
  plan: 'Plan it',
  skip: 'Skip it',
};

function answersText(answers: unknown): string {
  if (typeof answers !== 'object' || answers === null || Array.isArray(answers)) return '';
  const lines: string[] = [];
  for (const [key, value] of Object.entries(answers as Record<string, unknown>)) {
    if (typeof value === 'string' && value.trim().length > 0) {
      lines.push(`${key}: ${value.trim()}`);
    } else if (Array.isArray(value)) {
      const parts = value.filter((part): part is string => typeof part === 'string' && part.trim().length > 0);
      if (parts.length > 0) lines.push(`${key}: ${parts.join(', ')}`);
    }
  }
  return lines.join('\n');
}

function rangeOf(values: number[]): { low: number; high: number } | null {
  if (values.length === 0) return null;
  return { low: Math.min(...values), high: Math.max(...values) };
}

/**
 * One shared mood check-in, as the therapist reads it: the face, the words, the
 * strength and the date. Nothing else exists on the row for them to read, and
 * `shared_with_therapist: true` is in the query's WHERE — an unshared check-in
 * is never in this list, not even as a count.
 */
export interface SharedMood {
  id: string;
  /** `YYYY-MM-DD`, the client's IST calendar day. */
  date: string;
  /** 1-5. The word under the face is `label`. */
  value: number;
  label: string;
  words: string[];
  /** The client's "Something else", when they wrote one. */
  other: string | null;
  /** 1-5, or null when the client left the slider alone. */
  strength: number | null;
}

export const sharedRouter = router({
  list: therapistProcedure
    .input(z.object({ clientId: z.string().min(1) }))
    .query(
      async ({
        ctx,
        input,
      }): Promise<{
        items: SharedItem[];
        patterns: ExercisePattern[];
        assignments: AssignmentStatus[];
        moods: SharedMood[];
        tasks: SharedTaskBoard;
      }> => {
        await assertLiveLink(ctx.db, ctx.therapistId, input.clientId);

        // The sorter's switch, read before any task rows: while it is false
        // there is nothing to query, so a private list cannot be counted,
        // rendered, or inferred from an empty section.
        const taskShare = await ctx.db.user.findUnique({
          where: { id: input.clientId },
          select: { task_sorter_shared: true, task_sorter_shared_at: true },
        });
        const taskShared = taskShare?.task_sorter_shared === true;

        const [journal, worksheets, notes, homework, moodRows] = await Promise.all([
          ctx.db.journalEntry.findMany({
            where: { user_id: input.clientId, shared_with_therapist: true },
            orderBy: { created_at: 'desc' },
            take: 100,
            select: { id: true, content: true, created_at: true, emotion: true },
          }),
          ctx.db.worksheetResponse.findMany({
            where: { user_id: input.clientId, shared_with_therapist: true },
            orderBy: { completed_at: 'desc' },
            take: 200,
            select: {
              id: true,
              answers: true,
              completed_at: true,
              feeling_before: true,
              feeling_after: true,
              barriers: true,
              helped: true,
              worksheet_id: true,
              worksheet: { select: { label: true } },
            },
          }),
          ctx.db.treasureNote.findMany({
            where: { user_id: input.clientId, shared_with_therapist: true },
            orderBy: { created_at: 'desc' },
            take: 100,
            select: { id: true, title: true, body: true, created_at: true },
          }),
          // The only read here that is not filtered on a share: the assignment
          // is the therapist's own ask. It selects nothing the client wrote.
          ctx.db.homework.findMany({
            where: { client_user_id: input.clientId },
            orderBy: { assigned_at: 'desc' },
            take: 50,
            select: {
              id: true,
              description: true,
              frequency: true,
              due_at: true,
              assigned_at: true,
              status: true,
              last_completed_at: true,
              tool: { select: { label: true } },
              completions: {
                orderBy: { completed_at: 'desc' },
                take: 1,
                select: { completed_at: true },
              },
            },
          }),
          // Shared check-ins only. A private one is not in this result, so it
          // cannot be counted, rendered or inferred from a gap.
          ctx.db.moodLog.findMany({
            where: { user_id: input.clientId, shared_with_therapist: true },
            orderBy: { date_ist: 'desc' },
            take: 60,
            select: {
              id: true,
              date_ist: true,
              mood_value: true,
              feeling_words: true,
              feeling_other: true,
              strength_1_5: true,
            },
          }),
        ]);

        const items: SharedItem[] = [
          ...journal.map((row) => ({
            kind: 'journal_entry' as const,
            id: row.id,
            at: row.created_at.toISOString(),
            title: row.emotion ? `Journal · ${row.emotion}` : 'Journal',
            body: row.content,
            feelingBefore: null,
            feelingAfter: null,
            helped: null,
            barriers: null,
          })),
          ...worksheets.map((row) => ({
            kind: 'worksheet_response' as const,
            id: row.id,
            at: row.completed_at.toISOString(),
            title: row.worksheet?.label ?? 'Worksheet',
            body: answersText(row.answers),
            feelingBefore: row.feeling_before,
            feelingAfter: row.feeling_after,
            helped: row.helped,
            barriers: row.barriers,
          })),
          ...notes.map((row) => ({
            kind: 'treasure_note' as const,
            id: row.id,
            at: row.created_at.toISOString(),
            title: row.title ?? 'Treasure Box note',
            body: row.body,
            feelingBefore: null,
            feelingAfter: null,
            helped: null,
            barriers: null,
          })),
        ].sort((a, b) => (a.at < b.at ? 1 : a.at > b.at ? -1 : 0));

        // Grouped from the shared rows only — `worksheets` is already filtered,
        // so an unshared response cannot reach this loop even as a count.
        const byWorksheet = new Map<string, ExercisePattern>();
        for (const row of worksheets) {
          const label = row.worksheet?.label ?? 'Worksheet';
          const point: PatternPoint = {
            at: row.completed_at.toISOString(),
            before: row.feeling_before,
            after: row.feeling_after,
            helped: row.helped,
          };
          const existing = byWorksheet.get(row.worksheet_id);
          if (!existing) {
            byWorksheet.set(row.worksheet_id, {
              worksheetId: row.worksheet_id,
              label,
              occurrences: 1,
              textOnly: row.feeling_before === null && row.feeling_after === null,
              points: [point],
              beforeRange: null,
              afterRange: null,
              barriers: row.barriers ? [row.barriers] : [],
            });
          } else {
            existing.occurrences += 1;
            existing.points.push(point);
            existing.textOnly = existing.textOnly && point.before === null && point.after === null;
            if (row.barriers) existing.barriers.push(row.barriers);
          }
        }

        const patterns = [...byWorksheet.values()]
          .map((pattern) => {
            const beforeValues = pattern.points
              .map((p) => p.before)
              .filter((v): v is number => typeof v === 'number');
            const afterValues = pattern.points
              .map((p) => p.after)
              .filter((v): v is number => typeof v === 'number');
            return {
              ...pattern,
              // `worksheets` arrives newest first; a trend reads oldest first.
              points: [...pattern.points].reverse(),
              beforeRange: rangeOf(beforeValues),
              afterRange: rangeOf(afterValues),
            };
          })
          .sort((a, b) => b.occurrences - a.occurrences || a.label.localeCompare(b.label));

        const assignments: AssignmentStatus[] = homework.map((row) => ({
          homeworkId: row.id,
          label: row.tool?.label ?? row.description,
          assignedAt: row.assigned_at.toISOString(),
          dueAt: row.due_at ? row.due_at.toISOString() : null,
          done:
            row.status === 'completed' ||
            row.last_completed_at !== null ||
            row.completions.length > 0,
          lastDoneAt:
            row.last_completed_at?.toISOString() ?? row.completions[0]?.completed_at.toISOString() ?? null,
          repeating: row.frequency !== null && row.frequency !== 'once',
        }));

        // One access-log row per read, naming what was read but not what it said.
        const moods: SharedMood[] = moodRows.map((row) => ({
          id: row.id,
          date: row.date_ist.toISOString().split('T')[0],
          value: row.mood_value,
          label: moodLabel(row.mood_value) ?? '',
          words: row.feeling_words,
          other: row.feeling_other,
          strength: row.strength_1_5,
        }));

        // The sorter, only while the client's switch is on. Newest tasks last
        // in each box, because the client typed them in that order and a box
        // that reshuffles is harder to talk about in a session.
        const taskRows = taskShared
          ? await ctx.db.sortedTask.findMany({
              where: { user_id: input.clientId },
              orderBy: { created_at: 'asc' },
              take: 200,
              select: {
                id: true,
                text: true,
                quadrant: true,
                created_at: true,
                reminder: { select: { remind_at: true } },
              },
            })
          : [];

        const quadrants = Object.keys(TASK_BOX_LABELS) as SharedTaskBoard['boxes'][number]['quadrant'][];
        const tasks: SharedTaskBoard = {
          shared: taskShared,
          sharedAt: taskShare?.task_sorter_shared_at?.toISOString() ?? null,
          boxes: quadrants.map((quadrant) => ({
            quadrant,
            label: TASK_BOX_LABELS[quadrant],
            tasks: taskRows
              .filter((row) => row.quadrant === quadrant)
              .map((row) => ({
                id: row.id,
                text: row.text,
                at: row.created_at.toISOString(),
                reminderAt: row.reminder?.remind_at?.toISOString() ?? null,
              })),
          })),
          unsorted: taskRows
            .filter((row) => row.quadrant === null)
            .map((row) => ({ id: row.id, text: row.text, at: row.created_at.toISOString() })),
        };

        await logClinicalAccess(
          ctx.db,
          ctx.therapistId,
          input.clientId,
          `shared_items_read:${items.length}:moods:${moods.length}:tasks:${tasks.shared ? taskRows.length : 0}`,
        );

        return { items, patterns, assignments, moods, tasks };
      },
    ),
});
