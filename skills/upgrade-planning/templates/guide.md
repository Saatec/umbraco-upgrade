# Upgrade guide: <project name>

<!-- umbraco-upgrade guide: written by New-Guide.ps1. Do not edit by hand. To change it, record the missing evidence or decision, then run /umbraco-upgrade:guide again. -->

Generated: <UTC date> by umbraco-upgrade <plugin version>
Upgrade: Umbraco <version> on <tfm> to Umbraco <exact version> on <tfm>, path <strategy>
Covers: <the whole upgrade | the phases done so far, and what is not covered yet>

This guide lists the steps of this upgrade in the order to repeat them on another copy or in another environment. It is assembled from the recorded state, evidence, and decisions, and adds no step of its own. Values in angle brackets, such as `<database name>`, are placeholders: fill them in for each environment. Steps marked **not verified** or **deferred** were not proven, or not done, in this upgrade.

## Before you start

- SDKs, the local database copy, the COPY_ONLY backup command (with placeholders), and the upgrade branch.

## Framework and packages

| Package | Old version | New version | Replacement | Projects |
|---|---|---|---|---|

- Project-file changes from the checkpoint commits (TargetFramework and other property lines). Added packages include direct references for former transitive dependencies.

## Code changes in phase order

- Per phase: the before and after pattern in general form, the files touched, the decision ids, the settings and commands of the code work, and the files of the checkpoint commit.

## Database step

- The snapshot, the settings for the first start, the commands with the log lines and warnings to expect, and the data changes the phases recorded (what the migration changed or dropped).

## After the migration

- The settings and commands recorded for after the migration (for example model regeneration, Razor compilation, block label rewrites, content imports or exports).

## Per-environment checklist

- Everything other environments still need: deferred phases first, then database and after-migration steps, follow-ups, open items, and checks not verified here.

## Follow-ups for the next major

| API | Message | Files | Warnings |
|---|---|---|---|

## Rollback

- A short summary that links `rollback.md`.
