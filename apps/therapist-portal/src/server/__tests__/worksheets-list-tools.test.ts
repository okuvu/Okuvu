import { describe, it, expect, vi } from 'vitest';
import type { PrismaClient } from '@okuvu/prisma';
import { appRouter } from '../routers/_app';

/**
 * `worksheets.list` is the therapist's picker. It has two jobs and the difference
 * between them is one argument:
 *
 *  - the worksheets browse page lists worksheets, because only a worksheet has a
 *    body to preview;
 *  - the homework picker lists worksheets *and* the Library's own screens (the
 *    Task sorter), because a therapist can assign one and the app opens it from
 *    the assignment.
 *
 * Before this, the Task sorter was assignable by the server and absent from the
 * picker, which was reported as the feature not being in the portal at all.
 */

const THERAPIST = { id: 'th_1', email: 'therapist@okuvu.dev', name: 'Dr. Therapist' };

const WORKSHEET_ROW = {
  tool_id: 'ws_mood_check',
  label: 'Mood check',
  summary: null,
  section: 'notice_and_name',
  therapy_modality: 'cbt',
  therapist_note: null,
  access_mode: 'open',
  load_level: 'light',
  est_minutes: 5,
  status: 'approved',
  care_plans: ['all'],
  sensitive_check: false,
  approved_at: new Date('2026-11-24T00:00:00Z'),
  content_en: { fields: [], sections: [] },
  content_hi: null,
  kind: 'worksheet',
};

const TOOL_ROW = {
  tool_id: 'task_sorter',
  label: 'Task sorter',
  summary: null,
  section: 'do_what_matters',
  therapy_modality: null,
  therapist_note: null,
  access_mode: 'open',
  load_level: 'light',
  est_minutes: null,
  status: 'approved',
  care_plans: [],
  sensitive_check: false,
  approved_at: new Date('2026-12-03T00:00:00Z'),
  content_en: null,
  content_hi: null,
  kind: 'tool',
};

function buildPrisma(rows: unknown[]) {
  return {
    therapist: { findUnique: vi.fn().mockResolvedValue(THERAPIST) },
    toolRegistryEntry: { findMany: vi.fn().mockResolvedValue(rows) },
  } as unknown as PrismaClient;
}

function callerFor(prisma: PrismaClient) {
  return appRouter.createCaller({
    session: { user: { id: THERAPIST.id, email: THERAPIST.email, name: THERAPIST.name } },
    prisma,
    headers: new Headers(),
  });
}

describe('worksheets.list — the homework picker can see the Library tools', () => {
  it('asks the database for worksheets only when no argument is given', async () => {
    const prisma = buildPrisma([WORKSHEET_ROW]);
    await callerFor(prisma).worksheets.list();

    const where = vi.mocked(prisma.toolRegistryEntry.findMany).mock.calls[0][0]?.where;
    expect(where).toEqual({ kind: { in: ['worksheet'] }, status: { not: 'placeholder' } });
  });

  it('asks for worksheets and tools when the picker opts in', async () => {
    const prisma = buildPrisma([WORKSHEET_ROW, TOOL_ROW]);
    const rows = await callerFor(prisma).worksheets.list({ includeTools: true });

    const where = vi.mocked(prisma.toolRegistryEntry.findMany).mock.calls[0][0]?.where;
    expect(where).toEqual({
      kind: { in: ['worksheet', 'tool'] },
      status: { not: 'placeholder' },
    });

    // The Task sorter arrives as an assignable row and says what it is, so the
    // page can leave out the worksheet-only affordances (Preview, Add to a set).
    const sorter = rows.find((row) => row.toolId === 'task_sorter');
    expect(sorter).toMatchObject({
      toolId: 'task_sorter',
      label: 'Task sorter',
      kind: 'tool',
      status: 'approved',
      accessMode: 'open',
    });
  });
});
