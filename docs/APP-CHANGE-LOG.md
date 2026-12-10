# App Change Log — Rajwant's working list

Plain-language record of every change requested in this round. One row per change.
Nothing gets deployed until the list is finished; then everything is deployed together.

| S.No | What changes for you (user view) | Code / Git change needed | Status |
|------|----------------------------------|--------------------------|--------|
| 1 | The "Your space is ready / Let's begin" welcome page was showing every time the app opened. Now it shows only on the first launch. After you tap "Let's begin" once, later opens go straight to the home page. | Branch `feat/app-change-round-1`. Tapping "Let's begin" now saves a "welcome seen" flag on the phone (`lib/src/features/intake/cold_start_screen.dart`). Two tests added: `test/features/intake/onboarding_provider_test.dart` (flag survives an app restart) and a new case in `test/features/intake/cold_start_screen_test.dart`. 6 tests pass. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 2 | On the Breathe screen you only had Box breathing. Now the screen shows all four techniques your therapist portal offers — Box breathing (still the one that opens first), Guided breathing, Physiological sigh, and Extended exhale — and you tap one to switch. Each technique keeps its own Slower / Standard / Faster setting, so changing the pace of one doesn't change the others. If your therapist assigned you a technique, that one is marked "from your therapist". **This one has a server piece**: the app now asks the server for each technique's saved pace, so the server must be released together with the app. | Same branch `feat/app-change-round-1`. `apps/mobile/lib/src/features/home/breathing_screen.dart`: the exercise chooser is now always shown with all four exercises (was: box breathing plus whatever was assigned); per-exercise pace is held per tool instead of one global default; the card container is scrollable because the always-on chooser took vertical space. `apps/mobile/lib/src/features/home/providers/today_card_provider.dart` parses the new `toolPacePresets`. `apps/api/src/lib/today-card.ts` + `packages/shared-types/index.ts` now return every saved pace (the query already loaded them; only box breathing's was exposed). Tests: `test/features/home/breathing_screen_test.dart` rewritten to 7 cases (all four listed, switching plays the right exercise, each exercise reads back its own saved pace, pace change PATCHes the right tool, assigned technique marked, assigned grounding kept without a pace picker) — 7 of 7 pass; `apps/api` `users-today-and-tool-preference.test.ts` 14 of 14 pass, `quote-of-day.test.ts` 17 of 17; `flutter analyze` clean on the touched files, `tsc --noEmit` clean, full app suite 268 of 268 pass. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 3 | The chat screen promised "Your conversation will be saved" but there was no way to read anything back. Now there is a small history (clock) icon at the top of the chat screen, and it opens **Past conversations** — every chat you have finished, newest first, with its date, how many messages it holds, and the first thing you said. Tap one and you read the whole conversation back. The end-of-session message now also says where to find it. A saved conversation opens read-only, with a "Start a new conversation" button — you cannot type into an old one, because that would need the safety checks to treat a finished conversation as live again. **This one has a server piece**: two new server endpoints read the saved chats, so the server must be released together with the app. | Same branch `feat/app-change-round-1`. Server: `apps/api/src/routes/sessions.ts` gains `GET /sessions` (list, this user only, sessions that actually hold messages, 50 max) and `GET /sessions/:id` (transcript; owner-scoped `findFirst`, so another user's id is a 404 rather than a readable conversation). `packages/shared-types/index.ts` gains `PastSessionSummary` / `SessionTranscriptTurn` / `SessionTranscript`. App: new `lib/src/features/history/{past_session,history_provider,session_history_screen,session_transcript_screen}.dart`; routes `/history` and `/history/:id` in `lib/src/router/router.dart`; chat screen gains the history icon (`context.push`, so back returns to the live chat) and the dialog copy now names the destination. Nothing new is stored — `SessionLog` and `Turn` rows were already being written on every turn; this change is the missing read path. Tests: `apps/api/src/__tests__/sessions-history.test.ts` 13 of 13 (list shape, owner scoping, preview flattening + truncation, blank preview, unclosed session still listed, message count from stored rows, bad limit 400, 401, transcript, other-user 404); mobile `test/features/history/` 12 of 12. Full API suite 1659 of 1659, full app suite 280 of 280, `tsc --noEmit` and `flutter analyze` clean. Query shapes typechecked against a freshly generated Prisma client; no database on this host, so the SQL itself was not run. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 4 | On the Journal page, Save only came alive once you had picked a feeling (and its strength). Now you can write and save with no mood at all — the mood and strength questions are marked "(optional)", and the strength dots start empty instead of pretending you already chose "1". If you do pick a mood, the strength is still yours to set, and nothing is invented on your behalf: an entry with no mood is stored as "no mood", not quietly filed under "Other". The Journal history shows those entries with just their words. **This one has a server piece and a database change**: the server now accepts a word-only entry, and the entries table allows a blank mood, so the server release carries a database migration that must run before the new app is used. | Same branch `feat/app-change-round-1`. App: `journal_provider.dart` — `isValid` is content-only, `intensity` defaults to 0 ("not answered") and the save payload omits `emotion`/`intensity` unless picked; a server error message is now shown instead of a generic one. `journal_screen.dart` — both section labels gain "(optional)"; no dot is pre-filled. `journal_entry.dart` and `journal_list_screen.dart` — mood/intensity nullable, so the chip and dots render only when recorded. Server: `routes/journal.ts` validates each field only when present, adds `INTENSITY_WITHOUT_EMOTION` for a strength with no feeling; `shared-types` `CreateJournalEntryBody` fields optional, `JournalEntryView` nullable. DB: `packages/prisma/schema.prisma` `emotion String?` / `intensity Int?` plus migration `20261103120000_journal_entry_optional_mood` (two `DROP NOT NULL`s; no backfill — a blank is a real answer and must not be guessed into 'other'/1). Tests: `journal.test.ts` 37 of 37 (new group: words-only 201, explicit nulls, blank still 400, unknown emotion still 400, emotion-without-intensity 201); mobile `test/features/journal/` 38 of 38 (Save enabled with no mood, payload carries no emotion/intensity key, null-mood history row, empty dots at start). Full API suite 1681 of 1681, full app suite 287 of 287, `tsc --noEmit` and `flutter analyze` clean. The migration was not executed — no Postgres on this host. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 5 | "Get a prompt" did nothing. Two things were wrong: the button asked an AI model to invent a sentence on every tap, and the app gave up after 10 seconds and showed nothing at all when that was slow or failed — and it never reached the server once in a month of logs. Now there is a real, fixed library of 52 prompts grouped by feeling (Anxious, Sad, Angry, Overwhelmed, Numb, Calm, Hopeful, Other, plus 12 for no feeling picked). Tap "Get a prompt" and a sentence from that library appears **in the journal text box**, ready to write under; it is added after anything you already typed, never over it, and a single "Undo" takes it back out. It answers even with no network, because the app carries a small copy of the general prompts. The AI-written prompts stay switched off for this button: the library is what Dr Goswami reviewed, and she approved all 52 on 3 November 2026 ("All prompts approved. Add to repository."). **This one has a server piece**: the app reads the library from the server. | Same branch `feat/app-change-round-1`. Server: new `apps/api/src/agents/journal-prompt/prompt-library.ts` — 52 entries with stable ids, grouped by mood, library version `1.0.0`, and a `JOURNAL_PROMPT_CLINICAL_REVIEW` record naming the reviewer; `validatePromptLibrary()` fails closed on duplicate ids/text, empty groups, paragraphs, or any diagnosis/medication/crisis term, and `promptsForEmotion()` returns the picked group plus the general pool (unknown mood → general pool, never empty). New `GET /journal/prompts` in `routes/journal.ts` — authenticated, no model call, no budget gate; serves 503 rather than a library that fails its own rules. `POST /journal/prompt` (the model path, E17-S6 budget test) is left untouched and unadvertised. App: new `journal_prompt_service.dart` (session-cached pools per mood, 6s request cap, no-repeat pick, 8-prompt offline floor); `journal_screen.dart` inserts the prompt into the field with a snackbar + Undo, replacing the old tap-the-suggestion chip and the silent `catch (_)`. Tests: `apps/api/src/__tests__/journal-prompt-library.test.ts` 18 of 18 (validator passes the real list; rejects duplicate id, duplicate sentence, diagnosis term, empty group, multi-sentence text; ordering and seed behaviour; route 200 / filter by mood / unknown mood / 401; no model call); mobile 3 prompt tests (prompt lands in the field, appends + Undo, still answers when the request fails). Full API suite 1681 of 1681, full app suite 287 of 287, `tsc --noEmit` and `flutter analyze` clean. Clinical review email sent to Dr Shubhangi Goswami (cc Rajwant) on 3 Nov 2026, message id `1a1a081322a9bb6b`, listing all 52 prompts by id for approve/edit/reject. **Approved in writing** the same day at 12:28 UTC, message id `1a1a16246ae223c3`: "All prompts approved. Add to repository." `JOURNAL_PROMPT_CLINICAL_REVIEW` in `prompt-library.ts` now carries the reviewer, version `1.0.0` and the approval date — editing any prompt requires a new version and a fresh approval, so an edit can never spend the old one silently. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 6 | Tapping a feeling on the Journal page did nothing you could see. The button was actually receiving your tap all along — what it wasn't doing was showing you: the chip changed by about one shade out of 255, so on a phone it looked dead. Now the feeling you pick gets a violet outline, a tick inside it, and bolder text, and the phone gives a small vibration as you tap. Tapping the same feeling a second time un-picks it, and a "Clear" link appears next to the question once something is picked. The strength dots are also twice the size to hit, because 24-pixel circles are below what a thumb can reliably land on. Nothing here changes what gets saved — it changes whether you can tell you've been heard. | Same branch `feat/app-change-round-1`, commit `adcbfd6`. `journal_screen.dart`: chip is `Semantics(button, selected)` + `HitTestBehavior.opaque` + 48px minimum height, selected state = 2px `AppColors.violet` border + `LucideIcons.check` + w700 label, unselected = hairline border + 50%-alpha tint (was 100%-vs-50% of the same tint, i.e. a ~1.7% pixel delta measured from two rendered goldens: fill `252,243,237` → `251,240,220`); `HapticFeedback.selectionClick()` on chips and dots; intensity dots wrapped in 48×48 `SizedBox` around the existing 24px circle; `Clear` TextButton (`journal_clear_mood_button`) rendered only when a mood is set. `journal_provider.dart`: new `toggleEmotion()` (same chip twice clears, and clears intensity with it) and `clearMood()`; `setEmotion()` kept. No server or database change. Tests: the old `tapping an emotion chip highlights it` asserted only that the label was still on screen — which is exactly why a screen with no feedback passed it — replaced by 6 widget tests (state + tick + 2px violet border, second tap clears both, switching mood moves the tick, Clear appears/disappears, every chip and dot ≥48px, typing keeps the mood) and 4 provider tests (toggle, toggle clears strength, switching keeps strength, clearMood keeps writing). Journal suite 47 of 47, full app suite 296 of 296, `flutter analyze` clean on the touched files. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 7 | The home page greeted you as "S" while Settings › Profile showed "Shubha G" — two different names, and editing the name in Profile changed nothing on the home page. Now the greeting uses the name from your Profile: it says "Good evening, Shubha" for the name "Shubha G", and a name you save in Profile appears on the home page straight away, with no need to restart the app. The short name you chose at the very start is now only used for people who have no name saved in Profile at all. No server or database change — the app was reading the right name on one screen and the wrong one on the other. | Same branch `feat/app-change-round-1`. `apps/mobile/lib/src/features/home/home_screen.dart`: the greeting reads the Profile name (`profileInfoProvider`) as its source and only falls back to `displayAbbreviation` from `/users/me/today` when the profile name is empty — previously the abbreviation was the only source. `apps/mobile/lib/src/features/settings/profile_provider.dart`: new pure `greetingFirstName()` helper (first word, trimmed; null when empty); `ProfileSaveNotifier.save()` now invalidates `profileInfoProvider` and `todayCardProvider` after a successful PATCH, because both cache and the greeting would otherwise keep the old name until a restart. New `test/features/settings/profile_name_sync_test.dart` — 5 tests: first-word extraction, empty/blank/null → null, profile name wins over the abbreviation, fallback to abbreviation when no profile name, and save success drops both caches and refetches (`profileGets`/`todayGets` both increase). Ran: 21 of 21 across `home_screen_test.dart` + `profile_screen_test.dart` + the new file; full app suite 301 of 301; `flutter analyze` clean on the three touched files. Known test-shape gap: a single widget test that pumps Home and saves through the notifier never settled in this harness, so the same ground is covered by two narrower tests (greeting renders from the profile provider; save invalidates both providers) rather than one end-to-end one. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 8 | You said nothing in Settings was saving. I went to the server's own records and found two different truths, so here is both. **(a) Emergency Contact was genuinely never saved.** Every attempt answered with an error on the server side — it could not encrypt the name and number, because the security key it needs was never installed on the server and it was never given permission to fetch one. That is now fixed at the source, and it needs more than an app release (see the detail column). **(b) The other switches were lying to you.** Voice, Quote of the Day, Language and the Notifications switches moved the moment you touched them, sent the save in the background, and threw the result away — so a save the server refused looked exactly like one it accepted, until you reopened the app and found the old value. Now each of those waits for the server to answer, and if it refuses, the switch goes back where it was and a message says "Couldn't save … Please try again." **(c) The Profile name was actually saving.** The server stored it twice on 2 November. It looked broken only because the home page greeted you as "S" — that was row 7, already fixed. **Also found, not yet explained:** on 2 November the app's consent screen tried to save twice and the server refused both times with an error. I cannot tell which app build sent them, so I have not changed code on a guess — this is the one open item in this row. | Same branch `feat/app-change-round-1`, commit `cf3d6ed`. **Infrastructure** (`infrastructure/aws/evia-beta/`): `secrets.tf` creates the missing `evia-beta/emergency-contact-key` secret (32 random bytes, base64, encrypted with the secrets key); `iam.tf` adds `ReadEmergencyContactKey` (secretsmanager:GetSecretValue/DescribeSecret on that secret) and `DecryptEmergencyContactKey` (kms:Decrypt on the secrets CMK) to the api task role, which previously had no secret read at all; `ecs.tf` sets `AWS_SECRETS_PREFIX=evia-beta` because without it `resolveSecretId()` asks for the bare name `emergency-contact-key`, which does not exist. `terraform validate` clean; targeted plan **3 to add, 0 to change, 0 to destroy**. **App**: new `lib/src/features/settings/settings_save_feedback.dart`; `voice_settings_notifier.dart`, `quote_of_day_notifier.dart`, `language_notifier.dart`, `notification_settings_notifier.dart` now `await` the PATCH and return `bool`, reverting state on any error (the `unawaited(...)` fire-and-forget helpers are gone); `widgets/voice_toggle.dart`, `widgets/quote_of_day_toggle.dart`, `notifications_screen.dart`, `language_screen.dart` surface the failure as a SnackBar; `emergency_contact_notifier.dart` keeps 4xx messages and replaces a 5xx with user-facing copy. **Deploy note: this row is app + api task definition + IAM + a new secret, so it is a full stack release, not app-only.** Tests: new `test/features/settings/settings_save_failure_test.dart` — 6 cases (voice / quote / language / notifications each revert and return false on 5xx, a 200 keeps the new value, and a failed notification toggle shows the message and falls back). Full app suite **307 of 307**; API `settings.test.ts` **32 of 32**; `flutter analyze` clean. **The AWS half is APPLIED AND PROVEN, 3 Nov 2026 18:24–18:29 UTC** — not through Terraform (that file is still on an unmerged branch, so the pipeline never applied it) but by running the same three changes directly against the beta account: secret `evia-beta/emergency-contact-key` created (32 bytes, encrypted with `alias/evia-beta-secrets`), `ReadEmergencyContactKey` + `DecryptEmergencyContactKey` added to the `evia-beta-api-task` inline policy (the policy held no secretsmanager statement at all before), and `AWS_SECRETS_PREFIX=evia-beta` added to a new api task definition `:66` (same image `d0a00f5a859f`; rollout COMPLETED, one task running, `/health` answers 200). Proof taken inside a real api container with the real task role on that revision, not on this host: `getEncryptionKey()` read the secret (`bytes=32`), then `encrypt`→`decrypt` of `9876543210` round-tripped true. Before the change the same save logged `AccessDeniedException … secretsmanager:GetSecretValue on resource: emergency-contact-key` three times at 18:18 UTC. Still unproven: the HTTP path from the phone — that needs the new APK, and the first evidence will be a 200 on `PATCH /settings/emergency-contact` in the api log. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 9 | The Emergency Contact phone box now takes a plain 10-digit number — no +91, no country code, no spaces needed. Type `9876543210`, tap Save, and it saves. If what you type is not exactly 10 digits (for example `+919876543210`), the box says "Enter a 10-digit phone number (e.g. 9876543210)" instead of sending something the server will refuse. The reason nothing was saving before was the missing security key on the server (row 8), not the number format — the number never got that far. | Branch `feat/app-change-round-2`. Server: `apps/api/src/lib/emergency-contact.ts` — `PHONE_REGEX` is now `^\d{10}$` (was E.164 `^\+[1-9]\d{6,14}$`), new `normalizePhone()` strips spaces/dashes/dots/brackets before validating, and the stripped value is what gets encrypted and stored; the advertised copy lives in `PHONE_HINT` and `routes/settings.ts` uses it so the two can't drift. App: `apps/mobile/lib/src/features/settings/emergency_contact_screen.dart` — digits-only field, number keyboard, hint "10-digit number", validation `^\d{10}$`, normalised value sent in the PATCH. No database change; a previously stored E.164 value is still read back fine. Tests: `apps/api` `emergency-contact.test.ts` **20 of 20** (new: `98765 43210` stored as `9876543210`; `+919876543210` → 400 with the ten-digit message), mobile `emergency_contact_screen_test.dart` **7 of 7** (new: 10-digit saves and the PATCH body is exactly `{name, phone: '9876543210'}`; country-code number shows the inline error instead of saving). `tsc --noEmit` clean on `apps/api`. Deliberately not doing yet: country codes, `+91` prefixing, or any validation past length. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 10 | The exercise list is no longer four rows of buttons taking half the screen — it is one drop-down at the top, so the breathing guide is fully visible. Next to it there is a small (i). Tap it and the technique you have selected is explained in plain words: what it is, how to do it, and why it is taught — the thing you would normally have to remember from a session. **This copy is written but NOT live**: Dr Goswami has been sent the four explanations on 4 November and the app keeps the text behind that review until she answers. | Branch `feat/app-change-round-2`. App: `apps/mobile/lib/src/features/home/breathing_screen.dart` — the `Wrap` of `ChoiceChip`s is replaced by a `DropdownButtonFormField` (label "Exercise", key `breathing_exercise_dropdown`) plus an info `IconButton` (key `breathing_explain_button`) that opens a scrollable bottom sheet of headings and paragraphs. New `apps/mobile/lib/src/features/home/breathing_content.dart` holds the four scripts as data (`BreathingTechnique` / `BreathingSection`), the pause/break strings, and `BreathingCopyReview` naming the reviewer, version 1.0.0, the send date and Gmail id `1a1a2c3077d1bc02` — editing a paragraph without a new review is visible in the file. A therapist-assigned tool that is not a breathing exercise (grounding) appears in the same drop-down and its explanation is the portal's own line for it. Tests: `test/features/home/breathing_screen_test.dart` rewritten to 8 cases — every technique listed once in the drop-down, no `SegmentedButton` anywhere, switching plays the chosen exercise, a saved non-standard pace is ignored, the (i) opens the right script (and `find.textContaining('Four equal parts')` proves it is the box-breathing text), the script follows the selection, and an assigned grounding tool keeps its own explanation. Review doc: `docs/CLINICAL-REVIEW-BREATHING-COPY.md`. | Superseded by row 15 — she approved a different set of four on 3 Nov (v2.0.0), and nothing here was deployed |
| 11 | There is now one normal pace per technique instead of Slower / Standard / Faster. Four techniques times three paces gave you twelve choices and no guidance; the pace the app uses is the middle one, which is the standard number for each technique in the therapy books (box 4-4-4-4, guided 4-2-6, physiological sigh 2+2-8, extended exhale 4-2-8). A pace you saved on an older build no longer changes what the exercise runs at. | Branch `feat/app-change-round-2`. `breathing_screen.dart`: `_PacePicker` and the `_paceOverride` map deleted; `_configFor()` always uses `breathingConfigFor(type, BreathingPace.standard)` and no longer reads `toolPacePresets` or `defaultBoxBreathingPacePreset`; no `PATCH /users/me/tool-preference` is sent from this screen any more. The server keeps serving the saved paces (additive, harmless) so older builds still work. `breathing_presets.dart` is unchanged — the standard presets are the ones already clinically set on 15 Sep 2026. Tests: the "changing the pace" cases are gone; two new cases assert no pace control exists and that a saved `faster`/`slower` value does not change the displayed timing. | Superseded by row 16 — her approved numbers differ |
| 12 | A breathing exercise is now three rounds of ten breaths instead of "run to the end and stop". After ten breaths the app pauses and asks **"Let's pause here. How are you feeling?"** — you can type as much or as little as you like (it is optional and it is not stored) — with **Continue** and **Stop for now**. Continue gives another ten. After thirty breaths the app stops by itself and tells you to take a break, with no way to keep going in the same sitting. You can stop at any point with the Stop button, and it tells you how many breaths you did. | Branch `feat/app-change-round-2`. New `apps/mobile/lib/src/features/chat/models/breathing_session.dart` — a plain state machine (`ready → active → paused → active … → finished`, or `stopped`), `breathsPerRound = 10`, `maxRounds = 3`, `continueSession()` refuses on the third pause so thirty cannot be exceeded by one more tap. `guided_breathing_card.dart` renders the stage: pause block with `TextField` (key `breathing_feeling_field`), `breathing_continue_button`, `breathing_stop_for_now_button`; finished block with the break line and only `breathing_restart_button`. The per-second wait is now a cancellable `Timer` held by the card, so a stopped session cannot leave a count running behind the screen. Tests: `test/features/chat/breathing_session_test.dart` 12 of 12 (the tenth breath pauses, continue starts a second round, the third round finishes at 30, a stray continue cannot extend it, stop records the count, restart clears it) and `test/features/chat/guided_breathing_card_test.dart` 8 of 8 (pause appears with its field and two buttons, typing does not block Continue, three rounds end on the break line with no Continue, Stop for now reports the breaths, Stop mid-breath leaves no phantom pause). | Superseded by row 17 — the typed answer was replaced by three taps on her instruction |
| 13 | The number in the middle and the shape around it now move together. They did not: the number advanced every 0.9 seconds while the shape grew over the full 4 (or 6) seconds, so the count finished early and the shape was still moving — and the voice reading the numbers out loud stretched it further. Now the number shows the seconds actually left in that part of the breath, the shape takes exactly that long, and the two change on the same frame. The voice announces the step ("Breathe in", "Hold", "Breathe out") instead of counting over it. | Branch `feat/app-change-round-2`. `guided_breathing_card.dart`: one `AnimationController` whose duration is `tick * phaseSeconds` drives the circle/square, and the countdown is decremented by the same one-second timer (`_waitTick`), so a 4-second inhale displays 4, 3, 2, 1 across exactly four seconds. The `await _tts.speak('$i')` inside the per-second loop is gone (it blocked the loop and queued numbers); the phase word is spoken fire-and-forget so a slow voice engine cannot stretch a phase. `box_breathing_visual.dart` progress is now fed from the controller instead of a separate `i / seconds` ratio. Test: "the countdown is the seconds left in the phase, and the shape shares its clock" walks 4 → 3 → 2 → Hold at 100 ms per second. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 14 | "Done. How do you feel now?" used to appear on an exercise you had never started, and box breathing never seemed to reach an end at all. Both had the same cause: the card kept its finished/active state while the screen swapped the exercise underneath it, so a technique you had not tried inherited the last one's ending, and a running session's counter kept climbing (`5/3`) after the pace changed. Now every exercise starts fresh when you choose it, the counter can never exceed ten in a round, and box breathing ends its round exactly like the others. | Branch `feat/app-change-round-2`. `breathing_screen.dart` keys the card by tool id (`ValueKey(_activeToolId)`) so a switch builds a new `State`; `guided_breathing_card.dart` also resets in `didUpdateWidget` when the type changes, and every loop iteration re-checks a `_runId` generation so an abandoned run cannot count behind the screen. Round/breath counters now come from `BreathSession` (max 10 per round, max 3 rounds) instead of the preset's `cycles`. Deleted `test/features/chat/widgets/guided_breathing_card_test.dart` — its regression (a Stop tap that left the card frozen) is covered by the new Stop and pause tests, and its "Skip → Done" assertion described the screen this round replaced. `flutter analyze` clean on all seven files this round touched (one pre-existing `unnecessary_import` info survives in `test/features/settings/settings_save_failure_test.dart`, a file this round did not touch); full app suite **329 of 329**. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 15 | The breathing set is now Dr Goswami's, not ours. She read the four explanations and replied on 3 November: **approved with changes**. Guided breathing is gone — she said it and Extended exhale "are essentially the same exercise" — and there is a new fourth: **Humming breath** (the yoga bee breath, bhramari). Each technique has a small (i) with her own words: what it is, how to do it, why it helps, and what to do if it feels like too much. Nothing on that panel is rewritten by us; the file records her version, the email she replied to, and her reply. | Branch `feat/app-change-round-2`. `apps/mobile/lib/src/features/home/breathing_content.dart` rewritten to her text, verbatim, version **2.0.0**, `breathingCopyReview` now carries `approvedOn: 2026-11-03` and her reply id `1a1a2d6769fe9e01` alongside the request id `1a1a2c3077d1bc02` — so editing a sentence without a fresh review is visible in the file. Four techniques: `box_breathing`, `physiological_sigh`, `extended_exhale`, `humming_breath`; her headings ("Why it helps", "If 8 feels too long") are used as written. New tool id wired end to end: `packages/shared-types/index.ts` `ToolCardType`, `apps/api/src/pipeline/orchestrator.ts` known set, `apps/api/src/lib/tool-card.ts` default, mobile `ToolCardType.hummingBreath`, and migration `20261104000000_add_humming_breath_tool` (registry row + her one-line copy for the sigh and extended exhale, so the therapist's assigned line and the (i) panel cannot describe different breaths). `guided_breathing` stays only as a legacy type so an older card or prompt cannot crash a build. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 16 | One normal pace per technique, at her numbers — no Slower / Standard / Faster anywhere. Box breathing 4 in, 4 hold, 4 out, 4 hold. Physiological sigh a full breath in, one more small sip, then a long breath out. Extended exhale 4 in, 8 out, no hold. Humming breath 4 in, 6 hum out. These are her clinically set numbers, not the old three-pace table. | Branch `feat/app-change-round-2`. `apps/mobile/lib/src/features/chat/models/breathing_presets.dart` — the `BreathingPace` enum and all twelve preset rows are gone; `breathingConfigFor(type)` returns the one pace (box 4/4/4/4, sigh 4 + 1 + 8, extended 4/0/8, humming 4/6). `guided_breathing` is kept there as a legacy 4-2-6 so an old server card still plays. `breathing_screen.dart` `_configFor()` no longer reads `toolPacePresets` and sends no preference PATCH. Server defaults in `apps/api/src/lib/tool-card.ts` updated to the same numbers (sigh `second_inhale_seconds: 1`, extended `hold_seconds: 0`, humming added); `orchestrator.test.ts` expectations follow. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 17 | A sitting is now: ten breaths → **"Let's pause here. How are you feeling now?"** → three taps (Calmer / About the same / Worse) → Continue or Stop for now. Continue gives another ten. After the third round it rests: **"That's 30 breaths. A good place to rest"** with **Done** as the main button and a smaller **Talk to Okuvu**, so it is not a hard wall at 2 a.m. Tap **Worse** and Okuvu and the helplines are offered straight away. Stopping early says "You took a moment for yourself" and deliberately shows no breath count. The physiological sigh pauses after **five** breaths (her ceiling for it) and its sitting ends at fifteen, because repeated sighing can cause light-headedness. | Branch `feat/app-change-round-2`. `breathing_session.dart` — `breathsPerRound` is per technique (10, or 5 for the sigh), `maxRounds = 3`, so `totalPlanned` is 30 or 15; the typing box is gone and `BreathFeeling` (calmer/same/worse) replaces it. `guided_breathing_card.dart` — three tap buttons (keys `breathing_feeling_calmer\|same\|worse`), no `TextField` anywhere; **Worse** reveals `breathing_talk_okuva_button` (`context.push('/chat')`) and `breathing_helplines_button` (`crisisOverlayProvider.show()`, the same call the home screen already uses), plus her copy; the finished block shows `breathFinishedHeadline(totalPlanned)`, **Done** (`breathing_done_button`) and the smaller Talk to Okuvu (`breathing_talk_button`); the stopped block shows `breathStoppedCopy` with no count. Her pause/break/stop wording lives in `breathing_content.dart` with the rest of the reviewed copy. Tests: `breathing_session_test.dart` 13 (new: sigh pauses at 5 and ends at 15), `guided_breathing_card_test.dart` 12 (three taps and no text field; a tap does not block Continue; Worse reveals Okuvu + Helplines; three rounds end on the rest line with Done and Talk; stop shows no score; the sigh pauses after five and shows no numbers; humming names the hum). | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 18 | Each technique now has its own animation, so they never look alike: box breathing a dot travelling round the four sides of a square; the physiological sigh a circle that fills, swells a little more, then empties (guided by words, not numbers, exactly as she asked); extended exhale a wave that rises quickly and falls slowly like a tide going out; humming breath ripples spreading from the centre while you hum. | Branch `feat/app-change-round-2`. New `apps/mobile/lib/src/features/chat/widgets/breathing_visuals.dart` — one `BreathingVisual` widget, four painters (`box` uses `PathMetrics` so the dot sits exactly on the perimeter for its phase; `swell` reads lung fill and draws the top-up as a second faint arc; `wave` draws a filled sine surface with a crest marker; `ripples` opens one ring on the in-breath and peels three away on the hum). All four read the same `AnimationController` value and the same phase list the countdown uses, so a shape still cannot drift from its number. `guided_breathing_card.dart` picks the visual from the technique (`BreathVisual` on `BreathingTechnique`) instead of the old single circle/box flag; the sigh shows no digits at all. | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 19 | **Two items from her reply. (a) is now dropped — no sigh video ships; see row 21.** (a) ~~The physiological sigh video~~: she asked for a 20–30 second clip opened from the (i) panel, captions on, one real person demonstrating, and she wanted to see the final video before it went in ("AI video often gets breathing wrong"). On 4 Nov 2026 you decided against video support altogether, so there is nothing left open on this half: the technique keeps the on-screen animation and her written explanation, and no clip is filmed, generated or shipped. (b) **Storing the outcome**: she asked that only the technique, the number of breaths and the tap answer be stored, and shown to the therapist only when breathing is assigned as homework or the client has agreed to share — the same permission model as chat access. That needs a new server table, an endpoint and a consent-gated therapist view, so it is a release of its own, not a line in this one. Nothing is stored today. | (a) Recorded in `docs/CLINICAL-REVIEW-BREATHING-COPY.md` as an open dependency; the (i) panel ships without a video rather than with an unbriefed one. **Progress 4 Nov 2026:** the beat sheet, the exact caption wording and the on-camera instructions are in `docs/CLINICAL-REVIEW-SIGH-VIDEO.md` (v1.0.0, 28.0 s = two breaths at her 4 s + 1 s + 8 s), and a 28.000 s timing proof exists at `evidence/sigh-video/sigh-timing-preview.mp4` (1080×1920, 30 fps, silent, app's own circle visual, beat strip with playhead, labelled `TIMING PREVIEW — APP VISUAL, NO PRESENTER`). `scripts/sigh_video.py` holds one caption schedule and cuts a real clip to the same spec via `--input`; that path was run end to end on a synthetic 40 s clip (9:16 crop, no letterbox, 28.000 s, captions burned). Not generated with AI as of 4 Nov: the video lane needs an active `FAL_KEY` and the line in `/opt/data/.env` is commented out. **4 Nov 2026 — Rajwant chose the AI-generated cut** (reference short `EbqzNQQBXj8`, intro skipped), so `docs/SIGH-VIDEO-AI-PRODUCTION.md` now holds the presenter descriptor, five shot prompts, the frame-first order, the $2.45 first-pass price and the approval gate. Built and verified: `scripts/sigh_ai_generate.sh plan\|hero\|sheet\|frames\|clips` (all 14 fal payloads dry-run, nothing sent), `scripts/sigh_video_ai.py --vo` (28.00 s narration, every line inside its beat, -15.9 LUFS) and its compose path run end to end on a synthetic presenter — `evidence/sigh-video/sigh-compose-test.mp4`, 1080×1920, 30 fps, **28.000 s / 840 frames**; a voiced preview without a presenter at `evidence/sigh-video/sigh-voice-preview.mp4`. Design rule: the presenter is present, not demonstrating — the breath is carried by the app's own circle and the captions, because generated body motion is exactly what she says gets the mechanics wrong. Blocked only on the `FAL_KEY`. (b) Design, when approved: `BreathingSession` (user_id, tool_id, breaths, feeling, created_at) + `POST /progress/breathing` + therapist read gated on a homework assignment or an explicit share flag, mirroring `TherapistChatAccess`. | **(a) Dropped 4 Nov 2026** — owner decision, no video support; every video doc, script and artefact was deleted from the branch (see row 21). **(b) `In progress`** — design only, nothing built. |
| 20 | The sigh video is now cut from real footage, at zero cost. You film (or generate) the presenter; the tool takes that clip, retimes each part of the breath to Dr Goswami's own numbers — 4 seconds in, 1 second sip, 8 seconds out — repeats it twice, and burns her captions on. **Your footage's pace does not have to match**: an upload breathing in 6 seconds and out 4 still lands on her beats, because the inhale, the sip and the exhale are retimed separately rather than the clip being stretched as a lump. If it were only stretched, a presenter breathing 4.6 in / 0.6 sip / 4.2 out came out with the sip at 8.4 s instead of 6.0 s — measured, not guessed — which is the same picture-and-captions disagreement you reported on the phone, recreated inside the cut. | Branch `feat/app-change-round-2`. New `scripts/sigh_ingest.py` (`inspect` / `cut`) and `scripts/sigh_from_upload.sh` (one command for a dropped file). One caption schedule is imported from `scripts/sigh_video.py`, never copied, so the video cannot say words Dr Goswami did not approve. Conform is per phase (`--phases in:sip:out:end`), asserts the cycle is exactly 13.000 s / 390 frames before it will build, and the finished cut is asserted at 28.000 s / 840 frames / 1080×1920 / 30 fps. Captions are composited frame by frame with the app's own `draw_caption()` rather than an ASS subtitle filter, because the filter clipped the long exhale line and printed the secondary line on top of the primary. Two caption faults found and fixed while proving it: the plate ended after the first line (so the second line sat on bare picture and washed out) and the secondary line was sage-on-violet (now near-white). Tested on a deliberately wrong stand-in (`scripts/sigh_standin.py`, one breath per 9.4 s, landscape, with audio) — bar-height measured against the schedule at 15 sample times: **max error 0.010 of full scale, beats locked**. Spend lock added to `scripts/sigh_ai_generate.sh`: every paid stage refuses unless `OKUVU_ALLOW_PAID_GEN=1` is exported, and `FAL_KEY` is still commented out in `/opt/data/.env`. Nothing was generated and nothing was charged. | **Dropped — superseded by row 21 (4 Nov 2026).** The tooling worked and was measured, then deleted rather than left switched off. |
| 21 | **No video — the animation and her written words are the guide.** You asked to drop video support and keep the visual guide plus the text, so that is what ships: one drop-down, the (i) with Dr Goswami's explanation in her own words, and the on-screen shape moving with your breath (a dot round the square, a circle that fills, swells and empties, a wave, ripples). Nothing plays, nothing downloads, nothing is generated, and there is no bill. Her request for a 20–30 second sigh clip is closed by this row. | Branch `feat/app-change-round-2`. Removed rather than left switched off: `docs/CLINICAL-REVIEW-SIGH-VIDEO.md`, `docs/CLINICAL-REVIEW-SIGH-VIDEO-EMAIL.md`, `docs/SIGH-VIDEO-AI-PRODUCTION.md`; `scripts/sigh_video.py`, `sigh_video_ai.py`, `sigh_ai_generate.sh`, `sigh_ingest.py`, `sigh_from_upload.sh`, `sigh_standin.py`; all ten files under `evidence/sigh-video/`; and the two `.gitignore` entries that existed only for the stand-in. Nothing under `apps/` or `packages/` was touched: no file there ever referenced a video, and `breathing_content.dart` (v2.0.0, her approved text) and `breathing_visuals.dart` (the four animations) are unchanged from rows 15 and 18. No script in the repo reads `FAL_KEY` any more (a grep for `FAL_KEY` or `fal.ai` outside this log returns nothing) and the key stays unset in `.env`. Verification: `git ls-files` filtered for "sigh" or "video" returns nothing; breathing tests **32 of 32** across `breathing_screen_test`, `breathing_session_test`, `guided_breathing_card_test`; full app suite **333 of 333**; `flutter analyze` clean on the three breathing sources. No API, schema or copy change, so no API suite was run. No handset on this host, but this row only deletes, so no screen changes. **4 Nov 2026:** you told Dr Goswami the video is not being made and she approved, so her sign-off record no longer waits on a clip and no email is owed from here (`docs/CLINICAL-REVIEW-BREATHING-COPY.md`, "Closed — the sigh video"). | Live — server 5 Nov 2026; app in APK 1.0.11+12 (install pending) |
| 22 | **Email now follows the bell.** When a therapist assigns homework, sets a reminder, or books, moves or cancels a session in the portal, the client gets an email as well as the item in the app. This is the first thing that reaches a client who does not open the app — until now the bell only filled up when they opened it. The email deliberately says almost nothing: "Something new from your care team" for homework and reminders, and for a session just the date and time ("Your session is on Sat 7 Nov, 5:00 pm IST"). It never contains the homework text, the reminder text, the therapist's name, or the reason for the session — email is read on a lock screen and in shared inboxes. There is no link in it either: Okuvu is used inside the Android app and there is no signed-in web page to send someone to. Turning off "Appointment reminders" in the app's Settings now also stops session emails, because the email hangs off the same record the bell reads — one switch, not two. If the email fails to send, the item still appears in the app and the therapist's action still succeeds. **Known limit:** it does not make the phone buzz (that needs Firebase push, still not built), and the 24-hour / 1-hour session reminders still do not fire on a timer — a booking email goes once, at the moment of booking. | Branch `feat/client-notification-email` (merged to `main`). Server-side only; no app change, so no new APK. `apps/therapist-portal/src/lib/email.ts` gains `sendClientNotificationEmail` (+ exported `buildClientNotificationEmailCopy` and `formatSessionTime` for the copy tests), reusing the existing Brevo wire so no new vendor or key. `apps/therapist-portal/src/server/notifications.ts`: `userAllowsKind` became `loadRecipient` — one `user` lookup now returns both the address and the appointment-reminders toggle, so the two answers cannot disagree mid-write; the email is sent after the row is committed, in its own try/catch, so a Brevo failure or a missing address costs a message and never the row or the therapist's action. `scheduledAt` is threaded into the three appointment senders so the email names the session time without re-parsing inbox prose. Brevo call carries `AbortSignal.timeout(5000)` because the therapist's form submit waits on it. New `apps/therapist-portal/src/__tests__/client-notification-email.test.ts` — 14 cases, including that the therapist's homework text appears in the stored row and **not** in the email payload, the row survives a 500 and a thrown request, and the appointment toggle silences session email without silencing homework. Portal `tsc --noEmit` clean; full portal suite 335 of 335 (28 files); `prisma generate` re-run first, because a fresh worktree has no generated client and every Prisma-typed test file fails without it. | Live in the portal 9 Nov 2026 (`877b0c574f0b`, portal `:76`) — **but nothing sends yet**: `evia-beta/brevo-api-key` holds an empty `api_key`, so the sender takes its no-key path. Needs one real Brevo key (and a rolling restart) before any client receives this email. |
| 23 | **Privacy & Data now has a real sharing choice, and one for each session.** Before, the row was called "Chat summaries" and it disappeared completely if no therapist was linked — so looking for a way to share summaries found nothing, which is what you reported. It is now called **Share session summaries**, it is always on the page (before a therapist is linked it says so and stays greyed out), and under it there is **Choose session by session**: a list of your past sessions, each with its own switch. Turn one off and that session's summary is never read, even while overall sharing is on. Your therapist sees the sessions you shared, not the ones you withheld, and is never told which ones you kept back. You are never shown the summary text yourself — the summary is your therapist's reading of the session, and you already have the conversation. **This one has a server piece and a database change**: new endpoints plus a new column, so the server has to be released together with the app. | Branch `feat/per-session-summary-share`. **Database**: `packages/prisma/schema.prisma` — `SessionSummary.share_with_therapist Boolean?` (null = follow the relationship switch, false = withheld, true = allowed) plus migration `20261120120000_per_session_summary_share` (one nullable `ADD COLUMN`, no backfill: no client's current sharing changes because of it). **Rule in one place**: `packages/shared-types/index.ts` gains `sessionSummaryVisible()` and `sharedSummaryWhere()`, read by the api, the portal and the app. The filter is an explicit `OR: [null, true]` and not `{ not: false }`, because in SQL `<> false` drops NULL rows and would have hidden every summary nobody had an opinion about — measured on a real Postgres, not assumed. **API**: `GET /users/me/sessions/sharing` (session dates and states, deliberately no summary text) and `PATCH /users/me/sessions/:sessionId/summary-share` in `apps/api/src/routes/users.ts`; logic in `apps/api/src/lib/summary-access.ts`. Another user's session answers 404, not 403, so the route cannot confirm that an id exists. **App**: `privacy_data_screen.dart` — row renamed and always rendered, with a per-session entry point; new `session_sharing_provider.dart` and `session_sharing_screen.dart`; route `/settings/session-sharing` in `router.dart`. **Portal**: the three therapist read points (`clients.detail` latest summary, `reportCard.sessionPrep` digest, `reportCard.reportCard`) all filter on the same predicate, so a withheld session can no longer become the "latest summary" card. Tests: api `session-summary-sharing.test.ts` 6/6 and full suite **1986/1986**; portal `summary-withhold.test.ts` 4/4 and full suite **417/417**; shared-types 5 new, **94/94**; mobile **460/460**, `flutter analyze` clean; `prisma migrate deploy` against a fresh PostgreSQL 17 applied **62 migrations** with the new column present and nullable; portal `next build` compiles. | Pending — server deploy + new app build |
| 24 | **A task can be deleted, from the list and from inside a box.** Every task now has a delete control — the small x beside a task still waiting to be sorted, and a red **Delete** button on each task inside a box (it was only on unsorted tasks before, so a sorted task had no way out except "Move back" first). Tapping it asks one question — "Delete this task?" with the task's own words under it — and Cancel keeps it. A deleted task's reminder goes with it. | Branch `fix/task-sorter-round`. `apps/mobile/lib/src/features/library/task_sorter_screen.dart`: `_deleteTask` now asks `AlertDialog` (keys `task_delete_confirm` / `task_delete_cancel`) and is the single path for both stages, so the wording cannot drift; the sorted rows in the list stage gained the same delete icon; `_BoxSheet` gained `onDelete` and a `task_sheet_delete_<id>` button, which pops the sheet before the dialog so a stale sheet is not left behind an empty row. Server unchanged: `DELETE /tasks/:id` already existed and cascades the reminder. Tests: `task_sorter_screen_test.dart` +2 (delete from a box drops the row and the box count follows; Cancel keeps it) — 12 of 12 in that file. | Live — app in APK 1.0.36+37 (install pending); server 4 Dec 2026 |
| 25 | **The four boxes are four colours now, from the brand palette.** Do it now is honey (orange), Delegate / take help is sage (olive), Plan it is orchid violet, Skip it is a muted grey-lilac. A task carries the colour of the box it is in, so the same job looks the same in the list, in the grid and inside the box — before, every card was the same off-white. When you drag, the box you are over lights up in its own colour. | Same branch. `task_sorter_screen.dart`: new `_BoxPalette` map (`do_now` → `honeyTint`/`honeyDeep`, `delegate` → `sageTint`/`sageDeep`, `plan` → `lavenderWash`/`indigoViolet`, `skip` → `0xFFF1EFF6`/`inkSoft`), used by `_box`, `_taskRow`, `_taskCard` and the `DragTarget` hover border; the box label is drawn in its own accent colour. No new colours invented — every value is already in `theme/app_colors.dart`. Test: "the four boxes carry four different colours" reads the four `Container` decorations and fails if they collapse to one fill. | Live — app in APK 1.0.36+37 (install pending); server 4 Dec 2026 |
| 26 | **Task sorter can be shared with your therapist — one switch for the whole feature.** A new **Share with my therapist** switch sits at the top of the Task sorter. On, your therapist sees your four boxes and the tasks in them, plus anything you have written but not sorted; off (the default) they see nothing at all. It is one switch for the list rather than a switch per task, because a task you type tomorrow should not need a second permission. Turning it off removes the section from the therapist's next view — there is nothing to clean up. **This one has a server piece and a database change**: two new columns on the user row, the switch's endpoint, and the therapist portal's read, so the server must be released together with the app. | Same branch. **Database**: `packages/prisma/schema.prisma` — `User.task_sorter_shared Boolean @default(false)` + `task_sorter_shared_at DateTime?`, migration `20261203120000_task_sorter_share` (two additive `ADD COLUMN`s, defaulted false, no backfill: every existing client starts private). **Copy**: two consts beside the screen (`taskShareTitle`, `taskShareSubtitle`). The title is the already-approved sharing label ("Share with my therapist"); the sentence is NEW wording — "Lets your therapist see your four boxes and the tasks in them. You can stop sharing anytime." — written because the approved line says "read this" and a list in four boxes needs saying plainly what becomes visible. It states the scope and the undo and nothing else, and it is the one string in this row worth Dr Goswami's eye. Deliberately NOT a `SHAREABLE_KINDS` entry — that route is one row per switch and this list gains rows all day. **API**: `apps/api/src/lib/tasks.ts` gains `taskSorterShareState` / `setTaskSorterShared` (an unshare clears the grant timestamp); `routes/tasks.ts` returns `shared` + `sharedAt` from `GET /tasks` (additive — an older build ignores both) and gains `POST /tasks/share`, which records a content-free `SHARE_ENABLED`/`SHARE_STOPPED` audit event. **Portal**: `shared.ts` gains `SharedTaskBoard`, reads `User.task_sorter_shared` first and queries no task rows at all while it is false; `clients/[id]/shared` renders the four boxes plus "Written, not sorted yet". **App**: `task_sorter_api.dart` `load()` now answers a `TaskSorterSnapshot` (tasks + shared) and gains `setShared()`; the switch is optimistic and **reverts with the reason when the server refuses**, so a failed save cannot read as a shared list. Tests: api `tasks.test.ts` +5 → 20 of 20 (switch travels with the list; no row reads as not shared; on stores the grant and off clears it; non-boolean 400; no client row 401); portal `shared-router.test.ts` +2 → 13 of 13 (no task query at all while off; each task in its own box with the client's four labels, and a reminder timestamp carried through); mobile `task_sorter_screen_test.dart` +3 (off by default and turned on from the server's answer; reads its position from the server; a refused share snaps back and says so). | Live — server 4 Dec 2026 (`49877e7`; api `:104`, portal `:100`, worker `:97`, migration `20261203120000_task_sorter_share` applied); app in APK 1.0.36+37 (install pending) |
| 27 | **No more before-and-after feeling rating on exercises.** Every worksheet used to open with "How strong is what you're feeling right now?" and close with "How are you feeling now?" on a 0-10 slider, and grounding asked the closing one — you said that is taxing every time. Both screens are gone: a worksheet now opens on its first question and `Finish` on the last one goes straight to "Did you do it?" / "This helped", then the closing line. Nothing is guessed to fill the gap — with no rating asked, the saved answer is empty rather than a default. The one question that stays is the Library's own gate on a demanding worksheet ("How strong is what you're feeling right now?" before it opens), because that answer is what decides whether to offer grounding instead of the exercise; that number is still carried through and stored as the exercise's "before". | Same branch, app only. `worksheet_runner_screen.dart`: the `'before'` and `'after'` stages, `_buildBefore`, `_buildAfter`, `_ratingSlider`, `_enterPieces` and the `_feelingAfter` field are deleted; `_stage` starts at `'pieces'` and `_goToAfter()` now calls `_goToWrap()`; the outcome sends `feelingAfter: null` with a comment saying why. `grounding_screen.dart`: the closing `scale_0_10` slider and its prompt/min/max labels are gone and `_Ending` is a `StatelessWidget` that renders only the approved closing copy and buttons. Server and schema untouched: `feeling_before`/`feeling_after` stay nullable, so the therapist's Patterns view keeps the ratings clients gave before this build and simply stops gaining new ones. Tests: `worksheet_runner_test.dart` rewritten around the new flow ("no rating is asked for, and none is invented" replaces the old "before and after ratings are what get stored"; the draft and gate cases now assert the rating screens are absent; `walkToClosing` no longer steps through a rating) and `worksheet_script_stage_test.dart`'s `enterScript` no longer skips one — whole `test/features/library` suite **111 of 111**. | Live — app in APK 1.0.36+37 (install pending); server 4 Dec 2026 |
---

## How this file works

**S.No** — just a running number. Never reused, never renumbered.

**What changes for you** — written in your words, from the user's side. What you will
actually see or be able to do. No technical terms.

**Code / Git change needed** — the actual work: the branch name, the files touched, and
the commit that carries it. This is the part you can ignore until you want detail.

**Status** — one of:
- `Wanted` — you asked for it, not started.
- `In progress` — being built.
- `Ready` — built and tested on my side, waiting for the batch deploy.
- `Live` — deployed, you can see it in the app.

## Deploy rule

All `Ready` rows are deployed together in one release at the end, not one at a time.
After the deploy, each row flips from `Ready` to `Live` and the release number is added
under "Releases" below.

## Approval pack

This list is the record of what was built. For approval and the release steps, read
`docs/APP-RELEASE-APPROVAL-ROUND-2.md` — round 2 (rows 9–21), with the plain-English version, the
technical requirements, the four approvals split by risk (code / AWS / app install / clinical),
the gates with their evidence, and the runbook. Round 1's pack stays at
`docs/APP-RELEASE-APPROVAL-ROUND-1.md` for rows 1–8.

## Releases

**What `Live` means below:** the row is deployed. For a server row that is the running image; for
an app row it means the row is in the built APK `1.0.10+11`, and it becomes visible on a handset
when that file is installed. Nothing is published on Play (both listing URLs answer 404), so there
is no automatic update.

**Server half of rows 1–7: LIVE, 3 Nov 2026 13:39 UTC.** Build `evia-beta-build:cd2eaaf0`
(SUCCEEDED) deployed source `d0a00f5a859f`; api task definition `:65`, worker `:64`,
portal `:66`; `/health` answers that sha. The journal migration
`20261103120000_journal_entry_optional_mood` applied at 13:31 UTC (log line
`All migrations have been successfully applied`). New routes verified present and gated: `/sessions`,
`/sessions/:id` and `/journal/prompts` each answer 401 without a token. Rollback targets for this
release: api `:65`, worker `:64`, portal `:66`.

**Row 8's AWS half is LIVE, 3 Nov 2026 18:29 UTC** — no build needed: the missing secret, the two IAM
statements and `AWS_SECRETS_PREFIX=evia-beta` were applied directly to the beta account and the api was
rolled onto task definition `:66` (same image `d0a00f5a859f`; rollout COMPLETED, one task running,
`/health` 200). Rollback target: api `:65` — the secret and the policy are additive and harmless to keep.
Note for the infra branch: these resources now exist, so `feat/aws-migration` needs `terraform import`
for the secret before it can apply, not a fresh create.

**Rows 8 (app half) and 9 are not deployed** — they are app code plus the api route copy, and wait for
the batch build. The 10-digit change cannot be seen on the phone until the APK lands.

**No row is user-visible yet.** Rows 1–7 are all screen changes and the phone still runs the
previous app build; the app side of every row waits on an APK (`1.0.9+10`) that has not been built.
Approval and runbook: `docs/APP-RELEASE-APPROVAL-ROUND-1.md` (PDF alongside it).

## Documents sent

**Approval pack, sent 3 Nov 2026 13:49 UTC** to Rajwant@suvoksystem.com (from `admin@okuvu.in`),
subject "OKUVU app, round 1: all changes in one document (plain English + approvals needed)",
Gmail message id `1a1a1ac2604ce507`. Attachment `Okuvu-App-Release-Approval-Round-1.pdf`,
26,323 bytes, sha256 `da8842d409fd34c47212f03b4aacefbf3d913c6a4349439915ac9a3a35c8dbea` — the copy in
`docs/` is byte-identical to what was sent. No delivery-failure notice in the sending mailbox at
the time of send.

**Journal prompt review, sent 3 Nov 2026 13:53 IST** to Dr Shubhangi Goswami, message id
`1a1a081322a9bb6b`. Her reply (message id `1a1a16246ae223c3`, 12:28 UTC): *"All prompts approved.
Add to repository."* — recorded as C1.

**Breathing exercise review, sent 4 Nov 2026 00:24 IST / 3 Nov 2026 18:54 UTC** to Dr Shubhangi
Goswami (cc Rajwant@suvoksystem.com), from `okuvu <admin@okuvu.in>`, subject "Okuvu app - breathing
exercises: explanations and normal pace for your review", Gmail message id `1a1a2c3077d1bc02`. Body
only, no attachment — the four explanations, the pause/break copy and three questions (approve the
text; confirm the single normal pace, and whether guided 4-2-6 and extended exhale 4-2-8 should be
differentiated; confirm 10 breaths per pause and 30 as the ceiling). Re-read from the SENT message
after sending: To · Cc · subject intact. Bounce check (mailer-daemon / postmaster / Delivery Status
Notification) returned nothing. **Reply: none yet** — row 10 stays `In progress` until it arrives.
The identical text is in `docs/CLINICAL-REVIEW-BREATHING-COPY.md` and in
`apps/mobile/lib/src/features/home/breathing_content.dart`.

**Her reply arrived 3 Nov 2026 19:15 UTC** (4 Nov 00:45 IST), Gmail message id `1a1a2d6769fe9e01`,
thread `1a1a2c3077d1bc02`: **approved with changes**. The set changes — Guided breathing is removed
because it and Extended exhale "are essentially the same exercise", and **Humming breath** (bhramari)
is added; each technique gets its own visual; the sigh pauses after 5; the typed answer is replaced by
three taps (Calmer / About the same / Worse); 30 stays as the ceiling but as a rest with **Done** and a
smaller **Talk to Okuvu**, not a hard stop; early stop shows no breath count; only technique, breath
count and tap answer are to be stored, and shown to the therapist only when breathing is homework or
the client has shared. Built in rows 15–18; her requested **video for the sigh** and the **storage /
therapist-sharing** piece are row 19, not built.

## Round 2 rollout — LIVE, 5 Nov 2026 04:21 UTC

Merged to `develop` as `940edf861bae` (one fast-forward carrying `feat/app-change-round-2`,
`release/mobile-1.0.9` and `fix/pr-review-workflow`), build `evia-beta-build:d533b39d`
**SUCCEEDED**. api task definition `:67`, worker `:65`, portal `:67`; `/health` answers
`940edf861bae`. Migration `20261104000000_add_humming_breath_tool` applied in the same build
(log: `Applying migration …` then `All migrations have been successfully applied`), so the
humming-breath registry row, her one-line sigh and extended-exhale copy are in the database.
POST_BUILD printed `OK api`, `OK worker`, `OK portal`. Rollback targets: api `:66`, worker `:64`,
portal `:66`.

Gates run on the merged tree before the push: api 1684 tests, worker 93, therapist-portal 316 plus
`tsc --noEmit` and `next build`, secret scan clean, `flutter analyze` clean, `flutter test` 333.

Row 8's AWS half was already live (secret, IAM statements, `AWS_SECRETS_PREFIX` on api `:66`);
this release is the api code that reads it, so `PATCH /settings/emergency-contact` now answers 401
without a token instead of failing to encrypt. New routes verified mounted: `/journal/prompts` 401,
`/settings/emergency-contact` 401, invented route 404.

App artifact: **1.0.10+11** (prod), versionCode 11, upload-key signer `CCB4CA39…FF96`,
APK sha256 `602a2f345ce8715d7b300ac323b1cbad9bc272b873e807c69338c2c3c63fb8ed`, AAB
sha256 `f322a9e14792710197af…`. `verify-mobile-release.py` — RELEASE OK, 26 of 26 checks, LIVE gate
matched `/health` to the artifact's own commit. Nothing is published on Play (both listing URLs
answer 404), so distribution is the side-loaded APK.

