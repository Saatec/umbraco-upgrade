# Guide.psm1 - assembles the upgrade guide (UPGRADE-GUIDE.md in the project root, or .umbraco-upgrade/guide.md)
# from state, the per-phase summaries, decisions.md, the gate 4 package check, the checkpoint commits, and the build
# logs, in the section order of skills/upgrade-planning/templates/guide.md. Every line comes from one of those
# sources: the guide adds no step of its own. The whole text goes through redaction before it is written.

Set-StrictMode -Version 2.0
Import-Module (Join-Path $PSScriptRoot 'Compat.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'Redaction.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'Git.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'State.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'Report.psm1') -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'PhaseSummary.psm1') -DisableNameChecking

$script:PluginRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$script:Marker = '<!-- umbraco-upgrade guide:'
$script:ProjectFileRx = '(?i)(\.(cs|vb|fs)proj|(^|/)Directory\.(Packages|Build)\.props|(^|/)packages\.config)$'
$script:MaxListed = 40

function Get-GuideTemplatePath { return (Join-Path $script:PluginRoot 'skills/upgrade-planning/templates/guide.md') }

function Test-GuideMarker {
    # True when the file was written by New-Guide.ps1 (its marker comment is in the first lines).
    param([Parameter(Mandatory)][string]$Path)
    if (-not [System.IO.File]::Exists($Path)) { return $false }
    $head = @((Read-TextFile $Path) -split '\r?\n' | Select-Object -First 5)
    return [bool](@($head | Where-Object { $_.StartsWith($script:Marker) }).Count)
}

function Protect-GuideValue {
    # A value that redaction would change is replaced as a whole, so a table row or inline code stays intact (the
    # redaction of a whole line would cut the row at the secret).
    param([string]$Text)
    if ((Protect-Text $Text) -ne $Text) { $script:ValueRedacted = $true; return '(redacted)' }
    return $Text
}

function ConvertTo-GuideCell {
    # One table cell: one line, redacted, pipes escaped, never empty.
    param($Value)
    $t = Protect-GuideValue ((([string]$Value) -replace '\r?\n', ' ').Trim())
    $t = $t -replace '(?<!\\)\|', '\|'
    if (-not $t) { return '-' }
    return $t
}

function Format-GuideTable {
    param([string[]]$Header, $Rows)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('| ' + ($Header -join ' | ') + ' |')
    [void]$lines.Add('|' + (($Header | ForEach-Object { '---' }) -join '|') + '|')
    foreach ($r in @($Rows)) { [void]$lines.Add('| ' + ((@($r) | ForEach-Object { ConvertTo-GuideCell $_ }) -join ' | ') + ' |') }
    return ,($lines.ToArray())
}

function Format-Code {
    # Inline code; a value that holds a backtick is wrapped in double backticks.
    param([string]$Text)
    $t = Protect-GuideValue (($Text -replace '\r?\n', ' ').Trim())
    if ($t -match '^`([^`]+)`$') { $t = $Matches[1] }
    if ($t.Contains('`')) { return ('`` ' + $t + ' ``') }
    return ('`' + $t + '`')
}

function Get-CheckpointCommit {
    param($Phase)
    if ($Phase.Contains('checkpoint') -and $Phase['checkpoint'] -and $Phase['checkpoint']['commit']) { return [string]$Phase['checkpoint']['commit'] }
    return $null
}

function Invoke-GitLines {
    # stdout lines, or $null when git fails.
    param([string]$Root, [string[]]$Arguments)
    $r = Invoke-GitCommand -Root $Root -Arguments $Arguments -TimeoutSeconds 120
    if ($r.exitCode -ne 0) { return $null }
    return ,@($r.stdout)
}

function ConvertTo-SafeXml {
    param([string]$Text)
    $settings = New-Object System.Xml.XmlReaderSettings
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $reader = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader($Text)), $settings)
    try { $doc = New-Object System.Xml.XmlDocument; $doc.XmlResolver = $null; $doc.Load($reader); return $doc } finally { $reader.Close() }
}

