/**
 * Safety flags — the per-event record the therapist portal's Safety card
 * reads.
 *
 * `SafetyState` holds only the current state (one row per user, overwritten
 * every turn), so it can answer "how is this client now" and never "what
 * happened, when, and has anyone looked at it". `SafetyFlag` is that record;
 * this module is its only writer.
 *
 * TWO RULES, both clinical:
 *
 * 1. A flag write must never change what the client receives. The S3
 *    grounding card and the S4 crisis card are served by the orchestrator
 *    before and independently of this module. Every function here catches its
 *    own failures, logs them, and returns; none of them throws into a turn.
 * 2. A failed write is retried, not dropped. Attempt one is awaited (a single
 *    insert, no round trip of its own); later attempts run in the background
 *    with a short backoff. The row is idempotent per turn (turn_id is unique),
 *    so a retry after a timeout that actually committed cannot double-count.
 *
 * No message content is ever stored on a flag — the therapist is shown the
 * event, never the conversation.
 *
 * One exception in *reading*, added 24 Nov 2026 on the owner's instruction: the
 * portal resolves a flag's `subject_kind`/`subject_id` pointer and shows the
 * client's own words for the `harm_to_someone` screen, so he can judge that
 * disclosure himself. That is a read of the answer row the therapist would not
 * otherwise have — the client has not shared it — so it is confined to that one
 * screen and it needs the privacy wording to say so. The flag row still stores
 * no text, and no other source shows content.
 */

import { prisma } from './prisma.js';
import { sendSafetyAlertEmail } from './email.js';
import { identityRef } from './log-identity.js';

export type SafetyFlagSource =
  | 's3_grounding'
  | 'crisis_card'
  | 'third_party_crisis'
  | 'medical_emergency'
  /**
   * The owner-approved screen for a client who says they want to hurt someone
   * else (24 Nov 2026). Its own source value rather than `worksheet_answer` so
   * the portal can show the words on the urgent alert: that screen is the one
   * place the clinical owner asked to read what the client wrote, to judge the
   * disclosure himself.
   */
  | 'harm_to_someone'
  // Non-chat surfaces. The client was shown the same help card, and the flag
  // says which screen it came from so the therapist knows where the words were
  // typed — never what they were (Step 4).
  | 'journal_entry'
  | 'worksheet_answer'
  | 'treasure_note'
  | 'mood_log'
  // Worry time (Anxiety & Worry batch, 24 Nov 2026): a parked worry is client
  // text typed outside chat, and the therapist's alert says which screen it came
  // from. Never the words.
  | 'worry_parked'
  /**
   * The read-back in Unhooking from a thought (`POST /worksheets/:id/readback`).
   *
   * Its own source because nothing is saved at that point: the client's thought
   * has been typed but the worksheet is not submitted, so there is no response
   * row to point at. The flag records that a check-in happened, carries no
   * content, and the subject id is derived from the client, the worksheet and
   * the piece so a retry cannot double-count.
   */
  | 'worksheet_readback'
  // The task sorter (Library card `task_sorter`). A task is client-typed free
  // text typed outside chat; the flag says which screen it came from and
  // carries no words.
  | 'sorted_task';

/** Only the two levels a therapist is alerted about. S0–S2 are not flags. */
export type SafetyFlagLevelValue = 'S3' | 'S4';

export interface RecordSafetyFlagParams {
  userId: string;
  /** The turn's classified state. Anything but S3/S4 is not recorded. */
  level: string;
  /** Which deterministic screen the client received. */
  source: SafetyFlagSource;
  sessionId?: string | null;
  turnId?: string | null;
  /** Defaults true; passed explicitly so a future detect-only path can say so. */
  crisisScreenShown?: boolean;
  /**
   * Non-chat writes only: which surface and which row. Chat flags identify
   * themselves by `turnId`; a journal entry, worksheet answer or Treasure note
   * has no Turn, so the unique pair ([subject_kind, subject_id]) is what makes
   * a retried write idempotent instead. No content is ever stored — the pair is
   * a pointer, and the pointer names a row the therapist cannot read.
   */
  subjectKind?: string | null;
  subjectId?: string | null;
  /**
   * The alert is urgent (owner's approval, 24 Nov 2026). Set only for the
   * harm-to-someone screen: the portal pins it to the top of the client's Safety
   * card, marks it in the alert email, and shows the client's own words beside
   * it. Defaults false, so every existing writer is unchanged.
   */
  urgent?: boolean;
}