Not carried: `feat/landing-redesign` (`434e4b1` is superseded — `develop` already carries a later
marketing page, merging it would have deleted ~1,160 lines), `fix/admin-add-client-ux`
(no patch left that is not already on `develop`).

**Round 2 approval pack, prepared 5 Nov 2026 07:35 UTC** — `docs/APP-RELEASE-APPROVAL-ROUND-2.md`
and `docs/Okuvu-App-Release-Approval-Round-2.pdf` (18,407 bytes, sha256
`6aa3819c89796eb057820b2a203a1947e67ba8df4f6bb79d17c2616bdf8d86d9`, 5 pages). Covers rows 9–21,
splits the approvals by risk (A1 code release — done; A2 cloud — done 3 Nov; A3 app install — open;
C2 clinical copy — received 3 Nov), and records the state of the world verified at 07:30 UTC.

**Not emailed.** The mail connector on this host answers `sign_in_expired` / `Unauthorized` and no
SMTP credentials are configured in `/opt/data/.env` (the `EMAIL_*` lines are commented out), so
there was no working send path at handover. The pack is therefore handed over as files: the PDF in
`docs/`, and the app build at `/opt/data/okuvu/releases/okuvu-1.0.10+11-prod.apk` (59,969,491 bytes,
sha256 `602a2f345ce8715d7b300ac323b1cbad9bc272b873e807c69338c2c3c63fb8ed`, built from
`940edf861bae`, clean tree). Once the connector is reconnected, sending it is one command and the
copy in `docs/` must NOT be regenerated afterwards — it has to stay byte-identical to what goes out.

