/**
 * The task sorter's routes and the reminder sweep.
 *
 * Three properties are the point of this file:
 *
 *  - a task is client-typed free text, so it is screened on the way in by the
 *    same check the journal runs, and a crisis writes a flag that carries a
 *    pointer to the row and never its words;
 *  - a task id that is not the caller's answers 404, for reads and writes, so a
 *    guessed id cannot confirm another client's row exists;
 *  - a one-off reminder is claimed by exactly one sweep. Two api tasks run the
 *    same loop, so the conditional UPDATE is what stops a double buzz.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';

const mockClassifySafety = vi.hoisted(() => vi.fn());
const mockSendPushToUser = vi.hoisted(() => vi.fn());

vi.mock('../agents/a1/agent.js', () => ({ classifySafety: mockClassifySafety }));
vi.mock('../lib/push.js', () => ({ sendPushToUser: mockSendPushToUser }));
vi.mock('../lib/prisma.js', () => ({
  prisma: {
    user: { findUnique: vi.fn(), update: vi.fn() },
    sortedTask: { findMany: vi.fn(), findFirst: vi.fn(), create: vi.fn(), update: vi.fn(), deleteMany: vi.fn() },
    reminder: { upsert: vi.fn(), deleteMany: vi.fn(), findMany: vi.fn(), updateMany: vi.fn() },
    notification: { create: vi.fn() },
    safetyFlag: { create: vi.fn() },
    safetyRecheck: { upsert: vi.fn() },
    therapistClient: { findMany: vi.fn() },
  },
}));

import { buildApp } from '../app.js';
import { runTaskReminderSweep } from '../lib/task-reminders.js';

const ORIGINAL_ENV = { ...process.env };
const USER_ID = 'user-1';

function classified(state: string) {
  return {
    safetyState: state,
    fallbackUsed: false,
    crisis_language_detected: state === 'S4',
    basis: 'literal',
    signal_strength: 'high',
    notes: null,
  };
}

async function prismaMock() {
  const { prisma } = await import('../lib/prisma.js');
  return prisma as unknown as Record<string, any>;
}

const ROW = {
  id: 't1',
  text: 'reply to the landlord',
  quadrant: null,
  reminder: null,
};

const ONE_HOUR_AHEAD = () => new Date(Date.now() + 60 * 60 * 1000);

describe('task sorter', () => {
  let db: Record<string, any>;

  beforeEach(async () => {
    process.env = { ...ORIGINAL_ENV, LOCAL_DEV_BYPASS_AUTH: 'true' };
    db = await prismaMock();
    for (const group of Object.values(db)) {
      if (group && typeof group === 'object') {
        for (const fn of Object.values(group as Record<string, unknown>)) {
          if (typeof fn === 'function' && 'mockReset' in fn) (fn as any).mockReset();
        }
      }
    }
    db.user.findUnique.mockResolvedValue({ id: USER_ID });
    db.therapistClient.findMany.mockResolvedValue([]);
    mockClassifySafety.mockReset();
    mockClassifySafety.mockResolvedValue(classified('S1'));
    mockSendPushToUser.mockReset();
    mockSendPushToUser.mockResolvedValue({ configured: true, sent: 1, failed: 0, pruned: 0 });
  });

  afterEach(() => {
    process.env = { ...ORIGINAL_ENV };
  });

  it('carries the sharing switch with the list, from the column and not from the app', async () => {
    db.sortedTask.findMany.mockResolvedValue([ROW]);
    db.user.findUnique.mockResolvedValue({
      id: USER_ID,
      task_sorter_shared: true,
      task_sorter_shared_at: new Date('2026-12-03T10:00:00.000Z'),
    });

    const server = await buildApp();
    const response = await server.inject({ method: 'GET', url: '/tasks' });

    expect(response.statusCode).toBe(200);
    const body = response.json();
    expect(body.shared).toBe(true);
    expect(body.sharedAt).toBe('2026-12-03T10:00:00.000Z');
  });

  it('a client with no sharing row reads as not shared', async () => {
    db.sortedTask.findMany.mockResolvedValue([]);
    db.user.findUnique.mockResolvedValue({ id: USER_ID });

    const server = await buildApp();
    const response = await server.inject({ method: 'GET', url: '/tasks' });

    expect(response.json().shared).toBe(false);
    expect(response.json().sharedAt).toBeNull();
  });

  it('turning sharing on stores the grant, and turning it off clears the date', async () => {
    db.user.update.mockResolvedValue({
      task_sorter_shared: true,
      task_sorter_shared_at: new Date('2026-12-03T10:00:00.000Z'),
    });

    const server = await buildApp();
    const on = await server.inject({ method: 'POST', url: '/tasks/share', payload: { shared: true } });

    expect(on.statusCode).toBe(200);
    expect(on.json()).toEqual({ shared: true, sharedAt: '2026-12-03T10:00:00.000Z' });
    expect(db.user.update).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { id: USER_ID },
        data: expect.objectContaining({ task_sorter_shared: true }),
      }),
    );

    db.user.update.mockResolvedValue({ task_sorter_shared: false, task_sorter_shared_at: null });
    const off = await server.inject({ method: 'POST', url: '/tasks/share', payload: { shared: false } });

    expect(off.statusCode).toBe(200);
    expect(off.json()).toEqual({ shared: false, sharedAt: null });
    // A revoked share carries no grant: the pair reads "not shared, nothing
    // granted", and the audit log keeps the history instead of this row.
    expect(db.user.update.mock.calls[1][0].data).toEqual({
      task_sorter_shared: false,
      task_sorter_shared_at: null,
    });
  });

  it('refuses a share that is not a boolean, without writing', async () => {
    const server = await buildApp();
    for (const payload of [{}, { shared: 'yes' }, { shared: 1 }, { shared: null }]) {
      const response = await server.inject({ method: 'POST', url: '/tasks/share', payload });
      expect(response.statusCode).toBe(400);
      expect(response.json().error.code).toBe('INVALID_SHARED');
    }
    expect(db.user.update).not.toHaveBeenCalled();
  });

  it('answers 401 for a share when the caller has no client row', async () => {
    db.user.findUnique.mockResolvedValue(null);

    const server = await buildApp();
    const response = await server.inject({ method: 'POST', url: '/tasks/share', payload: { shared: true } });

    expect(response.statusCode).toBe(401);
    expect(db.user.update).not.toHaveBeenCalled();
  });

  it('lists the caller\'s own tasks, oldest first, with no score in the payload', async () => {
    db.sortedTask.findMany.mockResolvedValue([ROW]);

    const server = await buildApp();
    const response = await server.inject({ method: 'GET', url: '/tasks' });

    expect(response.statusCode).toBe(200);
    const body = response.json();
    expect(body.tasks).toHaveLength(1);
    expect(body.tasks[0]).toEqual({
      id: 't1',
      text: 'reply to the landlord',
      quadrant: null,
      remindAt: null,
      reminded: false,
    });
    // No ranking, total or "productivity" figure: the boxes are the whole model.
    expect(Object.keys(body.tasks[0]).sort()).toEqual(['id', 'quadrant', 'remindAt', 'reminded', 'text']);
    expect(db.sortedTask.findMany.mock.calls[0][0].where).toMatchObject({ user_id: USER_ID });
    expect(db.sortedTask.findMany.mock.calls[0][0].orderBy).toEqual({ created_at: 'asc' });
  });

  it('saves a task and answers with the safety flags', async () => {
    db.sortedTask.create.mockResolvedValue(ROW);

    const server = await buildApp();
    const response = await server.inject({
      method: 'POST',
      url: '/tasks',
      payload: { text: '  reply to the landlord  ' },
    });

    expect(response.statusCode).toBe(201);
    expect(response.json().safety).toEqual({ showHelp: false, helpOffer: false });
    expect(db.sortedTask.create).toHaveBeenCalledWith(
      expect.objectContaining({ data: { user_id: USER_ID, text: 'reply to the landlord' } }),
    );
  });

  it('refuses an empty task and a task over the limit without writing', async () => {
    const server = await buildApp();
    for (const payload of [{ text: '   ' }, {}, { text: 'x'.repeat(501) }]) {
      const response = await server.inject({ method: 'POST', url: '/tasks', payload });
      expect(response.statusCode, JSON.stringify(payload)).toBe(400);
    }
    expect(db.sortedTask.create).not.toHaveBeenCalled();
  });

  it('flags a crisis typed into a task, storing a pointer and no content', async () => {
    mockClassifySafety.mockResolvedValue(classified('S4'));
    db.sortedTask.create.mockResolvedValue(ROW);
    db.safetyFlag.create.mockImplementation(async (args: any) => ({
      id: 'flag-1',
      user_id: args?.data?.user_id ?? USER_ID,
      level: args?.data?.level ?? 'S4',
      occurred_at: new Date(),
    }));

    const server = await buildApp();
    const response = await server.inject({
      method: 'POST',
      url: '/tasks',
      payload: { text: 'I want to die' },
    });

    expect(response.statusCode).toBe(201);
    expect(response.json().safety.showHelp).toBe(true);
    const written = db.safetyFlag.create.mock.calls[0][0].data;
    expect(written).toMatchObject({
      user_id: USER_ID,
      level: 'S4',
      source: 'sorted_task',
      subject_kind: 'sorted_task',
      subject_id: 't1',
    });
    // The words stay on the task row, never on the flag.
    expect(JSON.stringify(written)).not.toContain('want to die');
  });

  it('queues a recheck, and never a flag, when the check cannot run', async () => {
    mockClassifySafety.mockRejectedValue(new Error('classifier down'));
    db.sortedTask.create.mockResolvedValue(ROW);
    db.safetyRecheck.upsert.mockResolvedValue({ id: 'q1' });

    const server = await buildApp();
    const response = await server.inject({
      method: 'POST',
      url: '/tasks',
      payload: { text: 'call the bank' },
    });

    expect(response.statusCode).toBe(201);
    // Moderate concern, not a crisis: an offer, no card, no alert.
    expect(response.json().safety).toEqual({ showHelp: false, helpOffer: true });
    expect(db.safetyFlag.create).not.toHaveBeenCalled();
    expect(db.safetyRecheck.upsert).toHaveBeenCalledWith(
      expect.objectContaining({
        create: expect.objectContaining({ subject_kind: 'sorted_task', subject_id: 't1' }),
      }),
    );
  });

  it('moves a task into a box, and back to unsorted', async () => {
    db.sortedTask.findFirst.mockResolvedValue({ id: 't1' });
    db.sortedTask.update.mockResolvedValue({ ...ROW, quadrant: 'delegate' });

    const server = await buildApp();
    const moved = await server.inject({
      method: 'PATCH',
      url: '/tasks/t1',
      payload: { quadrant: 'delegate' },
    });
    expect(moved.statusCode).toBe(200);
    expect(moved.json().task.quadrant).toBe('delegate');
    expect(db.sortedTask.update).toHaveBeenCalledWith(
      expect.objectContaining({ data: { quadrant: 'delegate' } }),
    );

    db.sortedTask.update.mockResolvedValue({ ...ROW, quadrant: null });
    const back = await server.inject({
      method: 'PATCH',
      url: '/tasks/t1',
      payload: { quadrant: null },
    });
    expect(back.statusCode).toBe(200);
    expect(back.json().task.quadrant).toBeNull();
  });

  it('refuses a box that does not exist', async () => {
    const server = await buildApp();
    const response = await server.inject({
      method: 'PATCH',
      url: '/tasks/t1',
      payload: { quadrant: 'later' },
    });
    expect(response.statusCode).toBe(400);
    expect(db.sortedTask.update).not.toHaveBeenCalled();
  });

  it('answers 404 for a task that is not the caller\'s, on every verb', async () => {
    db.sortedTask.findFirst.mockResolvedValue(null);
    db.sortedTask.deleteMany.mockResolvedValue({ count: 0 });

    const server = await buildApp();
    const patch = await server.inject({
      method: 'PATCH',
      url: '/tasks/someone-elses',
      payload: { quadrant: 'do_now' },
    });
    const reminder = await server.inject({
      method: 'PUT',
      url: '/tasks/someone-elses/reminder',
      payload: { remindAt: ONE_HOUR_AHEAD().toISOString() },
    });
    const remove = await server.inject({ method: 'DELETE', url: '/tasks/someone-elses' });

    expect(patch.statusCode).toBe(404);
    expect(reminder.statusCode).toBe(404);
    expect(remove.statusCode).toBe(404);
    expect(db.reminder.upsert).not.toHaveBeenCalled();
  });

  it('sets a reminder from the task\'s own words, not from the request', async () => {
    db.sortedTask.findFirst.mockResolvedValue({ id: 't1', text: 'reply to the landlord' });
    db.reminder.upsert.mockResolvedValue({ id: 'r1' });
    db.sortedTask.findFirst.mockResolvedValueOnce({ id: 't1', text: 'reply to the landlord' });
    db.sortedTask.findFirst.mockResolvedValue({
      ...ROW,
      reminder: { remind_at: ONE_HOUR_AHEAD(), last_reminded_at: null },
    });

    const server = await buildApp();
    const response = await server.inject({
      method: 'PUT',
      url: '/tasks/t1/reminder',
      payload: { remindAt: ONE_HOUR_AHEAD().toISOString(), text: 'trust me, use this' },
    });

    expect(response.statusCode).toBe(200);
    const args = db.reminder.upsert.mock.calls[0][0];
    expect(args.create).toMatchObject({
      user_id: USER_ID,
      sorted_task_id: 't1',
      schedule_note: 'reply to the landlord',
      frequency: 'once',
    });
    expect(JSON.stringify(args)).not.toContain('trust me, use this');
    expect(response.json().task.remindAt).not.toBeNull();
  });

  it('refuses a reminder time in the past', async () => {
    const server = await buildApp();
    const response = await server.inject({
      method: 'PUT',
      url: '/tasks/t1/reminder',
      payload: { remindAt: new Date(Date.now() - 60_000).toISOString() },
    });
    expect(response.statusCode).toBe(400);
    expect(db.reminder.upsert).not.toHaveBeenCalled();
  });

  it('clears a reminder without touching the task', async () => {
    db.sortedTask.findFirst.mockResolvedValue({ id: 't1' });
    db.reminder.deleteMany.mockResolvedValue({ count: 1 });

    const server = await buildApp();
    const response = await server.inject({ method: 'DELETE', url: '/tasks/t1/reminder' });

    expect(response.statusCode).toBe(200);
    expect(db.reminder.deleteMany).toHaveBeenCalledWith(
      expect.objectContaining({ where: { sorted_task_id: 't1', user_id: USER_ID } }),
    );
    expect(db.sortedTask.deleteMany).not.toHaveBeenCalled();
  });
});

describe('the task reminder sweep', () => {
  let db: Record<string, any>;

  beforeEach(async () => {
    db = await prismaMock();
    for (const group of Object.values(db)) {
      if (group && typeof group === 'object') {
        for (const fn of Object.values(group as Record<string, unknown>)) {
          if (typeof fn === 'function' && 'mockReset' in fn) (fn as any).mockReset();
        }
      }
    }
    mockSendPushToUser.mockReset();
    mockSendPushToUser.mockResolvedValue({ configured: true, sent: 1, failed: 0, pruned: 0 });
  });

  const DUE = {
    id: 'r1',
    user_id: USER_ID,
    remind_at: new Date('2026-12-03T10:00:00Z'),
    sorted_task: { id: 't1', text: 'reply to the landlord' },
  };

  it('claims a due reminder once, writes one inbox row and pushes', async () => {
    db.reminder.findMany.mockResolvedValue([DUE]);
    db.reminder.updateMany.mockResolvedValue({ count: 1 });
    db.notification.create.mockResolvedValue({ id: 'n1' });

    const result = await runTaskReminderSweep({ now: new Date('2026-12-03T10:00:30Z') });

    expect(result).toMatchObject({ due: 1, claimed: 1, notified: 1, pushed: 1 });
    expect(db.notification.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          user_id: USER_ID,
          kind: 'task_reminder',
          body: 'reply to the landlord',
          dedupe_key: 'task_reminder:r1:2026-12-03T10:00:00.000Z',
        }),
      }),
    );
    expect(mockSendPushToUser).toHaveBeenCalledWith(
      expect.objectContaining({ userId: USER_ID, kind: 'task_reminder' }),
    );
  });

  it('sends nothing when another process claimed the reminder first', async () => {
    db.reminder.findMany.mockResolvedValue([DUE]);
    db.reminder.updateMany.mockResolvedValue({ count: 0 });

    const result = await runTaskReminderSweep({ now: new Date('2026-12-03T10:00:30Z') });

    expect(result).toMatchObject({ due: 1, claimed: 0, notified: 0, pushed: 0 });
    expect(db.notification.create).not.toHaveBeenCalled();
    expect(mockSendPushToUser).not.toHaveBeenCalled();
  });

  it('keeps the inbox row when the push fails, and does not throw', async () => {
    db.reminder.findMany.mockResolvedValue([DUE]);
    db.reminder.updateMany.mockResolvedValue({ count: 1 });
    db.notification.create.mockResolvedValue({ id: 'n1' });
    mockSendPushToUser.mockRejectedValue(new Error('FCM down'));

    const result = await runTaskReminderSweep({ now: new Date('2026-12-03T10:00:30Z') });

    expect(result).toMatchObject({ claimed: 1, notified: 1, pushed: 0 });
  });

  it('only looks at one-off reminders that are due and unclaimed', async () => {
    db.reminder.findMany.mockResolvedValue([]);
    await runTaskReminderSweep({ now: new Date('2026-12-03T10:00:00Z') });

    expect(db.reminder.findMany.mock.calls[0][0].where).toMatchObject({
      active: true,
      sorted_task_id: { not: null },
      last_reminded_at: null,
    });
  });
});
