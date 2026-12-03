/**
 * The task sorter's data layer.
 *
 * The client types a list of their own tasks, drags each one into an
 * importance/urgency 2x2 and can ask to be reminded about any that land in a
 * box. Three rules live here rather than in the route:
 *
 *  - **Ownership is part of every query.** A task id that is not the caller's
 *    answers exactly as an unknown id does (404), so a guessed id cannot be
 *    used to confirm another client's row exists.
 *  - **A reminder is a `Reminder` row.** The client's daily-window reminder and
 *    the therapist's practice reminders already live there, and the today card
 *    already reads that table — so a task reminder shows up where the client
 *    already looks and there is no second reminder system to keep in step. The
 *    task's text is copied into `schedule_note`, which is what the today card
 *    renders; `sorted_task_id` is what the sweep joins on.
 *  - **Nothing here counts or scores.** Four boxes, and a task in a box. There
 *    is no total, no ranking and no "productivity" figure anywhere in the
 *    response.
 */

import { prisma } from './prisma.js';

/** The four owner-named quadrants. The migration's CHECK pins the same set. */
export const TASK_QUADRANTS = ['do_now', 'delegate', 'plan', 'skip'] as const;
export type TaskQuadrant = (typeof TASK_QUADRANTS)[number];

/** Long enough for a real task, short enough that a stray paste cannot fill the table. */
export const MAX_TASK_LENGTH = 500;

/**
 * How far ahead a reminder must be. One minute: a time already past cannot be
 * reminded, and the sweep claims a row the moment it is due.
 */
export const MIN_REMIND_LEAD_MS = 60_000;

/** The furthest ahead a one-off reminder may be set. */
export const MAX_REMIND_LEAD_MS = 366 * 24 * 60 * 60 * 1000;

export function isTaskQuadrant(value: unknown): value is TaskQuadrant {
  return typeof value === 'string' && (TASK_QUADRANTS as readonly string[]).includes(value);
}

export interface TaskDto {
  id: string;
  text: string;
  quadrant: string | null;
  /** ISO instant the client asked to be reminded, or null. */
  remindAt: string | null;
  /** True once the reminder has actually fired (or been claimed by the sweep). */
  reminded: boolean;
}

type TaskRow = {
  id: string;
  text: string;
  quadrant: string | null;
  reminder: { remind_at: Date | null; last_reminded_at: Date | null } | null;
};

export function toTaskDto(row: TaskRow): TaskDto {
  return {
    id: row.id,
    text: row.text,
    quadrant: row.quadrant,
    remindAt: row.reminder?.remind_at?.toISOString() ?? null,
    reminded: row.reminder?.last_reminded_at != null,
  };
}

const TASK_SELECT = {
  id: true,
  text: true,
  quadrant: true,
  reminder: { select: { remind_at: true, last_reminded_at: true } },
} as const;

/** Oldest first: the order the client typed them, so the list does not reshuffle. */
export async function listTasks(userId: string): Promise<TaskDto[]> {
  const rows = await prisma.sortedTask.findMany({
    where: { user_id: userId },
    orderBy: { created_at: 'asc' },
    select: TASK_SELECT,
  });
  return rows.map(toTaskDto);
}

/** Null when the row is not this client's — the route answers 404 for both. */
export async function findOwnedTask(userId: string, taskId: string): Promise<TaskDto | null> {
  const row = await prisma.sortedTask.findFirst({
    where: { id: taskId, user_id: userId },
    select: TASK_SELECT,
  });
  return row ? toTaskDto(row) : null;
}

export async function createTask(userId: string, text: string): Promise<TaskDto> {
  const row = await prisma.sortedTask.create({
    data: { user_id: userId, text },
    select: TASK_SELECT,
  });
  return toTaskDto(row);
}

export async function updateTaskText(
  userId: string,
  taskId: string,
  text: string,
): Promise<TaskDto | null> {
  const owned = await prisma.sortedTask.findFirst({
    where: { id: taskId, user_id: userId },
    select: { id: true },
  });
  if (!owned) return null;
  const row = await prisma.sortedTask.update({
    where: { id: owned.id },
    data: { text },
    select: TASK_SELECT,
  });
  return toTaskDto(row);
}