function Get-PackageReferencesAtCommit {
    # Direct package references in the project files of one commit: lower-case id -> @{ id; versions; files }.
    param([string]$Root, [string]$Commit)
    $out = @{}
    $files = Invoke-GitLines $Root @('ls-tree', '-r', '--name-only', $Commit)
    if ($null -eq $files) { return $null }
    $files = @($files | Where-Object { $_ -match $script:ProjectFileRx -and $_ -notmatch '(?i)^\.umbraco-upgrade/' })
    $docs = @{}
    foreach ($f in $files) {
        $text = Invoke-GitLines $Root @('show', "${Commit}:./$f")
        if ($null -eq $text) { continue }
        try { $docs[$f] = ConvertTo-SafeXml ($text -join "`n") } catch { continue }
    }
    $central = @{}
    foreach ($f in @($docs.Keys | Where-Object { [System.IO.Path]::GetFileName($_) -ieq 'Directory.Packages.props' })) {
        foreach ($n in @($docs[$f].SelectNodes("//*[local-name()='PackageVersion']"))) { $central[([string]$n.GetAttribute('Include')).ToLowerInvariant()] = @([string]$n.GetAttribute('Version'), $f) }
    }
    $add = {
        param([string]$Id, [string]$Version, [string]$File)
        $k = $Id.ToLowerInvariant()
        if (-not $out.ContainsKey($k)) { $out[$k] = [ordered]@{ id = $Id; versions = (New-Object System.Collections.ArrayList); files = (New-Object System.Collections.ArrayList) } }
        if ($Version -and -not $out[$k].versions.Contains($Version)) { [void]$out[$k].versions.Add($Version) }
        if (-not $out[$k].files.Contains($File)) { [void]$out[$k].files.Add($File) }
    }
    $used = @{}
    foreach ($f in @($docs.Keys | Sort-Object)) {
        $name = [System.IO.Path]::GetFileName($f)
        if ($name -match '(?i)\.(cs|vb|fs)proj$') {
            foreach ($n in @($docs[$f].SelectNodes("//*[local-name()='PackageReference']"))) {
                $id = [string]$n.GetAttribute('Include'); if (-not $id) { continue }
                $v = [string]$n.GetAttribute('Version')
                if (-not $v) { foreach ($c in $n.ChildNodes) { if ($c.LocalName -eq 'Version') { $v = $c.InnerText.Trim() } } }
                if (-not $v -and $central.ContainsKey($id.ToLowerInvariant())) { $v = $central[$id.ToLowerInvariant()][0]; $used[$id.ToLowerInvariant()] = $true }
                & $add $id $v $f
            }
        } elseif ($name -ieq 'packages.config') {
            foreach ($n in @($docs[$f].SelectNodes("//*[local-name()='package']"))) {
                $id = [string]$n.GetAttribute('id'); if ($id) { & $add $id ([string]$n.GetAttribute('version')) $f }
            }
        }
    }
    # Central versions no project references still count: they are what the props file pins.
    foreach ($k in $central.Keys) { if (-not $used.ContainsKey($k) -and -not $out.ContainsKey($k)) { & $add $k $central[$k][0] $central[$k][1] } }
    return $out
}

function Get-ProjectFileLineChanges {
    # Lines removed and added in project files between two commits, other than package references (those are in the
    # package table). Returns an ordered map file -> list of @{ kind; text }.
    param([string]$Root, [string]$From, [string]$To)
    $spec = @(':(glob,icase)**/*.csproj', ':(glob,icase)**/*.vbproj', ':(glob,icase)**/*.fsproj', ':(glob,icase)**/Directory.Packages.props', ':(glob,icase)**/Directory.Build.props', ':(glob,icase)**/packages.config')
    $lines = Invoke-GitLines $Root (@('diff', '-U0', '--no-color', '--relative', $From, $To, '--') + $spec)
    $out = [ordered]@{}
    if ($null -eq $lines) { return $out }
    $file = $null
    foreach ($l in $lines) {
        if ($l.StartsWith('+++ ')) { $file = ($l.Substring(4) -replace '^b/', ''); continue }
        if ($l.StartsWith('--- ')) { if ($l -eq '--- /dev/null') { continue }; if (-not $file) { $file = ($l.Substring(4) -replace '^a/', '') }; continue }
        if ($l.StartsWith('diff --git ')) { $file = $null; if ($l -match ' b/(.+)$') { $file = $Matches[1] }; continue }
        if (-not $file -or $file -eq '/dev/null') { continue }
        if (-not ($l.StartsWith('+') -or $l.StartsWith('-'))) { continue }
        $text = $l.Substring(1).Trim()
        if (-not $text) { continue }
        if ($text -match '(?i)<\s*(PackageReference|PackageVersion|package)\b' -or $text -match '(?i)^</?(ItemGroup|PropertyGroup|packages)\s*>$') { continue }
        if (-not $out.Contains($file)) { $out[$file] = New-Object System.Collections.ArrayList }
        [void]$out[$file].Add([ordered]@{ kind = $(if ($l.StartsWith('+')) { 'Added' } else { 'Removed' }); text = $text })
    }
    return $out
}

function Get-CommitFileStats {
    # Files of one checkpoint commit range, outside .umbraco-upgrade/: "path (+a -d)".
    param([string]$Root, [string]$From, [string]$To)
    $lines = Invoke-GitLines $Root @('diff', '--numstat', '--relative', $From, $To, '--', '.')
    if ($null -eq $lines) { return $null }
    $out = New-Object System.Collections.ArrayList
    foreach ($l in $lines) {
        $parts = $l -split "`t"
        if ($parts.Count -lt 3) { continue }
        $path = $parts[2]
        if ($path -match '(?i)^\.umbraco-upgrade/') { continue }
        $stat = $(if ($parts[0] -eq '-') { 'binary' } else { "+$($parts[0]) -$($parts[1])" })
        [void]$out.Add("$(Format-Code $path) ($stat)")
    }
    return ,($out.ToArray())
}

