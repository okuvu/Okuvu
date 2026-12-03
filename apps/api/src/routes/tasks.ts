import { FastifyInstance } from 'fastify';
import { verifyCognitoJWT } from '../middleware/auth.js';
import { prisma } from '../lib/prisma.js';
import { checkClientText } from '../lib/safety-check.js';
import { flagSafetyEvent } from '../lib/safety-flags.js';
import { enqueueSafetyRecheck } from '../lib/safety-recheck.js';
import {
  MAX_TASK_LENGTH,
  clearTaskReminder,
  createTask,
  deleteTask,
  findOwnedTask,
  isTaskQuadrant,
  listTasks,
  moveTask,
  reminderRangeError,
  setTaskReminder,
  setTaskSorterShared,
  taskSorterShareState,
  updateTaskText,
  type TaskQuadrant,
} from '../lib/tasks.js';
import { recordAuditEvent } from '../lib/audit-log.js';

/**
 * The task sorter (Library card `task_sorter`).
 *
 * Transport only: body validation and status codes. The rules are in
 * `lib/tasks.ts`, and the safety check is the same one the journal runs —
 * a task list is client-typed free text, so a crisis typed into it must produce
 * the help card and the therapist's flag exactly as chat does, rather than
 * being saved quietly because it is "only a to-do".
 *
 * A task id that is not the caller's answers 404 for both read and write, the
 * same as an unknown id: a 403 would confirm the row exists.
 */