## Round 2 app build — LIVE, 5 Nov 2026 14:23 UTC

The app half of round 2 reached a handset-installable artifact. Everything from rows 9 to 21 was
already on `develop` (`54cca27`), but the only APK ever built from round 2 was `1.0.10+11`, cut from
`940edf861bae` — the commit *before* the round merged — so nothing in that file contained the
emergency-contact save fix or the Breathe rebuild.

Version bumped to **1.0.11+12** on `develop` (`e65712dc8305`): versionCode 12 clears 11, the highest
code already handed out, so installing replaces the old build instead of failing as a downgrade.

**`main` did not exist on `origin`.** The repository has one trunk, `develop`, and the CodeBuild
webhook watches only `refs/heads/develop`; there was no `main` branch to merge into and no conflict
to resolve. `main` was created at the same commit as `develop` (`e65712d`) and pushed, so both refs
now name identical trees. `develop` remains the trunk for merges and the only branch that triggers a
deployment.

Build `evia-beta-build:afa6c988` **SUCCEEDED** (source `e65712dc8305`). Because the commit touches
`apps/mobile/pubspec.yaml`, `deploy-scope.py` read it as a full rollout: api task definition `:68`,
worker `:66`, portal `:68`, all three 1/1 running with rollout `COMPLETED`, and `/health` answers
`e65712dc8305`. The images are rebuilt from code identical to `54cca27`; nothing user-visible changed
on the server. Rollback targets for this release: api `:67`, worker `:65`, portal `:67`.

