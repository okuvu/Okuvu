import { describe, it, expect, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import ClientSharedPage from '@/app/clients/[id]/shared/page';

/**
 * The task sorter's half of the "Shared with me" page.
 *
 * Why this file exists: the section used to render only while the client's
 * switch was on, so with every client on the default (off) the page showed a
 * therapist nothing about the task sorter at all — from the therapist's side the
 * feature appeared not to exist. The section now always renders and states the
 * truth when the switch is off. These tests pin both halves, because either one
 * regressing is silent: dropping the off-state hides the feature again, and
 * dropping the gate shows a board the client never agreed to share.
 *
 * The payload is the exact shape `shared.list` returns (`SharedTaskBoard`).
 */

const server = vi.hoisted(() => ({
  payload: null as null | Record<string, unknown>,
}));

vi.mock('@/trpc/client', () => ({
  trpc: {
    shared: {
      list: {
        useQuery: () => ({ data: server.payload, isLoading: false, error: null }),
      },
    },
    clients: {
      header: {
        useQuery: () => ({ data: { clientLabel: 'Ana', clientCode: 'AG94F0007' } }),
      },
    },
  },
}));

vi.mock('next/navigation', () => ({
  useParams: () => ({ id: 'client-1' }),
}));

vi.mock('next/link', () => ({
  default: ({ href, children }: { href: string; children: React.ReactNode }) => (
    <a href={href}>{children}</a>
  ),
}));

const BOXES = [
  { quadrant: 'do_now', label: 'Do it now' },
  { quadrant: 'delegate', label: 'Delegate / take help' },
  { quadrant: 'plan', label: 'Plan it' },
  { quadrant: 'skip', label: 'Skip it' },
];

function board(shared: boolean) {
  return {
    items: [],
    patterns: [],
    assignments: [],
    moods: [],
    tasks: {
      shared,
      sharedAt: shared ? '2026-12-09T10:00:00.000Z' : null,
      boxes: BOXES.map((box) => ({
        ...box,
        // Task rows come back only while the switch is on, so the off payload
        // carries empty arrays — the same shape the router returns.
        tasks: shared ? [{ id: `t-${box.quadrant}`, text: `Job for ${box.quadrant}`, at: '', reminderAt: null }] : [],
      })),
      unsorted: shared ? [{ id: 'u1', text: 'Ring the clinic', at: '' }] : [],
    },
  };
}

function render(shared: boolean): string {
  server.payload = board(shared);
  return renderToStaticMarkup(<ClientSharedPage />);
}

describe('the task sorter on the Shared with me page', () => {
  it('names the feature even while the client keeps it private', () => {
    const html = render(false);

    expect(html).toContain('data-testid="shared-tasks"');
    expect(html).toContain('Task sorter');
    expect(html).toContain('data-testid="shared-tasks-off"');
  });

  it('shows no box, no task and no count while the switch is off', () => {
    const html = render(false);

    expect(html).not.toContain('data-testid="shared-task-box-do_now"');
    for (const box of BOXES) expect(html).not.toContain(`Job for ${box.quadrant}`);
    expect(html).not.toContain('Written, not sorted yet');
    expect(html).not.toContain('Ring the clinic');
    // Nothing is shared at all in this payload, so the page-wide panel is right
    // to show — the off-state sentence sits above it and explains the task half.
    expect(html).toContain('Nothing is shared right now');
  });

  it('renders the four boxes and the tasks in them once sharing is on', () => {
    const html = render(true);

    expect(html).not.toContain('data-testid="shared-tasks-off"');
    for (const box of BOXES) {
      expect(html).toContain(`data-testid="shared-task-box-${box.quadrant}"`);
      expect(html).toContain(box.label);
      expect(html).toContain(`Job for ${box.quadrant}`);
    }
    expect(html).toContain('Written, not sorted yet');
    expect(html).toContain('Ring the clinic');
    // The board is the only thing shared here, so the page must not also claim
    // that nothing is.
    expect(html).not.toContain('Nothing is shared right now');
  });
});