/** Moving a task between boxes. `null` puts it back in the list to be sorted. */
export async function moveTask(
  userId: string,
  taskId: string,
  quadrant: TaskQuadrant | null,
): Promise<TaskDto | null> {
  const owned = await prisma.sortedTask.findFirst({
    where: { id: taskId, user_id: userId },
    select: { id: true },
  });
  if (!owned) return null;
  const row = await prisma.sortedTask.update({
    where: { id: owned.id },
    data: { quadrant },
    select: TASK_SELECT,
  });
  return toTaskDto(row);
}

/** The task and its reminder go together: the FK cascades. */
export async function deleteTask(userId: string, taskId: string): Promise<boolean> {
  const result = await prisma.sortedTask.deleteMany({ where: { id: taskId, user_id: userId } });
  return result.count > 0;
}

/**
 * Whether the client is sharing the sorter with their therapist, and since when.
 *
 * Read by `GET /tasks` so the app can render the switch from the server rather
 * than from a local flag (a switch that only remembers itself on one phone
 * lies the first time the client opens the app somewhere else), and by the
 * portal's read, which returns nothing at all while this is false.
 */
export async function taskSorterShareState(
  userId: string,
): Promise<{ shared: boolean; sharedAt: string | null }> {
  const row = await prisma.user.findUnique({
    where: { id: userId },
    select: { task_sorter_shared: true, task_sorter_shared_at: true },
  });
  return {
    shared: row?.task_sorter_shared ?? false,
    sharedAt: row?.task_sorter_shared_at?.toISOString() ?? null,
  };
}

/**
 * The one write path for the sorter's share switch.
 *
 * Turning it off clears `task_sorter_shared_at`: the column pair then reads
 * "not shared, and nothing was ever granted", which is the truth a revoked
 * share should carry — the grant it had is over, and the audit log keeps the
 * history rather than this row. A client id that does not exist answers null so
 * the route can 401 rather than write nothing quietly.
 */
export async function setTaskSorterShared(
  userId: string,
  shared: boolean,
): Promise<{ shared: boolean; sharedAt: string | null } | null> {
  const exists = await prisma.user.findUnique({ where: { id: userId }, select: { id: true } });
  if (!exists) return null;
  const row = await prisma.user.update({
    where: { id: userId },
    data: {
      task_sorter_shared: shared,
      task_sorter_shared_at: shared ? new Date() : null,
    },
    select: { task_sorter_shared: true, task_sorter_shared_at: true },
  });
  return {
    shared: row.task_sorter_shared,
    sharedAt: row.task_sorter_shared_at?.toISOString() ?? null,
  };
}

/**
 * Set (or move) the one-off reminder on a task.
 *
 * The reminder text the today card shows is the task's own words, so this reads
 * the task again rather than trusting a label from the request. `upsert` on the
 * unique `sorted_task_id` means changing the time updates the row the sweep will
 * claim next, and never creates a second reminder for one task.
 */
export async function setTaskReminder(
  userId: string,
  taskId: string,
  remindAt: Date,
): Promise<TaskDto | null> {
  const task = await prisma.sortedTask.findFirst({
    where: { id: taskId, user_id: userId },
    select: { id: true, text: true },
  });
  if (!task) return null;

  await prisma.reminder.upsert({
    where: { sorted_task_id: task.id },
    create: {
      user_id: userId,
      sorted_task_id: task.id,
      frequency: 'once',
      schedule_note: task.text,
      remind_at: remindAt,
      active: true,
    },
    update: {
      schedule_note: task.text,
      remind_at: remindAt,
      // A time moved after it already fired is a new reminder: clear the claim
      // so the sweep can fire it again.
      last_reminded_at: null,
      active: true,
    },
    select: { id: true },
  });

  return findOwnedTask(userId, taskId);
}

export async function clearTaskReminder(userId: string, taskId: string): Promise<TaskDto | null> {
  const task = await prisma.sortedTask.findFirst({
    where: { id: taskId, user_id: userId },
    select: { id: true },
  });
  if (!task) return null;
  await prisma.reminder.deleteMany({ where: { sorted_task_id: task.id, user_id: userId } });
  return findOwnedTask(userId, taskId);
}

/** `HH:MM` from the client's clock is interpreted as an instant; this only guards the range. */
export function reminderRangeError(remindAt: Date, now: Date = new Date()): string | null {
  const delta = remindAt.getTime() - now.getTime();
  if (Number.isNaN(delta)) return 'remindAt must be a date';
  if (delta < MIN_REMIND_LEAD_MS) return 'remindAt must be at least a minute from now';
  if (delta > MAX_REMIND_LEAD_MS) return 'remindAt is too far in the future';
  return null;
}