App artifact: **1.0.11+12** (prod), versionCode 12, upload-key signer `CCB4CA39…FF96`, APK
59,969,491 bytes, sha256 `8dc7b024a48c18433ddb07d4fd1a182ff2f5bebbbb63f8b43b84ae7e43f32b36`, built
from `e65712dc8305` with a clean tree. `verify-mobile-release.py` — **RELEASE OK, 23 of 23 checks**,
including `flutter analyze` clean, 307 tests passing, the FLAVOR=prod define, the compiled client id
present in 3/3 ABIs and the LIVE gate matching `/health` to the artifact's own commit. Local copy:
`/opt/data/okuvu/releases/okuvu-1.0.11+12-prod.apk`. Delivered to the operator as a presigned link,
proven by downloading the whole file back and matching the sha.

Still open: row 19(b) — storing the technique, breath count and tap answer for the therapist — is
design only, and nothing is being stored today. Nothing is published on Play (both listing URLs
answer 404), so distribution remains the side-loaded APK.

## Round 2 app build — 1.0.12+13, 5 Nov 2026 14:50 UTC

`main` and `develop` are the same tree (`dbaaa73ab4d0`); the merge had no conflicts because the two
refs already named identical commits. This build adds no source change — it re-cuts the round-2 tree
with the canonical builder (`scripts/build-release.sh`, which supplies `FLAVOR` and the
`GOOGLE_SERVER_CLIENT_ID` define that a hand-rolled `flutter build apk` omits).

