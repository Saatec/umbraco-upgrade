# Changelog

All notable changes to this plugin are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [semantic versioning](https://semver.org/). Releases are tagged with `claude plugin tag` as `umbraco-upgrade--v<version>`.

## [Unreleased]

## [0.4.0] - 2026-12-02

### Added

- `/umbraco-upgrade:guide [project-path]` writes an upgrade guide: the steps of this upgrade in order, so a colleague can repeat them on another copy or in another environment. Sections: before you start (SDK, local database copy, a `COPY_ONLY` backup command with placeholders, the upgrade branch), framework and packages (old and new versions, replacements, added direct references, project-file changes), code changes in phase order (before and after in general form, files, decision ids), the database step (snapshot, first-start settings, commands, log lines to expect, data changes), after the migration, a checklist per environment (deferred phases first), follow-ups for the next major (CS0618 warnings of the final build, grouped by API), and rollback.
- `scripts/New-Guide.ps1` (`lib/Guide.psm1`) assembles the guide from state, the phase summaries, `decisions.md`, the gate 4 package check, the checkpoint commits, and the build logs. It adds no step of its own, marks deferred and not verified steps, and redacts the text: a value that looks like a secret shows as `(redacted)`. It prints `{ ok, file, sections, missingEvidence, ... }`.
- Gate 5 writes the guide after it passes and tells you where it is. In the middle of an upgrade the command covers the phases done so far and says so at the top.
- The first time, the plugin asks where to write the guide: `UPGRADE-GUIDE.md` in the project root (the default) or `.umbraco-upgrade/guide.md`. The answer is kept in state. The plugin never commits `UPGRADE-GUIDE.md`, and never overwrites one it did not write.
- Phase summaries: each phase writes `evidence/<P>/<p>-summary.md` from `skills/upgrade-planning/templates/phase-summary.md` before its checkpoint (changes with before, after, and decision id; settings and commands, each marked code, database, or after-migration; follow-ups). The guide is built from them.
- Eval case `guide-command` (E11).

### Changed

- `New-Checkpoint.ps1` refuses a phase without a valid summary. An upgrade already in progress needs a summary for each phase it still checkpoints. For phases done before 0.4.0, the guide lists the missing summaries in `missingEvidence`, and `/umbraco-upgrade:guide` offers to write them from the checkpoint commits and `decisions.md`.
- State schema 1.2.0: optional `project.guideLocation`. `state.ps1 migrate`, and `state.ps1 set` when it records the location, raise older files.

## [0.3.0] - 2026-11-27

### Changed

- `/umbraco-upgrade:start` reuses a plan made by `/umbraco-upgrade:plan` for the same target (the requested or the resolved version) instead of refusing it. It first compares the plan with the repository and the files as they are now (`Test-StateReality.ps1`, read-only) and asks about every difference. Then `state.ps1 adopt-plan` turns the plan-only run into an upgrade run: discovery, the version and path, decisions, unresolved items, phases, and the plan files stay; gates 3 and 4 go back to pending. Gate 3 runs, gate 4 updates the gate 3 section of `plan.md` and asks for approval again. Before, `start` stopped and you had to move the folder away, and discovery ran a second time. A plan for another target is still refused, with the command that uses it.
- A plan-only `.umbraco-upgrade/` folder policy of `exclude-local` is applied when `start` reuses the plan.
- The resume position of a finished plan-only run, the plan-mode guard message, and the `plan` command now point to `start` with the planned target.

### Added

- For maintainers and contributors: `/fix-issue <issue-number>` in `.claude/skills/fix-issue/`. In a clone of this repository it turns one GitHub issue into a fix on its own branch, with the test written first and the checks run. It treats the issue text as data, waits for the user's go, and never pushes or posts. Plugin users do not get it.

## [0.2.0] - 2026-11-25

### Added

- Experimental support for GitHub Copilot (CLI and VS Code agent mode), OpenAI Codex, and Cursor: plugin manifests for each tool (`.github/plugin/plugin.json`, `.codex-plugin/plugin.json`, `.cursor-plugin/plugin.json`) and marketplace files (`.agents/plugins/marketplace.json`, `.cursor-plugin/marketplace.json`).
- The hook scripts take `-HostTool copilot|codex|cursor`: `HostAdapter.psm1` converts each tool's hook input to the Claude Code shape and writes decisions in the tool's own output format. Without `-HostTool` nothing changes for Claude Code.
- `Install-HostHooks.ps1` writes the safety hooks into a project for Copilot (`.github/hooks/umbraco-upgrade.json`) or Codex (merged into `.codex/hooks.json`), with absolute script paths, excluded from git. Cursor loads `hooks/cursor-hooks.json` from the plugin.
- `skills/upgrade-workflow/references/other-tools.md`: how the skills read outside Claude Code (paths, data folder, subagents, hooks, approvals, secrets). Each command skill points to it and has Codex metadata that keeps it user-invoked.

- `/umbraco-upgrade:feedback [project-path]`: after an upgrade, compares the plan and discovery with what changed since the base commit (`Compare-UpgradeOutcome.ps1`), goes through each difference with the user, and writes `.umbraco-upgrade/feedback.md`, a draft for the issue forms. `Test-FeedbackDraft.ps1` checks the draft for names derived from the project, email addresses, hosts, local paths, and secrets. Nothing is posted.

### Changed

- Display name: Umbraco Upgrader. The plugin id stays `umbraco-upgrade`.

## [0.1.0] - 2026-11-23

First release.

### Commands

- `/umbraco-upgrade:start <target-version> [project-path]`: gates 1 to 4, a stop for plan approval, then plan execution phase by phase and gate 5.
- `/umbraco-upgrade:plan <target-version> [project-path]`: discovery and plan only; writes nothing outside `.umbraco-upgrade/`.
- `/umbraco-upgrade:resume [project-path]`: reconciles the recorded state with the repository and the files, reports every difference and asks, then continues from the recorded position.
- `/umbraco-upgrade:verify [project-path]`: gate 5 final verification after the last phase, or an interim check of an upgrade in progress.
- `/umbraco-upgrade:report [project-path]`: writes `report.md` from state, evidence, and decisions at any point.
- `/umbraco-upgrade:update-knowledge`: refreshes version knowledge into the plugin data directory and writes a maintainer patch; reports upcoming majors (prereleases on NuGet and pre-release documentation spaces).

### Workflow

- Fixed gates: discovery, version and path, safety setup (upgrade branch, rollback plan, guard self-test), plan approval, final verification and report.
- Adaptive phases composed from discovery and the selected path, each with acceptance criteria, evidence, and a checkpoint commit.
- Path selection over in-place, staged, rebuild-with-database-migration, and new-install-with-content-transfer strategies, with alternatives and sources recorded.
- Package compatibility from NuGet metadata and the package knowledge: a CMS range counts only when the dependency package has a release of the target major; renamed first-party packages and packages without a successor are named as such.
- Discovery that reports and skips files it cannot read (including paths of 260 characters or more on Windows PowerShell 5.1), and that does not report the stock files of the 7 and 8 core packages as customizations.
- Seven migration skills (application framework, custom code, content and database, packages and backoffice, configuration and integrations, build and tests, deployment rehearsal) and three subagents (inventory analyst, documentation researcher, independent verifier).
- Gate 5 checklist composed from what discovery found, automated checks recorded only by script, manual checks recorded only with the user's words, and a report that separates verified automatically, verified manually, and not verified.
- Resume reconciliation that never repairs or repeats a phase on its own.

### Safety

- PreToolUse guard for shell, file-write, and database MCP tools in upgrade projects: blocks force pushes, history rewrites, branch deletion, discarding changes, non-local database commands, deployments, and printing secrets; asks before pushes, site starts, migrations, package removal, CI and deployment edits, writes outside the project, and deleting tracked project files.
- PostToolUse redaction of secret values in reads of settings files and in Grep, Bash, and PowerShell output.
- SessionStart note in upgrade projects.
- Hooks are inactive outside projects that contain `.umbraco-upgrade/state.json`.

### Knowledge

- Version knowledge for Umbraco 7 to 18 and .NET 5.0 to 10.0, path rules, and package mappings, each fact with its source, status, and verification date (verified 2026-10-14; latest releases updated 2026-11-05).
- A registry of 88 customization patterns with detectors, impacts, and handling options per target generation, each cited or marked as a hypothesis.
- Pattern `content.block-label-templates`: Block List and Block Grid labels written as AngularJS templates (`{{ }}`), which the upgrade to 14 and later leaves unchanged and the backoffice shows as raw text. `Test-DatabaseHealth.ps1` lists them on the local copy, discovery finds them in serialized configuration files, and the database phase of the step that crosses 14 checks that none are left (`appliesWhen.stepCrosses`). Found on a 13.10.1 to 17.8.1 upgrade.

### Contributing

- `CONTRIBUTING.md` and GitHub issue forms for missed customizations, wrong version or package information, and bugs, with rules for keeping client data out of public issues and a private route for security problems.

### Known limitations

- Tested on Windows with Windows PowerShell 5.1 only. PowerShell 7, macOS, and Linux are untested.
- The `claude plugin eval` cases are written but have not been run.
- LTS status for 7 to 10 and all support and end-of-life dates are from a secondary source until confirmed on the official page.
