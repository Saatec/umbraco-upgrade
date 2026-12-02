---
name: guide
description: Generate or regenerate the Umbraco upgrade guide (UPGRADE-GUIDE.md or .umbraco-upgrade/guide.md), an ordered, repeatable list of the steps of this upgrade, from the recorded state, evidence, and decisions.
argument-hint: [project-path]
arguments: [path]
disable-model-invocation: true
allowed-tools: Bash(powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/*) PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/*)
---

# /umbraco-upgrade:guide

Arguments as typed: `$ARGUMENTS`

Outside Claude Code (GitHub Copilot, OpenAI Codex, Cursor), first read [other-tools.md](../upgrade-workflow/references/other-tools.md).

## 1. Validate the arguments

If more than one argument was given, stop and print the usage line below.

Run (from the session's working directory):

```
powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/Resolve-UpgradeArguments.ps1" -Command guide -Path "$path"
```

If no project path was given, leave out `-Path` and its empty value: Windows PowerShell drops an empty argument, and the script then stops with a missing-argument error.

- If `ok` is false, show each error message exactly, show the usage line, and stop.
- Show any warnings to the user before continuing.
- Use `projectRoot` from the output as the project path for every later step.

Usage: `/umbraco-upgrade:guide [project-path]`, for example `/umbraco-upgrade:guide`.

## 2. Write the guide

Load the `umbraco-upgrade:reporting` skill with the Skill tool and follow its "Upgrade guide" section with the project root from step 1. It can run at any point after the first phase: in the middle of an upgrade, the guide covers the phases done so far and says so at the top. It changes nothing but the guide, the recorded location (the first time), and a missing phase summary the user agrees to record.
