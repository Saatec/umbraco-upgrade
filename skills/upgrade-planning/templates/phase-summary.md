# <phase id> summary: <phase title>

Written at the end of every phase, before the checkpoint, as `evidence/<phase id>/<phase id in lower case>-summary.md` (for example `evidence/P2/p2-summary.md`). `New-Checkpoint.ps1` refuses a phase without it, and `New-Guide.ps1` reads its four sections to build the upgrade guide. Keep the four headings and the table headers exactly as they are. In a section with nothing to record, leave the table without rows or write "None.".

Write only what this phase did. Never write a real configuration value, connection string, key, or password: use a placeholder in angle brackets, such as `<server time zone>`. A value that is the same everywhere (for example `true`) may stay.

## Changes

One row per change. File: a path relative to the project root (several separated by `;`), or `(database)` for a change to data (what the migration changed or dropped, or a later rewrite). Before and After: the pattern in general form, not copied code, for example `SaveAndPublish(content)` and `SaveAndPublish(content, [])`. Decision: the `D-xxx` id, or `-`.

| File | Before | After | Decision |
|---|---|---|---|

## Settings used

Stage: `code` (part of the code and package work), `database` (needed for the first start that runs the database migration), or `after-migration` (needed after the migration). Value: a placeholder for anything that differs per environment.

| Setting | Value | Stage | Why |
|---|---|---|---|

## Commands run

Stage as above. What to expect: the log lines and warnings that show the step worked, and warnings that are expected.

| Command | Stage | Result | What to expect |
|---|---|---|---|

## Follow-ups

- <what other environments still need after this phase, or work left for later>
