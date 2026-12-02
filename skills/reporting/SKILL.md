---
name: reporting
description: Internal report and guide writer for the umbraco-upgrade workflow. Assembles .umbraco-upgrade/report.md (New-Report.ps1) and the upgrade guide (New-Guide.ps1) from state, evidence, and decisions. Loaded by /umbraco-upgrade:report, /umbraco-upgrade:guide, and the verification skill.
user-invocable: false
---

# Report and upgrade guide

Both files are assembled by scripts, so they show exactly what state and the evidence record. The caller says which section to follow: "Report", "Upgrade guide", or both.

## Report

Template: `${CLAUDE_PLUGIN_ROOT}/skills/upgrade-planning/templates/report.md` (the script follows its sections and table headers).

1. `powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/New-Report.ps1" -ProjectRoot "<root>"`. If `ok` is false, show `error` and stop.
2. Tell the user where `report.md` is, its `status`, and `counts` (verified automatically, verified manually, not verified). If `missingEvidence` is not zero, say that some evidence the state cites is missing and that `/umbraco-upgrade:resume` reports which.
3. Point out the "Not verified" section and the manual follow-ups. Do not summarize anything as verified that the report lists under "Not verified".

## Upgrade guide

The guide lists the steps of this upgrade in order, so a colleague can repeat them on another copy or in another environment: before you start, framework and packages, code changes per phase, the database step, after the migration, a per-environment checklist, follow-ups for the next major (CS0618 warnings of the final build), and rollback. Template: `${CLAUDE_PLUGIN_ROOT}/skills/upgrade-planning/templates/guide.md`. It is built from the per-phase summaries (`evidence/<P>/<p>-summary.md`), state, `decisions.md`, the package check, the checkpoint commits, and the build logs.

1. **Where to write it (ask once).** Run `state.ps1 get -ProjectRoot "<root>" -Field project`. If `guideLocation` is missing or `undecided`, ask the user in one short question:
   - `UPGRADE-GUIDE.md` in the project root (the default): easy to find and share. The plugin never commits it; commit it yourself when you merge the upgrade.
   - `.umbraco-upgrade/guide.md`: kept with the other upgrade files.

   Stop and wait for the answer. Record it with `state.ps1 set -ProjectRoot "<root>" -Section project -Set "guideLocation=project-root"` (or `guideLocation=state-folder`). Once it is recorded, do not ask again; change it only when the user asks.
2. `powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/New-Guide.ps1" -ProjectRoot "<root>"`. If `ok` is false, show `error` and stop. A plan-only run has no guide: nothing was executed.
3. Tell the user where the guide is (`file`), and `note` when it is set. If `notCovered` is not empty, say that the guide covers only the phases done so far.
4. If `missingEvidence` is not empty, name each path and its problem: that phase has a gap in the guide. Offer to fill it: write the summary from `${CLAUDE_PLUGIN_ROOT}/skills/upgrade-planning/templates/phase-summary.md` using only what the phase's checkpoint commit (`git show --stat <commit>`, then its diff), its evidence, and `decisions.md` record, show it to the user, and save it with `Write-Evidence.ps1 -ProjectRoot "<root>" -Folder <P> -Name <p>-summary.md -SourceFile "<file under .umbraco-upgrade/tmp/>" -RemoveSource`. Then run step 2 again.

## Rules

- Never edit `report.md` or the guide by hand, and never add claims or steps the state and evidence do not record. To change what they say, record the missing results, evidence, or decisions first, then run the script again.
- The report links to evidence and copies none of it. Both texts are redacted before they are written; a value that looks like a secret shows as `(redacted)` in the guide. Never paste secrets, connection strings, or configuration values into chat when you summarize them.
- Both can be regenerated at any point. Each run replaces the file. The guide refuses to replace an `UPGRADE-GUIDE.md` the plugin did not write.