export interface RecordedSafetyFlag {
  id: string;
  user_id: string;
  level: SafetyFlagLevelValue;
  occurred_at: Date;
  /** Carried so the alert that fires straight after the insert is marked too. */
  urgent: boolean;
  /**
   * Which surface the words came from, so the therapist's email can say "a chat
   * message" or "a worksheet answer" instead of guessing. Optional: a
   * hand-rolled test double has no source column.
   */
  source?: SafetyFlagSource;
}

/** Backoff between write attempts. Attempt 1 is inline; these follow it. */
export const SAFETY_FLAG_RETRY_DELAYS_MS = [250, 1000] as const;

const INSERT_RETRY_DELAYS = SAFETY_FLAG_RETRY_DELAYS_MS;

function isFlagLevel(level: string): level is SafetyFlagLevelValue {
  return level === 'S3' || level === 'S4';
}

/**
 * Prisma's unique-violation code, read structurally rather than by importing
 * the Prisma namespace: the same check has to work against the hand-rolled
 * fake clients the tests use, which throw plain objects.
 */
function isUniqueViolation(err: unknown): boolean {
  return (
    typeof err === 'object' &&
    err !== null &&
    (err as { code?: unknown }).code === 'P2002'
  );
}

async function insertFlag(
  params: RecordSafetyFlagParams,
  level: SafetyFlagLevelValue,
): Promise<RecordedSafetyFlag | null> {
  // A Prisma client generated before this migration has no `safetyFlag`
  // delegate. In compiled code the type makes that impossible; the only way
  // to reach it is a hand-rolled test double, so this is a guard against
  // confusing noise, not a production fallback.
  if (!prisma.safetyFlag) {
    console.warn('[safety-flag] prisma.safetyFlag is unavailable — flag not recorded', {
      level,
      source: params.source,
    });
    return null;
  }
  try {
    const row = await prisma.safetyFlag.create({
      data: {
        user_id: params.userId,
        level,
        source: params.source,
        session_id: params.sessionId ?? null,
        turn_id: params.turnId ?? null,
        crisis_screen_shown: params.crisisScreenShown ?? true,
        subject_kind: params.subjectKind ?? null,
        subject_id: params.subjectId ?? null,
        urgent: params.urgent ?? false,
      },
      select: { id: true, user_id: true, level: true, occurred_at: true, urgent: true, source: true },
    });
    return row as RecordedSafetyFlag;
  } catch (err) {
    // Unique violation on turn_id: an earlier attempt committed and only the
    // response was lost. The flag exists — that is success, not failure.
    if (isUniqueViolation(err)) {
      console.info('[safety-flag] insert collided on turn_id — flag already recorded', {
        userRef: identityRef('c', params.userId),
        source: params.source,
      });
      return null;
    }
    throw err;
  }
}

/**
 * Record an S3/S4 flag for this turn. Never throws; never blocks the reply
 * beyond one insert attempt. Returns the row when it was written inline.
 */
export async function recordSafetyFlag(
  params: RecordSafetyFlagParams,
): Promise<RecordedSafetyFlag | null> {
  if (!isFlagLevel(params.level)) return null;
  const level = params.level;

  try {
    return await insertFlag(params, level);
  } catch (firstError) {
    console.error('[safety-flag] WRITE FAILED — retrying in the background', {
      userRef: identityRef('c', params.userId),
      level,
      source: params.source,
      err: firstError instanceof Error ? firstError.message : String(firstError),
    });

    // Deliberately not awaited: the turn has already been served, and a
    // database that just failed is not made better by holding the response.
    void (async () => {
      for (const delay of INSERT_RETRY_DELAYS) {
        await new Promise((resolve) => setTimeout(resolve, delay));
        try {
          const row = await insertFlag(params, level);
          if (row) {
            console.info('[safety-flag] background retry succeeded', {
              userRef: identityRef('c', params.userId),
              level,
            });
            // The first attempt's alert never fired (there was no row to
            // alert on), so send it now that the flag actually exists.
            void notifyTherapistsOfSafetyFlag(row);
          }
          return;
        } catch (err) {
          console.error('[safety-flag] background retry failed', {
            userRef: identityRef('c', params.userId),
            level,
            err: err instanceof Error ? err.message : String(err),
          });
        }
      }
      console.error('[safety-flag] GAVE UP writing flag after retries', {
        userRef: identityRef('c', params.userId),
        level,
        source: params.source,
      });
    })();

    return null;
  }
}

