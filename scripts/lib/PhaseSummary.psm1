# PhaseSummary.psm1 - reads and checks the per-phase summary evidence/<P>/<p>-summary.md, written from
# skills/upgrade-planning/templates/phase-summary.md at the end of every phase. New-Checkpoint.ps1 requires it;
# New-Guide.ps1 reads its four sections (Changes, Settings used, Commands run, Follow-ups) instead of free text.

Set-StrictMode -Version 2.0
Import-Module (Join-Path $PSScriptRoot 'Compat.psm1') -DisableNameChecking

$script:Sections = [ordered]@{
    'Changes' = @('File', 'Before', 'After', 'Decision')
    'Settings used' = @('Setting', 'Value', 'Stage', 'Why')
    'Commands run' = @('Command', 'Stage', 'Result', 'What to expect')
    'Follow-ups' = $null
}
$script:Stages = @('code', 'database', 'after-migration')

function Get-PhaseSummaryPath {
    # Path relative to .umbraco-upgrade/, for example evidence/P2/p2-summary.md.
    param([Parameter(Mandatory)][string]$PhaseId)
    return "evidence/$PhaseId/$($PhaseId.ToLowerInvariant())-summary.md"
}

function Split-TableRow {
    # Cells of one Markdown table row; '\|' stays a literal pipe inside a cell.
    param([string]$Line)
    $t = $Line.Trim()
    if ($t.StartsWith('|')) { $t = $t.Substring(1) }
    if ($t.EndsWith('|') -and -not $t.EndsWith('\|')) { $t = $t.Substring(0, $t.Length - 1) }
    $mark = [char]0x1F
    $cells = @(($t.Replace('\|', [string]$mark) -split '\|') | ForEach-Object { $_.Replace([string]$mark, '|').Trim() })
    return ,$cells
}

function Test-PlaceholderText { param([string]$Text) return ($Text.Trim() -match '^<[^<>]+>$') }

function Read-PhaseSummary {
    # Returns @{ path; exists; errors; changes; settings; commands; followUps }. Rows are ordered hashtables with
    # the template's column names in lower camel case (file, before, after, decision; setting, value, stage, why;
    # command, stage, result, expect). Template placeholder rows and bullets, and a "None." bullet, are skipped.
    param([Parameter(Mandatory)][string]$StateDir, [Parameter(Mandatory)][string]$PhaseId)
    $rel = Get-PhaseSummaryPath $PhaseId
    $out = [ordered]@{ path = $rel; exists = $false; errors = @(); changes = @(); settings = @(); commands = @(); followUps = @() }
    $full = Join-Path $StateDir $rel
    if (-not [System.IO.File]::Exists($full)) { return $out }
    $out.exists = $true
    $errors = New-Object System.Collections.ArrayList
    $found = [ordered]@{}
    $current = $null
    foreach ($line in ((Read-TextFile $full) -split '\r?\n')) {
        if ($line -match '^##\s+(.+?)\s*$') {
            $h = $Matches[1]
            $current = $null
            foreach ($k in $script:Sections.Keys) { if ($k -ieq $h) { $current = $k } }
            if ($current) {
                if ($found.Contains($current)) { [void]$errors.Add("section '$current' appears twice") }
                $found[$current] = New-Object System.Collections.ArrayList
            }
            continue
        }
        if ($current) { [void]$found[$current].Add($line) }
    }
    $order = @($found.Keys)
    $expected = @($script:Sections.Keys | Where-Object { $order -contains $_ })
    foreach ($k in $script:Sections.Keys) { if (-not $found.Contains($k)) { [void]$errors.Add("section '## $k' is missing") } }
    if (($order -join '|') -ne ($expected -join '|')) { [void]$errors.Add('sections are not in the template order (Changes, Settings used, Commands run, Follow-ups)') }
    $keys = @{ 'Changes' = @('file', 'before', 'after', 'decision'); 'Settings used' = @('setting', 'value', 'stage', 'why'); 'Commands run' = @('command', 'stage', 'result', 'expect') }
    $rows = @{ 'Changes' = (New-Object System.Collections.ArrayList); 'Settings used' = (New-Object System.Collections.ArrayList); 'Commands run' = (New-Object System.Collections.ArrayList) }
    foreach ($k in @($found.Keys)) {
        if ($k -eq 'Follow-ups') {
            $bullets = New-Object System.Collections.ArrayList
            foreach ($l in $found[$k]) {
                if ($l -match '^\s*[-*]\s+(?:\[[ xX]\]\s+)?(.+)$' -and -not (Test-PlaceholderText $Matches[1]) -and $Matches[1].Trim() -notmatch '^(none|n/a)\.?$') { [void]$bullets.Add($Matches[1].Trim()) }
            }
            $out.followUps = @($bullets)
            continue
        }
        $table = @($found[$k] | Where-Object { $_.Trim().StartsWith('|') })
        if ($table.Count -eq 0) { continue }
        $header = Split-TableRow $table[0]
        $want = $script:Sections[$k]
        if (($header -join '|') -ine ($want -join '|')) { [void]$errors.Add("section '$k' has the table header '| $($header -join ' | ') |'; the template's is '| $($want -join ' | ') |'"); continue }
        if ($table.Count -lt 2 -or $table[1] -notmatch '^\s*\|[\s\-:|]+\|\s*$') { [void]$errors.Add("section '$k' has no separator row under its table header"); continue }
        for ($i = 2; $i -lt $table.Count; $i++) {
            $cells = Split-TableRow $table[$i]
            if ($cells.Count -ne $want.Count) { [void]$errors.Add("section '$k' row $($i - 1) has $($cells.Count) cells, not $($want.Count)"); continue }
            if (@($cells | Where-Object { $_ -and -not (Test-PlaceholderText $_) }).Count -eq 0) { continue }
            $row = [ordered]@{}
            for ($c = 0; $c -lt $want.Count; $c++) { $row[$keys[$k][$c]] = $cells[$c] }
            if ($row.Contains('stage')) {
                $row['stage'] = ([string]$row['stage']).Trim('`').ToLowerInvariant()
                if ($script:Stages -notcontains $row['stage']) { [void]$errors.Add("section '$k' row $($i - 1): stage '$($cells[$keys[$k].IndexOf('stage')])' is not one of $($script:Stages -join ', ')"); continue }
            }
            [void]$rows[$k].Add($row)
        }
    }
    $out.changes = @($rows['Changes'])
    $out.settings = @($rows['Settings used'])
    $out.commands = @($rows['Commands run'])
    $out.errors = @($errors)
    return $out
}

function Get-PhaseSummaryTemplatePath {
    return (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'skills/upgrade-planning/templates/phase-summary.md')
}

Export-ModuleMember -Function Get-PhaseSummaryPath, Read-PhaseSummary, Get-PhaseSummaryTemplatePath
