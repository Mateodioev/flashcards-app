# Concurrent image import
Branch: `feature/concurrent-image-import`; delivery strategy: `ask-on-risk`; forecast: about 1,400 authored changed lines across four implementation slices.
Test runner: `flutter test --no-pub`; focused tests plus `flutter analyze` and the full suite per work unit.

## Specs

- S1: User request verbatim: "Plan how to execute multiple image-to flashcard at the same time, like I choose a image, its send to a background process and apears in a list in "charging" like status, when finished it changes the status to review and save". Implement as an in-app concurrent queue while the import screen is open, not an Android service or persistence after process death. Use one course/theme per batch and at most two active jobs.
- S2: Accepted TODO scope: define `ImageImportJob` with independent states `queued`, `processing`, `review`, `saving`, `saved`, `failed`; extract the existing encode → AI request → parse pipeline; add a Riverpod `ImageImportController`; FIFO scheduling; no updates from late completions or disposed jobs.
- S3: Accepted TODO scope: use multi-image selection, preserve downscaling/compression/config validation, show every job with its own status and error, allow adding images during processing, support out-of-order completion, and avoid retaining base64 payloads in completed jobs.
- S4: Accepted TODO scope: review/edit/save each job independently while other jobs continue; save only approved drafts; retries affect only their own job; save retry must not call the AI again; successful saves invalidate cards and contribute to the existing course-list result.
- S5: Accepted TODO scope: tests must cover out-of-order completion, per-job failures, processing retry, save-only retry, no unreviewed persistence, safe disposal, and a real-isolate multi-image success flow without fixed sleeps. Finish with `flutter analyze`, the full suite, independent concurrency verification, native review when required, and updated user-facing instructions.

## Tasks

- [x] T0 (S1-S5) Existing isolate foundation, route: inline; commit `51c9e42`; real-isolate success/failure/lifecycle tests, 466 suite tests passed, final native reliability review zero findings.
- [x] T1 (S1-S2, S5) Extract a reusable single-image job runner and define immutable job/result models with focused behavioral tests; route: inline; status: complete; Risk: item 4 (async isolate handoff); commit `83ad5ce`; native review: granted, zero findings, acknowledged.
- [x] T2 (S1-S2, S5) Implement the Riverpod queue controller with FIFO scheduling, two active jobs, retries and stale/disposal guards; route: inline; status: complete; Risk: item 4 (parallel async job ordering); commit: this work unit.
- [ ] T3 (S1-S3, S5) Add multi-image selection and the queue list with independent status/error rendering and additional-image enqueueing; route: inline; Risk: item 4 (out-of-order UI updates); commit pending.
- [ ] T4 (S1, S4-S5) Connect per-job review/edit/save/retry and aggregate successful results while preserving mandatory approval; route: inline; Risk: item 4 (save and completion coordination); commit pending.
- [ ] T5 (S3-S5) Complete real-isolate multi-image tests, instructions and final full verification; route: inline; Risk: item 4 (real async scheduling); commit pending.

## Log

- L1: Original user request verbatim: "Plan how to execute multiple image-to flashcard at the same time, like I choose a image, its send to a background process and apears in a list in "charging" like status, when finished it changes the status to review and save".
- L2: User correction verbatim: "Divide in a todos". The resulting four-group TODO list established the accepted scope above.
- L3: User authorization verbatim: "Fine, execute it".
- L4: User continuation verbatim: "Go it".
- Branch created at the existing clean `51c9e42` isolate-foundation commit. Previous full-suite evidence: 466 passed / 4 skipped. Committed assessment against `5af3cce`: medium / `under_budget`; previous working-candidate native review was granted, completed with zero findings and acknowledged.
- Routes are inline because there are no independent parallel writer units or context-backstop reasons; behavior, tests and docs remain together per task.
- Explorer handoff confirmed `pickMultiImage` is available, class-based `@riverpod` controllers require `dart run build_runner build -d`, and the queue should live under `lib/presentation/import/`. Preserve top-level isolate helpers, `createCard`, the screen constructor seams and the `({int count, String theme})` route result. Picker calls need serialization and platform-error handling; per-job saves need an in-flight guard, and provider invalidation must not be lost on disposal.
- T1 started. Files planned: presentation import job model, single-image runner and focused tests. The accepted screen-open scope means an auto-dispose controller; aggregate route results must include system back rather than popping per job.
- T1 evidence: RED missing model/runner, then 7 focused tests GREEN; regression focus after immutable-list regression 67 passed; full suite 474 passed / 4 skipped; `flutter analyze` clean. Independent verifier found one mutable-drafts blocker; durable regression reproduced RED, defensive `List.unmodifiable` copies fixed it, and the blocker-only recheck passed in fresh scratch. No advisories remain. Rollback boundary: remove the new `lib/presentation/import/` model/runner and its tests; existing single-image UI remains unchanged. Commit `83ad5ce` (410 added lines, naturally slightly above the advisory slice heuristic due to seven focused tests and the feature specification). Native review for the full open slice through T1 was granted, approved with zero findings and acknowledged; reviewed boundary advanced to `83ad5ce`.
- T2 started: class-based auto-dispose Riverpod controller, two active jobs, per-attempt identity and private source bytes retained only for failed/queued work; review-ready jobs discard source and base64 references. Existing settings/card repository providers will be reused rather than introducing parallel configuration or persistence paths.
- T2 evidence: RED missing generated controller, then six behavioral controller tests GREEN; full suite 480 passed / 4 skipped; `flutter analyze` clean. Independent concurrency verification found a valid configured-read/null-client race; its regression reproduced RED, explicit configuration failure plus retry was added, and both durable and independent blocker probes passed in scratch. No advisories remain. Rollback boundary: remove the new queue controller/generated provider and its tests plus optional runner filename metadata; T1 remains valid.