export async function tasksRoute(app: FastifyInstance): Promise<void> {
  async function callerId(uid: string): Promise<string | null> {
    const user = await prisma.user.findUnique({
      where: { auth_subject: uid },
      select: { id: true },
    });
    return user?.id ?? null;
  }

  app.get('/tasks', {
    preHandler: [verifyCognitoJWT],
    handler: async (request, reply) => {
      const userId = await callerId(request.user.uid);
      if (!userId) {
        return reply.status(401).send({ error: { code: 'UNAUTHORIZED', message: 'User not found' } });
      }
      // `shared` travels with the list so the switch on screen is the server's
      // answer, not a local guess. Additive: an older build ignores both keys.
      const [tasks, share] = await Promise.all([
        listTasks(userId),
        taskSorterShareState(userId),
      ]);
      return reply.send({ tasks, shared: share.shared, sharedAt: share.sharedAt });
    },
  });

  // The sorter's one sharing switch (owner's request, 3 Dec 2026).
  //
  // Its own route rather than a `kind` on `/sharing`: that route is one row per
  // switch and this is one switch for a feature that keeps gaining rows. The
  // portal's read is gated on the same column, so turning this off removes the
  // boxes from the therapist's next read with no cleanup step.
  app.post<{ Body: { shared?: unknown } }>('/tasks/share', {
    preHandler: [verifyCognitoJWT],
    handler: async (request, reply) => {
      const userId = await callerId(request.user.uid);
      if (!userId) {
        return reply.status(401).send({ error: { code: 'UNAUTHORIZED', message: 'User not found' } });
      }

      const shared = request.body?.shared;
      if (typeof shared !== 'boolean') {
        return reply.status(400).send({
          error: { code: 'INVALID_SHARED', message: 'shared must be true or false' },
        });
      }

      const state = await setTaskSorterShared(userId, shared);
      if (!state) {
        return reply.status(401).send({ error: { code: 'UNAUTHORIZED', message: 'User not found' } });
      }

      // Metadata only: the event names the surface and the decision, never the
      // tasks. Best-effort, like every other share record — a failed audit
      // append must not fail the client's switch.
      try {
        await recordAuditEvent({
          actor: 'client',
          action: shared ? 'SHARE_ENABLED' : 'SHARE_STOPPED',
          object: 'task_sorter',
          detail: { shared, surface: 'task_sorter' },
        });
      } catch (err) {
        request.log.error(
          { event: 'share_audit_failed', kind: 'task_sorter', err: err instanceof Error ? err.message : String(err) },
          'Share event not recorded',
        );
      }

      request.log.info(
        { event: 'task_sorter_share_changed', user_id: userId, shared },
        'Task sorter share changed',
      );

      return reply.send({ shared: state.shared, sharedAt: state.sharedAt });
    },
  });

  app.post<{ Body: { text?: unknown } }>('/tasks', {
    preHandler: [verifyCognitoJWT],
    handler: async (request, reply) => {
      const userId = await callerId(request.user.uid);
      if (!userId) {
        return reply.status(401).send({ error: { code: 'UNAUTHORIZED', message: 'User not found' } });
      }

      const raw = request.body?.text;
      const text = typeof raw === 'string' ? raw.trim() : '';
      if (text.length === 0) {
        return reply
          .status(400)
          .send({ error: { code: 'EMPTY_TASK', message: 'Write the task first.' } });
      }
      if (text.length > MAX_TASK_LENGTH) {
        return reply.status(400).send({
          error: {
            code: 'TASK_TOO_LONG',
            message: `A task can be at most ${MAX_TASK_LENGTH} characters.`,
          },
        });
      }

      // Screened BEFORE the insert for the answer, saved either way: showing
      // help is never a reason to throw away what the client wrote.
      const safety = await checkClientText(text);

      const task = await createTask(userId, text);

      if (safety.flagged) {
        await flagSafetyEvent({
          userId,
          level: safety.level,
          source: 'sorted_task',
          subjectKind: 'sorted_task',
          subjectId: task.id,
        });
      } else if (safety.recheck) {
        await enqueueSafetyRecheck({
          userId,
          surface: 'sorted_task',
          subjectId: task.id,
        });
      }

      request.log.info(
        {
          event: 'sorted_task_created',
          user_id: userId,
          safety_level: safety.level,
          safety_flagged: safety.flagged,
          safety_reason: safety.reason,
        },
        'Sorted task created',
      );

      return reply.code(201).send({
        task,
        safety: { showHelp: safety.showHelp, helpOffer: safety.helpOffer },
      });
    },
  });

  app.patch<{ Params: { id: string }; Body: { text?: unknown; quadrant?: unknown } }>(
    '/tasks/:id',
    {
      preHandler: [verifyCognitoJWT],
      handler: async (request, reply) => {
        const userId = await callerId(request.user.uid);
        if (!userId) {
          return reply
            .status(401)
            .send({ error: { code: 'UNAUTHORIZED', message: 'User not found' } });
        }

        const body = request.body ?? {};
        const hasText = body.text !== undefined;
        const hasQuadrant = body.quadrant !== undefined;
        if (!hasText && !hasQuadrant) {
          return reply
            .status(400)
            .send({ error: { code: 'NOTHING_TO_UPDATE', message: 'Send text or quadrant.' } });
        }

        let text: string | null = null;
        if (hasText) {
          text = typeof body.text === 'string' ? body.text.trim() : '';
          if (text.length === 0) {
            return reply
              .status(400)
              .send({ error: { code: 'EMPTY_TASK', message: 'Write the task first.' } });
          }
          if (text.length > MAX_TASK_LENGTH) {
            return reply.status(400).send({
              error: {
                code: 'TASK_TOO_LONG',
                message: `A task can be at most ${MAX_TASK_LENGTH} characters.`,
              },
            });
          }
        }

        let quadrant: TaskQuadrant | null | undefined;
        if (hasQuadrant) {
          if (body.quadrant !== null && !isTaskQuadrant(body.quadrant)) {
            return reply.status(400).send({
              error: { code: 'INVALID_QUADRANT', message: 'Unknown box.' },
            });
          }
          quadrant = body.quadrant as TaskQuadrant | null;
        }

        // Edited text is new client free text, so it is screened again. Moving
        // a card between boxes is not, and must not wait on a classifier.
        let safety: { showHelp: boolean; helpOffer: boolean } | null = null;

        if (text !== null) {
          const checked = await checkClientText(text);
          const saved = await updateTaskText(userId, request.params.id, text);
          if (!saved) {
            return reply.status(404).send({ error: { code: 'NOT_FOUND', message: 'Not found' } });
          }
          if (checked.flagged) {
            await flagSafetyEvent({
              userId,
              level: checked.level,
              source: 'sorted_task',
              subjectKind: 'sorted_task',
              subjectId: saved.id,
            });
          } else if (checked.recheck) {
            await enqueueSafetyRecheck({
              userId,
              surface: 'sorted_task',
              subjectId: saved.id,
            });
          }
          safety = { showHelp: checked.showHelp, helpOffer: checked.helpOffer };
        }

        const task =
          quadrant !== undefined ? await moveTask(userId, request.params.id, quadrant) : await findOwnedTask(userId, request.params.id);

        if (!task) {
          return reply.status(404).send({ error: { code: 'NOT_FOUND', message: 'Not found' } });
        }

        return reply.send({ task, ...(safety ? { safety } : {}) });
      },
    },
  );

  app.delete<{ Params: { id: string } }>('/tasks/:id', {
    preHandler: [verifyCognitoJWT],
    handler: async (request, reply) => {
      const userId = await callerId(request.user.uid);
      if (!userId) {
        return reply.status(401).send({ error: { code: 'UNAUTHORIZED', message: 'User not found' } });
      }
      const deleted = await deleteTask(userId, request.params.id);
      if (!deleted) {
        return reply.status(404).send({ error: { code: 'NOT_FOUND', message: 'Not found' } });
      }
      return reply.send({ deleted: true });
    },
  });

  app.put<{ Params: { id: string }; Body: { remindAt?: unknown } }>(
    '/tasks/:id/reminder',
    {
      preHandler: [verifyCognitoJWT],
      handler: async (request, reply) => {
        const userId = await callerId(request.user.uid);
        if (!userId) {
          return reply
            .status(401)
            .send({ error: { code: 'UNAUTHORIZED', message: 'User not found' } });
        }

        const raw = request.body?.remindAt;
        const remindAt = typeof raw === 'string' ? new Date(raw) : new Date(Number.NaN);
        if (Number.isNaN(remindAt.getTime())) {
          return reply
            .status(400)
            .send({ error: { code: 'INVALID_REMIND_AT', message: 'Pick a date and time.' } });
        }
        const rangeError = reminderRangeError(remindAt);
        if (rangeError) {
          return reply.status(400).send({ error: { code: 'REMIND_AT_OUT_OF_RANGE', message: rangeError } });
        }

        const task = await setTaskReminder(userId, request.params.id, remindAt);
        if (!task) {
          return reply.status(404).send({ error: { code: 'NOT_FOUND', message: 'Not found' } });
        }
        return reply.send({ task });
      },
    },
  );

  app.delete<{ Params: { id: string } }>('/tasks/:id/reminder', {
    preHandler: [verifyCognitoJWT],
    handler: async (request, reply) => {
      const userId = await callerId(request.user.uid);
      if (!userId) {
        return reply.status(401).send({ error: { code: 'UNAUTHORIZED', message: 'User not found' } });
      }
      const task = await clearTaskReminder(userId, request.params.id);
      if (!task) {
        return reply.status(404).send({ error: { code: 'NOT_FOUND', message: 'Not found' } });
      }
      return reply.send({ task });
    },
  });
}
