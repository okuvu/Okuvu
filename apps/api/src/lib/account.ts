import { randomUUID } from 'node:crypto';
import { prisma } from './prisma.js';

export type LogFn = (obj: Record<string, unknown>, msg: string) => void;

export type DeleteAccountResult =
  | { status: 'ok'; userId: string }
  | { status: 'user_not_found' }
  | { status: 'already_deleted' }
  | { status: 'active_session' };

/**
 * Every table that holds a row belonging to one data subject, in the order it
 * must be ERASEd. Children before parents: Reminder -> Homework, Turn/
 * SessionSummary -> SessionLog, and the whole set -> User.
 *
 * Exported so the test suite can assert the erasure path covers exactly the
 * subject-referencing tables in `packages/prisma/schema.prisma` — the E16-S7
 * probe found nine of them (JournalEntry, TherapistNote, Homework, Reminder,
 * Appointment, ClinicalAccessLog, TherapistClient, UserMemory, InviteToken)
 * plus one the probe itself missed (UserToolPreference) left behind, because
 * the list lived only in this function's body.
 */
export const SUBJECT_TABLES = [
  'governanceLog',
  'reminder',
  // The client's own task list (task sorter). Their words; erased after the
  // reminder rows that point at it, so the ordered deletes never rely on the
  // cascade.
  'sortedTask',
  'userToolPreference',
  'journalEntry',
  'moodLog',
  'emergencyContact',
  'userMemory',
  'engagementProfile',
  'safetyState',
  // Portal P0 — the per-event S3/S4 record the therapist's Safety card reads.
  // Erased with the rest: a flag names a subject and their level, and the
  // therapist-visible record must not outlive the relationship the same way
  // the current-state row doesn't.
  'safetyFlag',
  'clinicalConfig',
  'therapistNote',
  // Working goals (Step 8). Therapist-authored, but they name the subject and
  // carry clinical intent; erased with the therapist's other notes.
  'clientGoal',
  'clinicalAccessLog',
  // The client inbox. Before the rows it refers to, though the ids are plain
  // strings rather than FKs — order here is about intent, not constraints.
  'notification',
  // Library work (Step 1). Worksheet responses and Treasure notes are the
  // client's own writing; they go before `homework` because a response holds a
  // nullable FK to the assignment (ON DELETE SET NULL) and before
  // `treasureCollection`, which a note points at.
  'worksheetResponse',
  // The safety plan (Step 4). Therapist-authored, but it is the subject's own
  // clinical record and names the people they would call — it must not outlive
  // their account any more than the entries beside it.
  'safetyPlan',
  // The recheck queue (Step 4 addendum). It holds a pointer to client writing
  // that was never screened; it must not outlive the writing it points at, and
  // it is erased explicitly as well as by cascade so an operator can see the
  // queue emptied by the same pass that empties the rest.
  'safetyRecheck',
  'treasureNote',
  'treasureCollection',
  // Completion history (Step 6). A child of both Homework and User; erased
  // before `homework` so the ordered deletes never rely on the cascade.
  'homeworkCompletion',
  // Worry time and the exposure ladder (Anxiety & Worry batch, 24 Nov 2026). A
  // parked worry and a ladder rating are the client's own words and numbers; the
  // run rows go before the step they point at.
  'exposureStepRun',
  'exposureStep',
  'worryParked',
  'worryTimeSetting',
  'appointment',
  'inviteToken',
  'therapistClient',
  'homework',
  'turn',
  'sessionSummary',
  'sessionLog',
  'betaConsent',
  'waitlistEntry',
  // Push addresses. Not clinical, but a row naming a handset that belonged to
  // the subject is still theirs: erasing the account must stop it buzzing, and
  // a surviving token would keep delivering the next account's alerts to the
  // same phone.
  'deviceToken',
] as const;

/**
 * Erase one data subject (DPDP Act 2023 §12 — right to erasure).
 *
 * Children of `User` are declared `onDelete: Cascade` in the Prisma schema
 * (migration 20261029120000_deletion_cascade_on_user), but the tombstone row
 * is RETAINED here rather than deleted, so the cascade never fires on this
 * path: the explicit, ordered deletes below are what actually erase the
 * subject's rows. Both halves exist on purpose — the schema constraint means a
 * later hard-delete can't leak a clinical record either.
 *
 * Deliberately NOT erased:
 *  - `AuditEvent` — the append-only, hash-chained governance ledger. Its rows
 *    carry no email, no name and no user id (object is `turn:<uuid>` or
 *    `turn:<sessionId>:<n>`), and rewriting or removing a row breaks
 *    `verifyAuditChain` for every later row (E17-S4). The turn/session ids it
 *    names stop existing with this transaction, so the retained row is an
 *    opaque event, not a link to a person. Retained for legal/forensic
 *    retention.
 *  - the tombstone `User` row itself — kept only as the `deleted_at`-stamped
 *    anchor that stops a re-signup from silently resurrecting the account, and
 *    stripped of every direct identifier (email, full_name, phone_number,
 *    date_of_birth, gender, auth_subject).
 */