/**
 * The surface phrase for the therapist's alert email: where the words were
 * typed, never what they were.
 */
export function surfacePhraseFor(source: SafetyFlagSource | undefined): string | undefined {
  switch (source) {
    case 'journal_entry':
      return 'a journal entry';
    case 'worksheet_answer':
      return 'a worksheet answer';
    case 'treasure_note':
      return 'a Treasure Box note';
    case 'mood_log':
      return 'a mood check-in';
    case 'worry_parked':
      return 'a parked worry';
    case 'sorted_task':
      return 'a task in the task sorter';
    case 'worksheet_readback':
      // Deliberately not "a worksheet answer": the client had not saved
      // anything yet, and telling a therapist they had would be wrong.
      return 'a worksheet step';
    case 's3_grounding':
    case 'crisis_card':
    case 'third_party_crisis':
    case 'medical_emergency':
    case 'harm_to_someone':
      return 'a chat message';
    default:
      return undefined;
  }
}

/**
 * Email each therapist assigned to this client. The body carries the client's
 * label, the level, the time and a link — and nothing else. No message text,
 * no summary, no reasoning note: an inbox is less protected than the portal,
 * and this is the one surface that leaves the building.
 *
 * Never throws. A missing BREVO_API_KEY in production makes
 * sendSafetyAlertEmail throw by design (a safety alert must not fail
 * silently), and this function converts that into a loud log rather than a
 * failed turn — the flag row is already the durable record.
 */
export async function notifyTherapistsOfSafetyFlag(flag: {
  user_id: string;
  level: SafetyFlagLevelValue;
  occurred_at: Date;
  /** Absent on a hand-rolled test double; treated as not urgent. */
  urgent?: boolean;
  /** Absent on a hand-rolled test double; the email then says "in OKUVU". */
  source?: SafetyFlagSource;
}): Promise<void> {
  // Logging a failure must not itself fail. `identityRef` hashes a string and
  // throws on anything else, so a flag that reached here without a user id —
  // or a store that answered `undefined` — used to turn a caught error into an
  // unhandled rejection. This function's whole contract is that it never
  // throws: the flag row is the durable record, and an alerting problem is a
  // loud log, not a crashed process.
  const userRef = () => {
    try {
      return identityRef('c', flag.user_id);
    } catch {
      return 'client_unknown';
    }
  };
  const emailRef = (value: string) => {
    try {
      return identityRef('c', value);
    } catch {
      return 'address_unknown';
    }
  };

  try {
    // A store that answers nothing is a store with no assignments. Never let a
    // shape surprise become a throw.
    const assignments =
      (await prisma.therapistClient.findMany({
        where: { client_user_id: flag.user_id, ended_at: null },
        select: {
          client_label: true,
          therapist: { select: { email: true, name: true } },
        },
      })) ?? [];

    if (assignments.length === 0) {
      console.warn('[safety-flag] no active therapist assignment for flagged client', {
        userRef: userRef(),
      });
      return;
    }

    const portalBase = (process.env.THERAPIST_PORTAL_URL || 'https://okuvu.in').replace(/\/+$/, '');
    const link = `${portalBase}/clients/${flag.user_id}#safety`;

    for (const assignment of assignments) {
      const to = assignment.therapist?.email;
      if (!to) continue;
      try {
        await sendSafetyAlertEmail({
          to,
          therapistName: assignment.therapist?.name ?? null,
          clientLabel: assignment.client_label,
          level: flag.level,
          occurredAt: flag.occurred_at,
          link,
          urgent: flag.urgent === true,
          surface: surfacePhraseFor(flag.source),
        });
      } catch (err) {
        console.error('[safety-flag] ALERT EMAIL NOT SENT', {
          clientRef: userRef(),
          toRef: emailRef(to),
          level: flag.level,
          err: err instanceof Error ? err.message : String(err),
        });
      }
    }
  } catch (err) {
    console.error('[safety-flag] alert lookup failed', {
      userRef: userRef(),
      err: err instanceof Error ? err.message : String(err),
    });
  }
}

/**
 * Record and alert in one call — the shape every orchestrator site uses.
 * Awaits the write (one insert), never the email.
 */
export async function flagSafetyEvent(params: RecordSafetyFlagParams): Promise<void> {
  const flag = await recordSafetyFlag(params);
  if (flag) void notifyTherapistsOfSafetyFlag(flag);
}