function Get-ObsoleteWarnings {
    # CS0618 warnings of a build log, grouped by API: @{ api; message; files; count }.
    param([string]$Text, [string]$Root)
    $groups = [ordered]@{}
    $seen = @{}
    $rootNorm = ($Root.TrimEnd('\', '/') -replace '\\', '/')
    foreach ($l in ($Text -split '\r?\n')) {
        if ($l -notmatch '^\s*(?<file>.+?)\((?<pos>\d+(?:,\d+)*)\)\s*:\s*warning\s+CS0618\s*:\s*(?<rest>.+)$') { continue }
        $file = ($Matches['file'].Trim() -replace '\\', '/'); $pos = $Matches['pos']; $rest = $Matches['rest']
        $rest = ($rest -replace '\s*\[[^\]]+\]\s*$', '').Trim()
        $api = $rest; $msg = ''
        if ($rest -match "^'(?<api>[^']+)'\s+is obsolete(?:\s*:\s*'(?<msg>.*)')?") { $api = $Matches['api']; if ($Matches['msg']) { $msg = $Matches['msg'] } }
        if ($file.StartsWith($rootNorm + '/', [System.StringComparison]::OrdinalIgnoreCase)) { $file = $file.Substring($rootNorm.Length + 1) }
        elseif ([System.IO.Path]::IsPathRooted($file)) { $file = [System.IO.Path]::GetFileName($file) }
        $key = "$file|$pos|$api"
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        if (-not $groups.Contains($api)) { $groups[$api] = [ordered]@{ api = $api; message = $msg; files = (New-Object System.Collections.ArrayList); count = 0 } }
        $groups[$api].count++
        if (-not $groups[$api].files.Contains($file)) { [void]$groups[$api].files.Add($file) }
    }
    return ,@($groups.Values | Sort-Object { $_.api })
}

function Get-DecisionIds {
    param([string]$Text)
    return ,@([regex]::Matches([string]$Text, 'D-\d{3,}') | ForEach-Object { $_.Value } | Select-Object -Unique)
}

function New-UpgradeGuide {
    # Returns @{ text; redacted; sections; missingEvidence; complete; covered; notCovered; relativePath }. Writes nothing.
    param([Parameter(Mandatory)][string]$ProjectRoot)
    $root = Resolve-FullPath $ProjectRoot
    $state = Read-UpgradeState $root
    $dir = Get-StateDir $root
    $script:ValueRedacted = $false
    if ($state['mode'] -eq 'plan') { throw 'Plan only: nothing was executed, so there is nothing to repeat. /umbraco-upgrade:report describes the plan; the guide follows an upgrade started with /umbraco-upgrade:start.' }
    if ($state['gates']['safety']['status'] -ne 'passed') { throw 'Gate 3 (safety setup) has not passed, so nothing was executed yet. The guide covers executed phases: run it after the first phase.' }
    $rel = Get-GuideRelativePath $state
    if (-not $rel) { throw 'Where to write the guide is not decided. Ask the user: UPGRADE-GUIDE.md in the project root (default) or .umbraco-upgrade/guide.md. Record the answer with state.ps1 set -Section project -Set "guideLocation=project-root" (or state-folder), then run New-Guide.ps1 again.' }
    $atRoot = ($rel -notmatch '^\.umbraco-upgrade/')
    $prefix = $(if ($atRoot) { '.umbraco-upgrade/' } else { '' })
    $link = {
        param([string]$Path)
        $p = $Path.Replace('\', '/')
        if ([System.IO.File]::Exists((Join-Path $dir $p)) -or [System.IO.Directory]::Exists((Join-Path $dir $p))) { return "[$p]($prefix$p)" }
        return "$p (missing)"
    }

    $phases = @($state['phases'] | Where-Object { $_ })
    $covered = @($phases | Where-Object { $_['status'] -in @('done', 'deferred') })
    $notCovered = @($phases | Where-Object { $_['status'] -notin @('done', 'deferred') })
    $finalStatus = [string]$state['gates']['final']['status']
    $complete = ($phases.Count -gt 0 -and $notCovered.Count -eq 0 -and $finalStatus -eq 'passed')
    $gb = $state['gitBaseline']
    $base = $(if ($gb['isRepo'] -and $gb['baseCommit']) { [string]$gb['baseCommit'] } else { $null })
    $decisionTitles = @{}
    foreach ($d in (Get-DecisionEntries $dir)) { $decisionTitles[$d.id] = $(if ($d.title) { $d.title } elseif ($d.decision) { $d.decision } else { $d.firstLine }) }
    $formatDecisions = {
        param($Ids)
        return (@($Ids | ForEach-Object { if ($decisionTitles.ContainsKey($_) -and $decisionTitles[$_]) { "$_ ($($decisionTitles[$_]))" } else { "$_ (not described in decisions.md)" } }) -join ', ')
    }

    # Summaries of the done phases, and the evidence that is missing.
    $missing = New-Object System.Collections.ArrayList
    $summaries = @{}
    foreach ($p in $covered) {
        if ($p['status'] -ne 'done') { continue }
        $s = Read-PhaseSummary -StateDir $dir -PhaseId $p['id']
        $summaries[$p['id']] = $s
        if (-not $s.exists) { [void]$missing.Add([ordered]@{ path = $s.path; phase = $p['id']; problem = 'missing' }) }
        elseif (@($s.errors).Count -gt 0) { [void]$missing.Add([ordered]@{ path = $s.path; phase = $p['id']; problem = 'does not follow the template: ' + (@($s.errors) -join '; ') }) }
    }
    $rowsOf = {
        param([string]$Kind, [string]$Stage)
        $list = New-Object System.Collections.ArrayList
        foreach ($p in $covered) {
            if (-not $summaries.ContainsKey($p['id'])) { continue }
            foreach ($r in @($summaries[$p['id']][$Kind])) { if ($null -eq $r) { continue }; if (-not $Stage -or $r['stage'] -eq $Stage) { [void]$list.Add(@{ phase = $p['id']; row = $r }) } }
        }
        return ,($list.ToArray())
    }
    $snapshots = @(foreach ($p in $covered) {
        $f = Join-Path $dir "evidence/$($p['id'])"
        if ([System.IO.Directory]::Exists($f)) { Get-ChildItem -LiteralPath $f -File -Filter 'snapshot-*.json' | Sort-Object Name | ForEach-Object { "evidence/$($p['id'])/$($_.Name)" } }
    })
    $lastDone = $null
    foreach ($p in $covered) { if (Get-CheckpointCommit $p) { $lastDone = $p } }
    $dbSettings = & $rowsOf 'settings' 'database'
    $dbCommands = & $rowsOf 'commands' 'database'
    $afterSettings = & $rowsOf 'settings' 'after-migration'
    $afterCommands = & $rowsOf 'commands' 'after-migration'
    $allChanges = & $rowsOf 'changes' ''
    $dataChanges = @($allChanges | Where-Object { ([string]$_.row['file']).Trim('`') -ieq '(database)' })
    $hasDbStep = ($dbSettings.Count + $dbCommands.Count + $dataChanges.Count + $snapshots.Count) -gt 0 -or @($covered | Where-Object { $_['area'] -eq 'content-database' -and $_['status'] -eq 'done' }).Count -gt 0

    $tpl = Get-TemplateSections (Read-TextFile (Get-GuideTemplatePath))
    $sb = New-Object System.Text.StringBuilder
    $add = { param([string]$l) [void]$sb.Append($l + "`n") }
    $src = $state['source']; $tgt = $state['target']
    $srcFw = $(if (@($src['dotnet']).Count) { (@($src['dotnet']) -join ', ') } else { 'an unrecorded framework' })
    foreach ($line in $tpl.header) {
        if ($line -match '^# ') { & $add ('# Upgrade guide: ' + (Split-Path $root -Leaf)); continue }
        if ($line -match '^Generated:') { & $add "Generated: $(Get-UtcTimestamp) by umbraco-upgrade $(Get-PluginVersion)  "; continue }
        if ($line -match '^Upgrade:') {
            & $add ("Upgrade: Umbraco $(if ($src['umbraco']) { $src['umbraco'] } else { 'unknown' }) on $srcFw to Umbraco $(if ($tgt['resolved']) { $tgt['resolved'] } else { $tgt['requested'] }) on $(if ($tgt['dotnet']) { $tgt['dotnet'] } else { 'an unrecorded framework' }), path $($state['path']['strategy'])  ")
            continue
        }
        if ($line -match '^Covers:') {
            if ($phases.Count -eq 0) { & $add 'Covers: nothing yet. No phase is recorded; run /umbraco-upgrade:guide again after the first phase.' }
            elseif ($notCovered.Count -eq 0 -and $finalStatus -eq 'passed') { & $add 'Covers: the whole upgrade. Every phase is done or deferred, and final verification (gate 5) passed.' }
            elseif ($notCovered.Count -eq 0) { & $add "Covers: every phase (done or deferred). Final verification (gate 5) is $finalStatus, so the result is **not verified** yet." }
            else {
                $doneIds = @($covered | ForEach-Object { $_['id'] })
                & $add ("Covers: **only the phases done so far** ($(if ($doneIds.Count) { $doneIds -join ', ' } else { 'none' })). Not covered yet: " + ((@($notCovered | ForEach-Object { "$($_['id']) ($($_['status']))" })) -join ', ') + '. Run /umbraco-upgrade:guide again when they are done.')
            }
            continue
        }
        & $add $line
    }

    $sectionCounts = New-Object System.Collections.ArrayList
    foreach ($sec in $tpl.sections) {
        & $add "## $($sec.heading)"
        & $add ''
        $body = New-Object System.Collections.ArrayList
        $n = 0
        switch ($sec.heading) {
            'Before you start' {
                if ($tgt['dotnet']) { [void]$body.Add("- .NET SDK: install the SDK for $(Format-Code $tgt['dotnet']). The project targeted $srcFw before the upgrade.") } else { [void]$body.Add('- .NET SDK: the target framework is not recorded in state. See compatibility.md.') }
                $steps = @(@($state['path']['steps']) | Where-Object { $_ } | ForEach-Object { "$($_['id']) ($($_['from']) to $($_['to']))" })
                [void]$body.Add("- Target: Umbraco $(if ($tgt['resolved']) { $tgt['resolved'] } else { 'not resolved' }) (requested $($tgt['requested'])). Path: $($state['path']['strategy'])$(if ($steps.Count) { ', steps ' + ($steps -join ', ') } else { '' })$(if ($state['path']['decision']) { ' (' + (& $formatDecisions @($state['path']['decision'])) + ')' } else { '' }).")
                $db = $src['database']
                $engine = $(if ($db -and $db['engine']) { [string]$db['engine'] } else { 'unknown' })
                if ($engine -eq 'unknown') { [void]$body.Add('- Database: the engine is not recorded. Use a local copy of the database, never a shared, staging, or production one.') }
                else {
                    $declared = ($db.Contains('localCopyDeclared') -and $db['localCopyDeclared'])
                    [void]$body.Add("- Database: a local copy of the $engine database, never a shared, staging, or production one.$(if (-not $declared) { ' **Not verified**: this upgrade did not record a declared local copy.' } else { '' })")
                }
                if ($gb['upgradeBranch']) { [void]$body.Add("- Upgrade branch: create one from $(Format-Code ([string]$gb['baseBranch'])). This upgrade used $(Format-Code ([string]$gb['upgradeBranch'])) from base commit $(Format-Code (Get-ShortCommit $base)).") }
                else { [void]$body.Add('- Upgrade branch: none is recorded.') }
                $n = $body.Count
                [void]$body.Add('')
                [void]$body.Add('Back up the local copy before the database step:')
                [void]$body.Add('')
                switch ($engine) {
                    { $_ -in @('sqlserver', 'localdb') } {
                        [void]$body.Add('```sql')
                        [void]$body.Add("BACKUP DATABASE [<database name>] TO DISK = N'<backup folder>\<database name>-before-upgrade.bak' WITH COPY_ONLY, INIT, CHECKSUM;")
                        [void]$body.Add('```')
                    }
                    { $_ -in @('sqlite', 'sqlce') } { [void]$body.Add('Copy the database file, and its `-wal` and `-shm` files if they exist, to `<backup folder>`.') }
                    default { [void]$body.Add('Back up the database with your database tools.') }
                }
                [void]$body.Add('')
                if ($snapshots.Count) { [void]$body.Add('This upgrade took the snapshot recorded in ' + ((@($snapshots | ForEach-Object { & $link $_ })) -join ', ') + '.') }
                else { [void]$body.Add('**Not verified**: no snapshot is recorded in the phases covered so far.') }
            }
            'Framework and packages' {
                if (@($src['dotnet']).Count -and $tgt['dotnet']) { [void]$body.Add("Target framework: $((@($src['dotnet']) | ForEach-Object { Format-Code $_ }) -join ', ') to $(Format-Code $tgt['dotnet']).") ; [void]$body.Add('') }
                if (-not $base) { [void]$body.Add('Not a git repository with a base commit: no checkpoint commits to compare.'); break }
                if (-not $lastDone) { [void]$body.Add('No checkpoint commit yet: nothing to compare.'); break }
                $last = Get-CheckpointCommit $lastDone
                $before = Get-PackageReferencesAtCommit $root $base
                $after = Get-PackageReferencesAtCommit $root $last
                if ($null -eq $before -or $null -eq $after) { [void]$body.Add("The base commit or the checkpoint of $($lastDone['id']) is not in this repository: nothing to compare."); break }
                $compat = @{}
                $cf = Join-Path $dir 'evidence/planning/package-compatibility.json'
                if ([System.IO.File]::Exists($cf)) { foreach ($b in @((ConvertTo-PlainObject (Read-JsonFile $cf))['packages'])) { if ($b -and $b['id']) { $compat[([string]$b['id']).ToLowerInvariant()] = $b } } }
                $rows = New-Object System.Collections.ArrayList
                foreach ($k in @(@($before.Keys) + @($after.Keys) | Select-Object -Unique | Sort-Object)) {
                    $b = $before[$k]; $a = $after[$k]
                    $bv = $(if ($b) { @($b.versions) -join ', ' } else { '' }); $av = $(if ($a) { @($a.versions) -join ', ' } else { '' })
                    if ($b -and $a -and $bv -eq $av) { continue }
                    $repl = '-'
                    if ($compat.ContainsKey($k) -and $compat[$k].Contains('successor') -and $compat[$k]['successor']) { $repl = [string]$compat[$k]['successor'] }
                    $id = $(if ($a) { $a.id } else { $b.id })
                    $files = $(if ($a) { @($a.files) } else { @($b.files) })
                    [void]$rows.Add(@($id, $(if ($b) { $(if ($bv) { $bv } else { 'no version' }) } else { 'not referenced (added)' }), $(if ($a) { $(if ($av) { $av } else { 'no version' }) } else { 'removed' }), $repl, (($files | ForEach-Object { $_ }) -join ', ')))
                }
                $n += $rows.Count
                if ($rows.Count) { foreach ($l in (Format-GuideTable @('Package', 'Old version', 'New version', 'Replacement', 'Projects') $rows)) { [void]$body.Add($l) } }
                else { [void]$body.Add('No package reference changed.') }
                [void]$body.Add('')
                [void]$body.Add("Project-file changes from base commit $(Format-Code (Get-ShortCommit $base)) to the checkpoint of $($lastDone['id']) $(Format-Code (Get-ShortCommit $last)), other than package references:")
                [void]$body.Add('')
                $pf = Get-ProjectFileLineChanges $root $base $last
                if ($pf.Count -eq 0) { [void]$body.Add('- none') }
                foreach ($f in $pf.Keys) {
                    [void]$body.Add("- $(Format-Code $f)")
                    $items = @($pf[$f])
                    foreach ($it in ($items | Select-Object -First $script:MaxListed)) { [void]$body.Add("  - $($it.kind): $(Format-Code $it.text)"); $n++ }
                    if ($items.Count -gt $script:MaxListed) { [void]$body.Add("  - and $($items.Count - $script:MaxListed) more line(s): see the checkpoint commits") }
                }
            }
            'Code changes in phase order' {
                $prev = $base
                foreach ($p in $phases) {
                    if ($p['status'] -notin @('done', 'deferred')) { continue }
                    [void]$body.Add("### $($p['id']) $($p['title'])")
                    [void]$body.Add('')
                    if ($p['status'] -eq 'deferred') { [void]$body.Add('**Deferred**: not done in this upgrade. The per-environment checklist lists it.'); [void]$body.Add(''); $n++; continue }
                    $sha = Get-CheckpointCommit $p
                    $crit = @($p['acceptanceCriteria'] | Where-Object { $_ })
                    $met = @($crit | Where-Object { $_['status'] -eq 'met' }).Count
                    $waived = @($crit | Where-Object { $_['status'] -eq 'waived' })
                    $line = "Done at checkpoint $(Format-Code (Get-ShortCommit $sha)). Criteria: $met met"
                    if ($waived.Count) { $line += ", $($waived.Count) waived (**not verified**: " + ((@($waived | ForEach-Object { "$($_['id']) $($_['text'])" })) -join '; ') + ')' }
                    [void]$body.Add($line + '.')
                    [void]$body.Add('')
                    $s = $summaries[$p['id']]
                    if (-not $s.exists) { [void]$body.Add("**Missing evidence**: $($s.path) was not recorded, so the changes of this phase are not listed. Record it with Write-Evidence.ps1 and run the guide again."); [void]$body.Add('') }
                    elseif (@($s.errors).Count) { [void]$body.Add("**Missing evidence**: $($s.path) does not follow the template, so parts of this phase may be missing."); [void]$body.Add('') }
                    $changes = @($s.changes | Where-Object { $_ -and ([string]$_['file']).Trim('`') -ine '(database)' })
                    if ($changes.Count) {
                        # One row per before/after pattern, with every file it touched.
                        $groups = [ordered]@{}
                        foreach ($c in $changes) {
                            $k = "$($c['before'])`n$($c['after'])`n$($c['decision'])"
                            if (-not $groups.Contains($k)) { $groups[$k] = [ordered]@{ before = $c['before']; after = $c['after']; decision = $c['decision']; files = (New-Object System.Collections.ArrayList) } }
                            foreach ($f in (([string]$c['file']) -split ';')) { $f = $f.Trim(); if ($f -and -not $groups[$k].files.Contains($f)) { [void]$groups[$k].files.Add($f) } }
                        }
                        $rows = @($groups.Values | ForEach-Object { ,@($_.before, $_.after, (@($_.files) -join '; '), $_.decision) })
                        foreach ($l in (Format-GuideTable @('Before', 'After', 'Files', 'Decision') $rows)) { [void]$body.Add($l) }
                        [void]$body.Add('')
                        $n += $rows.Count
                    } elseif ($s.exists) { [void]$body.Add('No code change recorded.'); [void]$body.Add('') }
                    $set = @($s.settings | Where-Object { $_ -and $_['stage'] -eq 'code' })
                    if ($set.Count) {
                        [void]$body.Add('Settings used:'); [void]$body.Add('')
                        foreach ($l in (Format-GuideTable @('Setting', 'Value', 'Why') @($set | ForEach-Object { ,@($_['setting'], $_['value'], $_['why']) }))) { [void]$body.Add($l) }
                        [void]$body.Add(''); $n += $set.Count
                    }
                    $cmd = @($s.commands | Where-Object { $_ -and $_['stage'] -eq 'code' })
                    if ($cmd.Count) {
                        [void]$body.Add('Commands run:'); [void]$body.Add('')
                        foreach ($l in (Format-GuideTable @('Command', 'Result', 'What to expect') @($cmd | ForEach-Object { ,@($_['command'], $_['result'], $_['expect']) }))) { [void]$body.Add($l) }
                        [void]$body.Add(''); $n += $cmd.Count
                    }
                    if ($prev -and $sha) {
                        $stats = Get-CommitFileStats $root $prev $sha
                        if ($null -eq $stats) { [void]$body.Add('Files touched: the checkpoint commit is not in this repository.') }
                        elseif ($stats.Count -eq 0) { [void]$body.Add('Files touched: none (empty checkpoint).') }
                        else {
                            $more = $(if ($stats.Count -gt $script:MaxListed) { ", and $($stats.Count - $script:MaxListed) more" } else { '' })
                            [void]$body.Add("Files touched ($($stats.Count)): " + ((@($stats | Select-Object -First $script:MaxListed)) -join ', ') + $more + '.')
                        }
                        [void]$body.Add('')
                    }
                    if ($sha) { $prev = $sha }
                    $ids = Get-DecisionIds ((@($s.changes) + @($s.settings) + @($s.commands) | Where-Object { $_ } | ForEach-Object { @($_.Values) -join ' ' }) -join ' ')
                    if ($ids.Count) { [void]$body.Add('Decisions: ' + (& $formatDecisions $ids) + '.'); [void]$body.Add('') }
                }
                if ($notCovered.Count) { [void]$body.Add('Not covered yet: ' + ((@($notCovered | ForEach-Object { "$($_['id']) $($_['title']) ($($_['status']))" })) -join '; ') + '.') }
                if ($phases.Count -eq 0) { [void]$body.Add('No phase is recorded yet.') }
                while ($body.Count -and $body[$body.Count - 1] -eq '') { $body.RemoveAt($body.Count - 1) }
            }
            'Database step' {
                $dbPhases = @($covered | Where-Object { $_['area'] -eq 'content-database' })
                if (-not $hasDbStep) { [void]$body.Add('No database step is recorded in the phases covered so far.'); break }
                if ($dbPhases.Count) { [void]$body.Add('Phases: ' + ((@($dbPhases | ForEach-Object { "$($_['id']) $($_['title']) ($(if ($_['status'] -eq 'deferred') { '**deferred**' } else { $_['status'] }))" })) -join '; ') + '.'); [void]$body.Add('') }
                [void]$body.Add("1. Back up the local copy (see Before you start). $(if ($snapshots.Count) { 'This upgrade did: ' + ((@($snapshots | ForEach-Object { & $link $_ })) -join ', ') + '.' } else { '**Not verified**: no snapshot is recorded here.' })")
                [void]$body.Add('2. Use the settings for the first start and run the commands below, in order.')
                [void]$body.Add('3. Compare the log lines and warnings with the table, and check the data changes.')
                [void]$body.Add('')
                [void]$body.Add('Settings for the first start:'); [void]$body.Add('')
                if ($dbSettings.Count) { foreach ($l in (Format-GuideTable @('Setting', 'Value', 'Why', 'Phase') @($dbSettings | ForEach-Object { ,@($_.row['setting'], $_.row['value'], $_.row['why'], $_.phase) }))) { [void]$body.Add($l) } } else { [void]$body.Add('None recorded.') }
                [void]$body.Add('')
                [void]$body.Add('Commands, log lines, and warnings to expect:'); [void]$body.Add('')
                if ($dbCommands.Count) { foreach ($l in (Format-GuideTable @('Command', 'Result', 'What to expect', 'Phase') @($dbCommands | ForEach-Object { ,@($_.row['command'], $_.row['result'], $_.row['expect'], $_.phase) }))) { [void]$body.Add($l) } } else { [void]$body.Add('None recorded.') }
                [void]$body.Add('')
                [void]$body.Add('Data changes (what the migration changed or dropped, and later rewrites):'); [void]$body.Add('')
                if ($dataChanges.Count) { foreach ($l in (Format-GuideTable @('Before', 'After', 'Decision', 'Phase') @($dataChanges | ForEach-Object { ,@($_.row['before'], $_.row['after'], $_.row['decision'], $_.phase) }))) { [void]$body.Add($l) } } else { [void]$body.Add('None recorded.') }
                $n = $dbSettings.Count + $dbCommands.Count + $dataChanges.Count + $snapshots.Count
            }
            'After the migration' {
                if (($afterSettings.Count + $afterCommands.Count) -eq 0) { [void]$body.Add('Nothing is recorded for after the migration in the phases covered so far.'); break }
                if ($afterSettings.Count) {
                    [void]$body.Add('Settings:'); [void]$body.Add('')
                    foreach ($l in (Format-GuideTable @('Setting', 'Value', 'Why', 'Phase') @($afterSettings | ForEach-Object { ,@($_.row['setting'], $_.row['value'], $_.row['why'], $_.phase) }))) { [void]$body.Add($l) }
                    [void]$body.Add('')
                }
                if ($afterCommands.Count) {
                    [void]$body.Add('Steps, in order:'); [void]$body.Add('')
                    foreach ($l in (Format-GuideTable @('Command', 'Result', 'What to expect', 'Phase') @($afterCommands | ForEach-Object { ,@($_.row['command'], $_.row['result'], $_.row['expect'], $_.phase) }))) { [void]$body.Add($l) }
                }
                $n = $afterSettings.Count + $afterCommands.Count
            }
            'Per-environment checklist' {
                $item = { param([string]$t) [void]$body.Add("- [ ] $t") }
                foreach ($p in @($phases | Where-Object { $_['status'] -eq 'deferred' } | Sort-Object { if ($_['area'] -eq 'deployment-rehearsal') { 0 } else { 1 } })) { & $item "**Deferred** $($p['id']) $($p['title']): not done in this upgrade. Every environment still needs it." }
                if ($hasDbStep) { & $item 'Back up the database of the environment (see Before you start), then run the database step on it.' }
                foreach ($r in @($dbSettings) + @($afterSettings)) { & $item "Set $(Format-Code ([string]$r.row['setting'])) to $(Format-Code ([string]$r.row['value'])) ($($r.row['stage']), $($r.phase)): $($r.row['why'])" }
                foreach ($r in @($dbCommands) + @($afterCommands)) { & $item "Run $(Format-Code ([string]$r.row['command'])) ($($r.row['stage']), $($r.phase)). Expect: $(if ($r.row['expect']) { $r.row['expect'] } else { $r.row['result'] })" }
                foreach ($p in $covered) { if ($summaries.ContainsKey($p['id'])) { foreach ($f in @($summaries[$p['id']].followUps)) { if ($f) { & $item "$f ($($p['id']))" } } } }
                foreach ($u in @($state['unresolved'] | Where-Object { $_ -and $_['status'] -ne 'resolved' })) { & $item "$($u['id']) ($($u['status'])): $($u['item'])" }
                foreach ($p in $covered) { foreach ($c in @($p['acceptanceCriteria'] | Where-Object { $_ -and $_['status'] -eq 'waived' })) { & $item "**Not verified** $($c['id']) $($c['text']): waived in this upgrade." } }
                if ($state.Contains('verification')) {
                    foreach ($c in @($state['verification']['checks'] | Where-Object { $_ -and $_['result'] -ne 'verified' })) { & $item "**Not verified** $($c['id']) $($c['title']): $(if ($c['result'] -eq 'pending') { 'not checked yet' } else { "$($c['result']), $($c['note'])" })." }
                } else { & $item '**Not verified**: final verification (gate 5) has not run.' }
                $n = $body.Count
                & $item 'The deployment and the production configuration are yours: the plugin never deploys and never touches production.'
            }
            'Follow-ups for the next major' {
                $log = $null; $from = $null
                $fin = Join-Path $dir 'evidence/final'
                if ([System.IO.Directory]::Exists($fin)) {
                    $f = Get-ChildItem -LiteralPath $fin -File -Filter 'build-*.txt' | Sort-Object Name -Descending | Select-Object -First 1
                    if ($f) { $log = 'evidence/final/' + $f.Name; $from = 'the final build' }
                }
                if (-not $log) {
                    $cands = @(foreach ($p in $covered) {
                        $pd = Join-Path $dir "evidence/$($p['id'])"
                        if ([System.IO.Directory]::Exists($pd)) { Get-ChildItem -LiteralPath $pd -File -Filter 'build-*.txt' | ForEach-Object { [pscustomobject]@{ rel = "evidence/$($p['id'])/$($_.Name)"; name = $_.Name; phase = $p['id'] } } }
                    })
                    $pick = $cands | Sort-Object name -Descending | Select-Object -First 1
                    if ($pick) { $log = $pick.rel; $from = "the build of phase $($pick.phase), the latest one recorded: no final build yet" }
                }
                if (-not $log) { [void]$body.Add('No build log is recorded yet. Final verification (gate 5) records one.'); break }
                $warn = Get-ObsoleteWarnings -Text (Read-TextFile (Join-Path $dir $log)) -Root $root
                [void]$body.Add("CS0618 warnings (APIs marked obsolete, most of them scheduled for removal in a later major) from $(& $link $log) ($from):")
                [void]$body.Add('')
                if ($warn.Count -eq 0) { [void]$body.Add('None in that build log.'); break }
                $rows = @($warn | ForEach-Object {
                    $fs = @($_.files)
                    $shown = (@($fs | Select-Object -First 10) -join '; ') + $(if ($fs.Count -gt 10) { "; and $($fs.Count - 10) more" } else { '' })
                    ,@($_.api, $(if ($_.message) { $_.message } else { 'no message' }), $shown, $_.count)
                })
                foreach ($l in (Format-GuideTable @('API', 'Message', 'Files', 'Warnings') $rows)) { [void]$body.Add($l) }
                $n = $rows.Count
            }
            'Rollback' {
                $rb = [string]$state['gates']['safety']['rollbackDoc']
                $rbFile = $rb -replace '#.*$', ''
                if ($rb -and [System.IO.File]::Exists((Join-Path $dir $rbFile))) {
                    [void]$body.Add("See $(& $link $rbFile). In short: go back to $(Format-Code ([string]$gb['baseBranch'])) at $(Format-Code (Get-ShortCommit $base)), and restore the database from the backup taken before the database step.")
                    if ($atRoot -and $state['project']['stateFolderPolicy'] -ne 'commit') { [void]$body.Add(''); [void]$body.Add("The rollback document is in ``.umbraco-upgrade/``, which this project keeps out of git (folder policy: $($state['project']['stateFolderPolicy'])). Share it with this guide when others need it.") }
                    $n = 1
                } else { [void]$body.Add('No rollback document is recorded.') }
            }
            default { foreach ($l in $sec.lines) { [void]$body.Add($l) } }
        }
        if ($body.Count -eq 0) { [void]$body.Add('None.') }
        foreach ($l in $body) { & $add $l }
        & $add ''
        [void]$sectionCounts.Add([ordered]@{ heading = $sec.heading; entries = $n })
    }
    $text = ($sb.ToString().TrimEnd() + "`n")
    $safe = Protect-Text $text
    return [ordered]@{
        text = $safe; redacted = ($script:ValueRedacted -or $safe -ne $text); relativePath = $rel; complete = $complete
        covered = @($covered | ForEach-Object { $_['id'] }); notCovered = @($notCovered | ForEach-Object { $_['id'] })
        sections = @($sectionCounts); missingEvidence = @($missing)
    }
}

Export-ModuleMember -Function New-UpgradeGuide, Test-GuideMarker, Get-GuideTemplatePath, Get-ObsoleteWarnings