export async function deleteAccount(
  authSubject: string,
  log?: { info: LogFn },
): Promise<DeleteAccountResult> {
  const user = await prisma.user.findUnique({
    where: { auth_subject: authSubject },
    select: {
      id: true,
      deleted_at: true,
      email: true,
      phone_number: true,
      auth_subject: true,
    },
  });

  if (!user) {
    return { status: 'user_not_found' };
  }

  if (user.deleted_at) {
    return { status: 'already_deleted' };
  }

  const activeSession = await prisma.sessionLog.findFirst({
    where: { user_id: user.id, session_ended_at: null },
    select: { id: true },
  });

  if (activeSession) {
    return { status: 'active_session' };
  }

  const erased = await prisma.$transaction(
    async (tx) => {
      const counts: Record<string, number> = {};
      const record = (table: string, result: { count: number }) => {
        counts[table] = result.count;
      };

      // Session ids first: GovernanceLog has no FK to "User" (its session_id is
      // a plain string) so it has to be reached through the subject's sessions
      // before those sessions are deleted.
      const sessions = await tx.sessionLog.findMany({
        where: { user_id: user.id },
        select: { id: true },
      });
      const sessionIds = sessions.map((s) => s.id);

      if (sessionIds.length > 0) {
        record(
          'governanceLog',
          await tx.governanceLog.deleteMany({
            where: { session_id: { in: sessionIds } },
          }),
        );
      }

      // Reminder -> Homework is a nullable relation (ON DELETE SET NULL), so
      // reminders must go before the homework they point at: a reminder row is
      // itself the subject's data either way.
      record(
        'reminder',
        await tx.reminder.deleteMany({
          where: {
            OR: [{ user_id: user.id }, { homework: { client_user_id: user.id } }],
          },
        }),
      );
      record(
        'userToolPreference',
        await tx.userToolPreference.deleteMany({ where: { user_id: user.id } }),
      );
      // After the reminders that point at them (the FK cascades, but the
      // ordered deletes are what an operator reads in the audit line).
      record(
        'sortedTask',
        await tx.sortedTask.deleteMany({ where: { user_id: user.id } }),
      );
      record(
        'journalEntry',
        await tx.journalEntry.deleteMany({ where: { user_id: user.id } }),
      );
      record('moodLog', await tx.moodLog.deleteMany({ where: { user_id: user.id } }));
      record(
        'emergencyContact',
        await tx.emergencyContact.deleteMany({ where: { user_id: user.id } }),
      );
      record('userMemory', await tx.userMemory.deleteMany({ where: { user_id: user.id } }));
      record(
        'engagementProfile',
        await tx.engagementProfile.deleteMany({ where: { user_id: user.id } }),
      );
      record('safetyState', await tx.safetyState.deleteMany({ where: { user_id: user.id } }));
      record('safetyFlag', await tx.safetyFlag.deleteMany({ where: { user_id: user.id } }));
      // The recheck queue holds a pointer to writing that was saved while the
      // classifier was down. The cascade from User would take it anyway, but
      // the tombstone is retained on this path, so the cascade never fires —
      // the queue has to be emptied here or an erasure leaves a pointer behind.
      record(
        'safetyRecheck',
        await tx.safetyRecheck.deleteMany({ where: { user_id: user.id } }),
      );
      record(
        'clinicalConfig',
        await tx.clinicalConfig.deleteMany({ where: { user_id: user.id } }),
      );
      record(
        'therapistNote',
        await tx.therapistNote.deleteMany({ where: { client_user_id: user.id } }),
      );
      // Working goals (Step 8): the therapist's own words about this person. They
      // name the client and carry clinical intent, so they go with the rest of
      // the therapist-authored record rather than surviving an erasure request.
      record(
        'clientGoal',
        await tx.clientGoal.deleteMany({ where: { client_user_id: user.id } }),
      );
      record(
        'clinicalAccessLog',
        await tx.clinicalAccessLog.deleteMany({ where: { client_user_id: user.id } }),
      );
      // The client inbox: rows naming what a therapist sent this person. Erased
      // before the homework/appointment rows they point at — the ids are plain
      // strings, so nothing enforces it, but a notification surviving its
      // subject's erasure request would be a plain data-protection failure.
      record(
        'notification',
        await tx.notification.deleteMany({ where: { user_id: user.id } }),
      );
      // Push addresses. Not clinical, but the row says "this handset belongs to
      // this person", and a token that survived erasure would keep delivering to
      // a phone the account no longer owns.
      record(
        'deviceToken',
        await tx.deviceToken.deleteMany({ where: { user_id: user.id } }),
      );
      // Library work (Step 1): a completed worksheet and a Treasure note are
      // the client's own writing, and a response may point at a homework row
      // (ON DELETE SET NULL), so both go before `homework`. Collections go last
      // of the three because notes point at them.
      record(
        'worksheetResponse',
        await tx.worksheetResponse.deleteMany({ where: { user_id: user.id } }),
      );
      record(
        'safetyPlan',
        await tx.safetyPlan.deleteMany({ where: { user_id: user.id } }),
      );
      record(
        'treasureNote',
        await tx.treasureNote.deleteMany({ where: { user_id: user.id } }),
      );
      record(
        'treasureCollection',
        await tx.treasureCollection.deleteMany({ where: { user_id: user.id } }),
      );
      // Completion history (Step 6): one row per "done" tap. A child of both
      // Homework and User, so it goes before the assignment it names.
      record(
        'homeworkCompletion',
        await tx.homeworkCompletion.deleteMany({ where: { client_user_id: user.id } }),
      );
      // Worry time: the parked worries are what the client would have said out
      // loud, and the setting is their daily routine. Run rows first — a run
      // points at a step.
      record(
        'exposureStepRun',
        await tx.exposureStepRun.deleteMany({ where: { client_user_id: user.id } }),
      );
      record(
        'exposureStep',
        await tx.exposureStep.deleteMany({ where: { client_user_id: user.id } }),
      );
      record('worryParked', await tx.worryParked.deleteMany({ where: { user_id: user.id } }));
      record(
        'worryTimeSetting',
        await tx.worryTimeSetting.deleteMany({ where: { user_id: user.id } }),
      );
      record(
        'appointment',
        await tx.appointment.deleteMany({ where: { client_user_id: user.id } }),
      );
      record(
        'inviteToken',
        await tx.inviteToken.deleteMany({ where: { client_user_id: user.id } }),
      );
      record(
        'therapistClient',
        await tx.therapistClient.deleteMany({ where: { client_user_id: user.id } }),
      );
      record('homework', await tx.homework.deleteMany({ where: { client_user_id: user.id } }));

      if (sessionIds.length > 0) {
        record(
          'turn',
          await tx.turn.deleteMany({
            where: { OR: [{ user_id: user.id }, { session_id: { in: sessionIds } }] },
          }),
        );
        record(
          'sessionSummary',
          await tx.sessionSummary.deleteMany({
            where: { OR: [{ user_id: user.id }, { session_id: { in: sessionIds } }] },
          }),
        );
      } else {
        record('turn', await tx.turn.deleteMany({ where: { user_id: user.id } }));
        record(
          'sessionSummary',
          await tx.sessionSummary.deleteMany({ where: { user_id: user.id } }),
        );
      }
      record('sessionLog', await tx.sessionLog.deleteMany({ where: { user_id: user.id } }));

      // Two tables reference the subject by a loosely-typed string rather than
      // by FK. `BetaConsent.user_ref` is documented as a user reference;
      // `WaitlistEntry` is keyed by the email/phone the person typed before
      // they had an account. Only the identifiers actually present are used —
      // an empty value is never turned into `IS NULL`, which would match rows
      // belonging to everybody else.
      const subjectRefs = [user.id, user.email, user.auth_subject].filter(
        (v): v is string => typeof v === 'string' && v.length > 0,
      );
      record(
        'betaConsent',
        await tx.betaConsent.deleteMany({ where: { user_ref: { in: subjectRefs } } }),
      );

      const waitlistIdentifiers = [
        user.email ? { email: user.email } : null,
        user.phone_number ? { phone_number: user.phone_number } : null,
      ].filter((v): v is { email: string } | { phone_number: string } => v !== null);
      if (waitlistIdentifiers.length > 0) {
        record(
          'waitlistEntry',
          await tx.waitlistEntry.deleteMany({ where: { OR: waitlistIdentifiers } }),
        );
      }

      // Tombstone: the row survives so `deleted_at` can answer "this account
      // was deleted"; every identifier on it is destroyed. `phone_number` is
      // NOT NULL in the schema, hence '' rather than null.
      await tx.user.update({
        where: { id: user.id },
        data: {
          phone_number: '',
          email: null,
          full_name: null,
          date_of_birth: null,
          gender: null,
          auth_subject: `deleted-${randomUUID()}`,
          deleted_at: new Date(),
        },
      });

      return counts;
    },
    // Interactive transaction: the default 5s is not enough for a subject with
    // a long chat history (Turn is the big table). 60s keeps a large erasure
    // atomic instead of half-applied.
    { maxWait: 10_000, timeout: 60_000 },
  );

  if (log) {
    log.info({ event: 'account_deleted', user_id: user.id, erased }, 'Account deleted');
  }

  return { status: 'ok', userId: user.id };
}