Version **1.0.12+13**; versionCode 13 clears 12, so it replaces any earlier artifact rather than
being refused as a downgrade. APK 59,969,491 bytes, sha256
`b3b262d70837f2777117636500e832dc7a0453715de64c71e67fabac0a4dfbe2`, upload-key signer
`545426D0…1A39`, built from `dbaaa73ab4d0` with `git_dirty: false`.
`verify-mobile-release.py` — **RELEASE OK, 23 of 23 checks**: `flutter analyze` clean, 308 tests
passing, FLAVOR=prod, client id compiled into 3/3 ABIs, no diagnostic strings, and the LIVE gate
answering `/health` at `e65712dc8305` (at gate time the api image still carried the previous tree;
the push of `dbaaa73` then triggered CodeBuild and `/health` now answers `dbaaa73ab4d0`, with no
user-visible server change).

Rows 9–21 are present inside the artifact, proven from the AOT snapshot of all three ABIs rather
than from the source: `Enter a 10-digit`, `Let's pause here`, `Stop for now`, `Humming`,
`physiological_sigh`, `https://api.okuvu.in`, and the compiled Google client id.

Delivery: local copy `/opt/data/okuvu/releases/okuvu-1.0.12+13-prod.apk`, plus
`s3://evia-beta-uploads-562654496378/releases/okuvu-1.0.12-13-prod.apk` (KMS-encrypted, 59,969,491
bytes) handed over as a presigned link valid until 6 Nov 2026 02:53 UTC. The link was proven by
downloading the whole file back and matching the sha256 byte for byte.

