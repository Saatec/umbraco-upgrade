<#
.SYNOPSIS
  Writes the upgrade guide (UPGRADE-GUIDE.md in the project root, or .umbraco-upgrade/guide.md) from state, the
  per-phase summaries, decisions.md, the gate 4 package check, the checkpoint commits, and the build logs.

.DESCRIPTION
  Follows skills/upgrade-planning/templates/guide.md: before you start, framework and packages, code changes in
  phase order, the database step, after the migration, a per-environment checklist, follow-ups for the next major
  (CS0618 warnings of the final build log, grouped by API), and rollback. It adds no step of its own, marks what
  the state lists as not verified or deferred, and redacts the text before it is written. Mid-upgrade it covers the
  phases done so far and says so at the top. Each run replaces the guide.
  Refuses in plan mode, before gate 3 passed, while the location (state project.guideLocation) is not decided, and
  when UPGRADE-GUIDE.md exists in the project root but was not written by this script. A done phase without a valid
  summary (evidence/<P>/<p>-summary.md) is listed in missingEvidence. Changes nothing else. Prints JSON:
  { ok, file, sections, missingEvidence, ... }.
#>
[CmdletBinding()]
param([string]$ProjectRoot = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
Import-Module (Join-Path $PSScriptRoot 'lib/Compat.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'lib/Redaction.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'lib/State.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'lib/Guide.psm1') -DisableNameChecking

try {
    if (-not $ProjectRoot) { $ProjectRoot = (Get-Location).ProviderPath }
    $root = Resolve-FullPath $ProjectRoot.Trim().Trim('"', "'")
    if (-not (Test-StateExists $root)) { throw 'No upgrade state in this project.' }
    $g = New-UpgradeGuide -ProjectRoot $root
    $path = Join-Path $root $g.relativePath
    if ([System.IO.File]::Exists($path) -and -not (Test-GuideMarker $path)) { throw "$($g.relativePath) already exists and was not written by the plugin. Move or rename it yourself, or choose .umbraco-upgrade/guide.md (state.ps1 set -Section project -Set ""guideLocation=state-folder""), then run the guide again." }
    Write-AtomicTextFile -Path $path -Content $g.text
    $missing = @($g.missingEvidence)
    $note = $null
    if ($missing.Count) { $note = "$($missing.Count) done phase(s) have no valid summary, so the guide has gaps. Record each summary with Write-Evidence.ps1, then run the guide again." }
    elseif (@($g.notCovered).Count) { $note = 'The upgrade is not finished: the guide covers the phases done so far. Run it again after the upgrade.' }
    elseif (-not $g.complete) { $note = 'Final verification (gate 5) has not passed, so the guide marks the result as not verified. Run it again after gate 5.' }
    Write-JsonOutput ([ordered]@{ ok = $true; file = $path; relativePath = $g.relativePath; complete = $g.complete; covered = @($g.covered); notCovered = @($g.notCovered)
        sections = @($g.sections); missingEvidence = $missing; redacted = $g.redacted; note = $note })
    exit 0
} catch {
    Write-JsonOutput ([ordered]@{ ok = $false; error = (Protect-Text $_.Exception.Message) })
    exit 1
}
