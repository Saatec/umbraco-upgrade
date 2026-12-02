# state.json, schema version 1.2.0

Readers accept the same major version. `state.ps1 migrate` upgrades older minors; 1.1.0 adds the optional `verification` section and 1.2.0 the optional `project.guideLocation`, so an older file only gets its version raised (gate 5 does this itself when it records its checklist, and `state.ps1 set` when it records the guide location). The machine-readable schema is `schemas/state.schema.json`.

| Field | Meaning |
|---|---|
| `schemaVersion` | `1.x.y` |
| `plugin` | `name` (always `umbraco-upgrade`) and the plugin `version` that created the file |
| `mode` | `upgrade` (start) or `plan` (plan only). `adopt-plan` turns `plan` into `upgrade` when start reuses a plan-only run; nothing turns it back. |
| `createdAt`, `updatedAt` | UTC timestamps, ISO 8601 |
| `project` | `root` (always `.`), `solution`, `webProject` (relative paths), `stateFolderPolicy`: `undecided`, `commit`, `exclude-local`, `gitignore`; optional `guideLocation` (1.2.0): `undecided`, `project-root` (`UPGRADE-GUIDE.md`, never committed by the plugin), `state-folder` (`.umbraco-upgrade/guide.md`). Missing means undecided. |
| `source` | `umbraco` (version or null), `major`, `generation`, `dotnet` (target frameworks), `database` (`engine`: unknown, sqlserver, localdb, sqlce, sqlite, other; `localCopyDeclared`; `target`: unknown, local, non-local), `evidence` (relative paths), `confidence`: none, low, medium, high, conflict, confirmed-by-user; `verified` |
| `target` | `requested` (from the command), `resolved` (exact version, later), `dotnet`, `lts` and `supportEnds` (each `value`, `source`, `verified`), `verified` |
| `path` | `selection`: pending or selected; `strategy`: pending, in-place, staged, rebuild-with-database-migration, new-install-with-content-transfer; `steps` (`S1`...), `alternatives` (strategy and reason rejected), `decision` (`D-xxx`) |
| `gitBaseline` | `isRepo`, `repoRoot`, `baseBranch`, `baseCommit`, `statusAtStart` (clean, dirty, not-a-repo; fixed at init), `statusEvidence`, `upgradeBranch` |
| `gates` | `discovery`, `versionPath`, `safety`, `planApproval`, `final`; each has `status` and `at`, plus optional `evidence`, `decisions`, `notes`, `pathSelection`, `factsVerified`, `guardSelfTest` (not-run, issued, passed, failed), `canaryNonce`, `rollbackDoc`, `planSha256`, `approval` |
| `phases` | `id` (`P1`...), `title`, `area`, `patterns`, `status` (pending, in-progress, blocked, done, failed, deferred), `acceptanceCriteria` (`id` `P1-AC1`..., `text`, `verification` automated or manual, `status` pending, met, not-met, waived, `evidence`), `startedAt`, `completedAt`, `checkpoint.commit`, `failures` (`at`, `summary`, `recovery`, `evidence`) |
| `approvals` | `id` (`A-001`...), `action`, `scope`, `requestedAt`, `decision` (pending, approved, rejected), `decidedAt`, `consumed`, `note` |
| `decisions` | Decision ids; the text and sources are in `decisions.md` |
| `unresolved` | `id` (`U-001`...), `pattern`, `item`, `proposal` (undecided, port, replace, redesign), `status` (awaiting-user, decided, resolved, deferred) |
| `knowledge` | `baselineVersion` (knowledgeVersion of the versions file used), `refreshedAt` (its verifiedAt when the refreshed copy from the plugin data directory was used, else null) |
| `verification` | Gate 5 only (1.1.0): `composedAt` and `checks`, each with `id` (`V-01`...), `rule`, `category` (build-packages, automated-tests, database-content, content-model, backoffice, backoffice-extensions, auth, integrations-jobs, frontend, logs, deployment-rollback, upgrade-integrity), `title`, `method` (automated or manual), `how`, `steps`, `appliesBecause`, `risk`, `nextStep`, `result` (pending, verified, failed, not-verified), `evidence`, `note`, `recovery`, `recordedAt` |
| `history` | Append-only list of `at`, `event`, `detail` |

## Gate statuses

`pending`, `in-progress`, `passed`, `failed`, `skipped` (safety in plan mode only), `awaiting-approval`, `approved`, `rejected`, `invalidated` (plan changed after approval was requested or given).

## Transition rules enforced by the state module

- A gate can start or pass only when every earlier gate has passed (safety may be `skipped` in plan mode; plan approval counts when `approved`).
- `discovery` passes only with evidence files; `versionPath` only with a requested target, a source version or user confirmation (never while source signals conflict), a resolved target version, the target's LTS status and .NET version, and a selected path with its decision id; `safety` only in upgrade mode, with `guardSelfTest = passed`, a recorded upgrade branch, and a rollback document.
- `planApproval` moves to `awaiting-approval` through `request-plan-approval` (binds the plan hash) and to `approved` or `rejected` through `approve`.
- `adopt-plan` works only in plan mode and only for the same target (the requested or the resolved version). It sets the mode to `upgrade`, sets `safety` and `planApproval` back to `pending` (dropping the plan hash), and records a `plan-adopted` history event. Discovery, the version path, decisions, unresolved items, phases, and the plan files stay.
- Phases are frozen once the plan is approved. A phase starts (`in-progress`) only while the approved plan is unchanged, after gate 3 passed, and when every earlier phase is `done` or `deferred`.
- An acceptance criterion is `met` only with evidence files under `.umbraco-upgrade/`, and `waived` only with the user's words. A phase is `done` only when every acceptance criterion is met or waived and a checkpoint commit is recorded.
- An unresolved item moves to `decided` or `resolved` only with the id of the decision that records the user's answer.
- After execution has started, a new phase list (an amended plan, before its new approval) must keep every phase that has run exactly as recorded and in the same order; only phases that never started may change, and new ones go after them.
- Gate 5 (`final`) starts only in upgrade mode when every phase is `done` or `deferred`, and no phase can start while gate 5 is in progress or passed (set it to `failed` with the reason first, for a follow-up phase). Its checklist is recorded with `verification` while it is in progress. An automated check is `verified` only through `Invoke-Verification.ps1`; a manual check only with evidence and the user's words; `failed` needs the recovery steps; `not-verified` needs the reason. Gate 5 passes only with a checklist, no check `pending` or `failed`, and `report.md` written.