## Task pop-up round — app build LIVE, 8 Nov 2026 10:17 UTC

Therapist actions already had an inbox and a bell, but nothing announced an arrival: a client with
the app open had to open the bell to discover their therapist had assigned something. This round
adds the delivery half of that pull model.

What shipped in the app: `NotificationPopupNotifier` polls `GET /users/me/notifications` every 30 s
while the app is in the foreground, remembers the ids it has seen, and surfaces the newest unseen
row as a banner at the top of whatever screen the client is on. Tapping it marks the row read and
opens the homework list, the appointment, or the inbox. The first read of a session is a baseline,
so rows that were already waiting at launch stay on the bell instead of firing a banner on every
launch; a burst of two rows pops once. Polling stops when the app is backgrounded and reads
immediately on resume — that resume read is what catches a task assigned while the phone was in a
pocket. The banner sits below the crisis and care-ended overlays in the root stack, so a safety
screen always wins.

No server change was needed: the notification route, the Prisma rows and the portal's writer were
already on `develop`. Merged as `3e6725f94688` (`feat/notification-popup`); the pipeline rolled
api/worker/portal and `/health` now answers `3e6725f94688`.

App artifact: **1.0.14+15** (prod), versionCode 15, upload-key signer `CCB4CA39…FF96`, APK
60,183,115 bytes, sha256 `bb91e97ad1d196f03f80cd1a6feaf6cfdb8853c8743b3dca12bf46b3064d06b9`, built
from `3e6725f94688` with a clean tree. `verify-mobile-release.py` — **RELEASE OK, 26 of 26 checks**
(analyze clean, tests passing, compiled client id in 3/3 ABIs), and the feature strings read back
out of `libapp.so` in all three ABIs. Local copy `/opt/data/okuvu/releases/okuvu-1.0.14+15-prod.apk`
and `s3://evia-beta-uploads-562654496378/releases/okuvu-1.0.14-15-prod.apk`; handed over as a
presigned link proven by downloading the whole file back and matching the sha.

Still pull-only, and that is the open item: a client who never opens the app still sees nothing.
OS-level push (phone locked, app closed) needs Firebase Cloud Messaging — a Firebase project, the
Android app registered for `ai.okuvu.app` with the upload key's SHA-1, `google-services.json`, and a
service-account key for the server sender. No part of that exists in the repo yet; the same stored
rows are what a push sender will read, so nothing above has to be rebuilt for it.

## Client notification email — deployed 9 Nov 2026 16:17 UTC, sending blocked on a missing key

The email sender is live in the portal (`877b0c574f0b`, portal task definition `:76`, `/health`
answers that sha, the running task's image digest matches the digest the build pushed). Proven
present in the deployed image, not just in git: `Your session on Okuvu is confirmed`,
`Something new from your care team` and `no email address is on file` all read back out of
`app/apps/therapist-portal/.next/server/chunks/**` inside that digest.

**It will not send until `evia-beta/brevo-api-key` holds a real key.** The secret exists but its
`api_key` is an empty string — it was created by Terraform on 28 Oct 2026 with a placeholder and
never filled. So `process.env.BREVO_API_KEY` is falsy in the portal, the sender takes its
"no key, log and return {sent:false}" path, and a real Brevo probe confirms nothing goes out. This
is also true of the earlier Brevo senders: no invite, waitlist or age-decline email has ever left
this AWS deployment, and the `api` task definition does not carry `BREVO_API_KEY` at all, so the
S3/S4 safety-alert email is silently unroutable there too (it throws in production by design,
which surfaces only as a log line). One key fixes all of it; filling it also needs a rolling
restart because the value is injected at task start.

The build that shipped this is red, and not because of this change: `scripts/security-gate.py ecr`
fails BUILD with `CVE-2026-4738` (OSGeo gdal, memory-buffer bounds) in all three images, so every
recent build reads `FAILED` — including two docs-only ones. `POST_BUILD` is not gated on the BUILD
phase, so the rollout still ran and all three services report the new revisions
(`OK api:76`, `OK worker:74`, `OK portal:76`). Rollback targets: api `:75`, worker `:73`, portal `:75`.
The gate should either block POST_BUILD or the base image should be rebuilt without the vulnerable
package; right now it only colours the build red.

## App build 1.0.27+28 — worksheet save failure, and the spiral restored, 21 Nov 2026

Two things, both client-only: nothing on the server changed, so there is no deploy attached to this
build.

**A worksheet whose save fails no longer shows "Done".** `Finish` set the closing screen before
awaiting the write, so a thrown submit (no signal, server hiccup) left the client on the closing
line with the answers never stored and nothing on screen saying so — a silent loss with a false
confirmation. The save is awaited first now; a failure keeps the client on their answers, keeps the
draft, shows why, and offers `Try again`. The button is disabled while the write is in flight, so a
second tap cannot post twice. Three widget tests pin it (failure keeps the answers, retry finishes,
double tap posts once).

**The spiral of becoming is back on Home.** It was built on `feat/becoming-spiral` (a4106a4,
1.0.19+20) and never merged, so every build cut from `develop` between 1.0.22 and 1.0.26 shipped
without it. The commit is cherry-picked here; the one conflict that mattered was its
`recordMoment()` call in the worksheet runner, which now fires only after the save has actually
succeeded rather than before.

**Also in this build, from the round before:** a refused worksheet (the demanding-worksheet 403)
renders as an answer instead of a spinner. The endless spinner in the 20 Nov screenshots was that
retry loop: `GET /library/ws_thinking_trap?feelingNow=7` arrived nine times in 33 seconds, each
answered 403 in 13 ms, and the phone was on a build from before that fix (the fixed APK was uploaded
44 minutes after those requests).

Artifact: `okuvu-1-0-27-28.apk`, 63,231,559 bytes, sha256
5bb749b89ddc698c593546bc688784662a0e379e56e40a3bedc3ad049ac9fb1f, release gate 23/23, 462 tests.
Install pending on the owner's handset. `becoming_moments` reads back out of `libapp.so` in all
three ABIs, which is the binary proof the spiral code is in this artifact.

Note for whoever picks this up: at a feeling rating of 6 or above the approved gate still refuses a
demanding worksheet and offers grounding instead. That is the document's rule, not a defect, and it
is why rating 7 does not reach the thinking-trap page.

## Task sorter round — app build 1.0.35+36 handed over 3 Dec 2026, server half waiting

Four rows (24–27) off the owner's list of 3 Dec 2026. Three are app-only and are in the artifact
below; row 26 has a server half (migration + `/tasks/share` + the portal's task board) that is built,
tested and **not deployed**, because the switch is drawn but its save cannot succeed until the api
release runs. The app degrades honestly in the meantime: the share switch reverts and says
"Couldn't turn sharing on. Please try again."

Artifact: `okuvu-1.0.35-36.apk`, 64,182,847 bytes, sha256
`c420966f10870a16727d28fee655eb51dc050094a3c90eb87e5daede704124fc`, signed by the canonical upload
key (`545426d0…e78e1a39`), versionCode 36 / versionName 1.0.35. Served from
`s3://okuvu-releases-562654496378/apk/okuvu-1.0.35-36.apk` (content-length 64,182,847 and a
download-then-hash round trip both match the local file). Present in the binary, read out of
`lib/arm64-v8a/libapp.so`: `Share with my therapist`, `Lets your therapist see your four boxes`,
`Delete this task?`, `Task deleted.`; **absent**: `Before you start` — the before-rating screen's
title, so the compile-time proof that row 27 really left the app. Install pending on the owner's
handset — note `1.0.34+35` is the build on the phone now, so this installs straight over it. (Both
APKs are exactly 64,182,847 bytes; the sha256 differs, which is the only thing that distinguishes
them — do not go by size.)

Verification: mobile suite **589 of 589**, `flutter analyze` clean on every touched file; api
`tasks.test.ts` **20 of 20**; portal `shared-router.test.ts` **13 of 13**, portal `tsc --noEmit`
clean; `apps/api` `tsc --noEmit` has one pre-existing failure in this worktree
(`care-plan-labels-migration.test.ts`: `@electric-sql/pglite` is not installed under the shared
`node_modules`, not a change from this round). The migration was not executed — no Postgres on this
host — so `User.task_sorter_shared` is typechecked against the schema and never ran against a live
database.

## Task sorter round (rows 24–27) — LIVE, 4 Dec 2026 09:49 UTC

Merged `fix/task-sorter-round` (`49877e7`) into `develop` as a fast-forward — the branch was `+1` commit
and `0` behind, so there was nothing to resolve. **The merge is the deploy here**: CodeBuild
`evia-beta-build:7309f3ce-2ae9-462b-a93f-b9107ae14742` ran from `49877e72b3a9`, applied migration
`20261203120000_task_sorter_share` (`82 migrations found`, then `Applying migration
\`20261203120000_task_sorter_share\``, then `All migrations have been successfully applied.`) and rolled
all three services: api `:104`, portal `:100`, worker `:97` — previously `:103/:99/:96`, which are the
rollback targets. `/health` answers `49877e72b3a9`.

Pre-deploy gates: additive-only migration (two `ADD COLUMN`s, one defaulted `false`, one nullable), so a
manual RDS snapshot (`evia-beta-postgres-pre-task-sorter-share-20261204-0928`, `available`, 100%,
encrypted) plus a local rehearsal rather than the full three-part drill. The rehearsal ran the whole
chain on a fresh PostgreSQL 17 — all 82 folders applied in order — and then replayed the two `ALTER`s
against a populated table: 3 legacy rows, 3 read `false`, 0 stamped. API `tasks.test.ts` **20 of 20** and
portal `shared-router.test.ts` **13 of 13** re-run on the branch tree before the push.

Route proof after the rollout: `POST /tasks/share` answers **401** (handler mounted, auth refused) against
a **404** control one character off (`/tasks/sharex`).

App artifact: **1.0.36+37** (prod), cut on `release/mobile-1.0.36` at `f059537` (the merge commit plus the
version bump only), APK 64,182,847 bytes, sha256
`f482e11dc9b8d9a1baabc010207f5addb82a9e6eba6b682ee160649c67f3002c`, upload-key signer `CCB4CA39…FF96`.
`verify-mobile-release.py` — **RELEASE OK, 23 of 23 checks**, `flutter analyze` clean, 569 app tests
passing, FLAVOR=prod, client id in 3/3 ABIs, LIVE gate matching `/health` to `49877e72b3a9`. App code is
identical to the `1.0.35+36` build handed over on 3 Dec; this cut exists so the artifact comes from the
merged trunk and its versionCode clears 36. Read out of `libapp.so` in all three ABIs: `Share with my
therapist` and `Delete this task?` present, `Before you start` absent. Local copy:
`/opt/data/okuvu/releases/okuvu-1.0.36+37-prod.apk`; public link
`https://okuvu-releases-562654496378.s3.ap-south-1.amazonaws.com/apk/okuvu-1.0.36.apk`, downloaded back
whole through that URL and re-verified (`PASS: link serves the exact signed APK`).

Still open on this round: the share switch's one new client-facing sentence ("Lets your therapist see
your four boxes and the tasks in them. You can stop sharing anytime.") has not been read by Dr Goswami,
and nothing was checked on a handset — there is no emulator on this host, so the on-device pass is the
operator's.

## Row 26 follow-up — the task sorter says on the therapist's page whether it is shared (10 Dec 2026)

Reported as "the task sorter has no feature mapped to the therapist portal". The mapping exists — the
portal's shared read carries the board — but the section was drawn only while the client's switch was on,
and every client is on the default (off), so the page showed a therapist nothing at all and the feature
looked absent from the portal.

What changed: the "Shared with me" page now always carries a **Task sorter** heading. Off, it says in one
line that the client has not shared it and that nothing in the boxes is readable before they do — no box,
no task, no count. On, it renders the four boxes, the tasks in them and anything written but not sorted,
exactly as before. The page-wide "Nothing is shared right now" panel no longer appears beside a visible
board.

Portal only — no API, no database, no app change. `apps/therapist-portal/src/app/clients/[id]/shared/page.tsx`
(the `{tasks.shared && …}` wrapper became a `<section>` with an off branch, `data-testid="shared-tasks-off"`).
New `src/__tests__/shared-page-tasks.test.tsx` — three cases: the heading renders while off; no box, task
or count while off; four boxes plus the unsorted list once on, with no contradicting "nothing shared" line.
`tsc --noEmit` clean, portal suite **467 of 467**, `next build` exit 0.

Still true after this: the therapist can only read the board. There is no assign-a-task, no mark-done and
no comment from the portal — that is new work, not a switch.
