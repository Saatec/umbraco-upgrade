# The upgrade guide: New-Guide.ps1 on a fixture upgrade (phases, decisions, summaries, checkpoint commits, a
# snapshot record, and a build log), the per-phase summary that New-Checkpoint.ps1 requires, where the guide is
# written, and redaction.
# Label: fixture-based (synthetic upgrades in temporary git repositories).

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path (Get-RepoRoot) 'scripts/lib/Compat.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path (Get-RepoRoot) 'scripts/lib/State.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path (Get-RepoRoot) 'scripts/lib/Execution.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path (Get-RepoRoot) 'scripts/lib/PhaseSummary.psm1') -Force -DisableNameChecking
    $env:GIT_OPTIONAL_LOCKS = '0'
    $script:Fake = 'FAKE-SECRET-FOR-TESTS'

    function Invoke-Guide([string]$Dir) { return (Invoke-PluginScript -Script 'scripts/New-Guide.ps1' -Arguments @('-ProjectRoot', $Dir)) }

    function Complete-GuidePhase([string]$Dir, [string]$Phase, [string]$Summary, [scriptblock]$Work = $null) {
        [void](Set-PhaseStatus -ProjectRoot $Dir -PhaseId $Phase -Status in-progress)
        if ($Work) { & $Work $Dir }
        $ev = Write-RedactedEvidence -ProjectRoot $Dir -Folder $Phase -Name 'criteria.md' -Content "Evidence for $Phase."
        foreach ($c in @(@((Read-UpgradeState $Dir)['phases'] | Where-Object { $_['id'] -eq $Phase })[0]['acceptanceCriteria'])) {
            [void](Set-AcceptanceCriterion -ProjectRoot $Dir -PhaseId $Phase -CriterionId $c['id'] -Status met -Evidence @($ev.path))
        }
        [void](Write-TestPhaseSummary -ProjectRoot $Dir -PhaseId $Phase -Text $Summary)
        $cp = Invoke-PluginScript -Script 'scripts/New-Checkpoint.ps1' -Arguments @('-ProjectRoot', $Dir, '-PhaseId', $Phase)
        if ($cp.ExitCode -ne 0) { throw "checkpoint $Phase failed: $($cp.StdOut)" }
        [void](Set-PhaseStatus -ProjectRoot $Dir -PhaseId $Phase -Status done)
    }

    function New-GuideUpgrade([switch]$StopAfterP1, [string]$Location = 'project-root') {
        # Approved upgrade 13.10.1 to 17.7.1 with four phases: P1 packages and framework, P2 custom code, P3 content
        # and data (snapshot, first start settings, migration, model regeneration), P4 deployment rehearsal deferred.
        $phases = @(
            [ordered]@{ id = 'P1'; title = 'Packages, framework, and startup'; area = 'application-framework'; patterns = @(); acceptanceCriteria = @([ordered]@{ id = 'P1-AC1'; text = 'The solution builds'; verification = 'automated' }) },
            [ordered]@{ id = 'P2'; title = 'Custom code'; area = 'custom-code'; patterns = @('code.content-write'); acceptanceCriteria = @([ordered]@{ id = 'P2-AC1'; text = 'Content writes ported'; verification = 'automated' }) },
            [ordered]@{ id = 'P3'; title = 'Content and data'; area = 'content-database'; patterns = @('content.models-builder'); acceptanceCriteria = @([ordered]@{ id = 'P3-AC1'; text = 'The database is migrated'; verification = 'automated' }) },
            [ordered]@{ id = 'P4'; title = 'Deployment rehearsal'; area = 'deployment-rehearsal'; patterns = @(); acceptanceCriteria = @([ordered]@{ id = 'P4-AC1'; text = 'The rehearsal deploys'; verification = 'manual' }) })
        $d = New-ApprovedUpgradeProject -Phases $phases
        [void](Update-StateSection -ProjectRoot $d -Section source -Values @{ dotnet = @('net8.0') })
        [void](Update-StateSection -ProjectRoot $d -Section path -Values @{ steps = @([ordered]@{ id = 'S1'; from = '13.10.1'; to = '17.7.1'; kind = @('code', 'database') }) })
        if ($Location) { [void](Update-StateSection -ProjectRoot $d -Section project -Values @{ guideLocation = $Location }) }
        $sd = Join-Path $d '.umbraco-upgrade'
        [System.IO.File]::WriteAllText((Join-Path $sd 'decisions.md'), "# Decisions`n`n## D-001 Upgrade path`n`n- Decision: in place`n`n## D-002 Content writes`n`n- Decision: pass an empty culture list to SaveAndPublish`n`n## D-003 Nested Content`n`n- Decision: the migration converts Nested Content to Block List`n")
        New-Item -ItemType Directory -Force (Join-Path $sd 'evidence/planning') | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $sd 'evidence/planning/package-compatibility.json'), '{ "packages": [ { "id": "Umbraco.Cms", "version": "13.10.1", "class": "core" }, { "id": "Sample.Old.Widgets", "version": "3.0.0", "class": "renamed", "successor": "Sample.Modern.Widgets" } ] }')
        $proj = Join-Path $d 'SampleSite.Web.csproj'
        $text = [System.IO.File]::ReadAllText($proj).Replace("`r`n", "`n").Replace('<PackageReference Include="Umbraco.Cms" Version="13.10.1" />', "<PackageReference Include=""Umbraco.Cms"" Version=""13.10.1"" />`n    <PackageReference Include=""Sample.Old.Widgets"" Version=""3.0.0"" />")
        [System.IO.File]::WriteAllText($proj, $text)
        $null = & git -C $d commit -q -am 'Add the widgets package' 2>&1
        $base = (& git -C $d rev-parse HEAD)
        [void](Update-StateSection -ProjectRoot $d -Section gitBaseline -Values @{ baseCommit = $base })

        $p1 = @'
# P1 summary: Packages, framework, and startup

## Changes

| File | Before | After | Decision |
|---|---|---|---|
| SampleSite.Web.csproj | `<TargetFramework>net8.0</TargetFramework>` | `<TargetFramework>net10.0</TargetFramework>` | D-001 |
| SampleSite.Web.csproj | `Sample.Old.Widgets` | `Sample.Modern.Widgets` | - |

## Settings used

| Setting | Value | Stage | Why |
|---|---|---|---|
| RazorCompileOnBuild | `true` | code | Views compile at build time |

## Commands run

| Command | Stage | Result | What to expect |
|---|---|---|---|
| `dotnet build -c Release` | code | passed | No errors; obsolete warnings remain |

## Follow-ups

- Install the .NET 10 runtime on every web server
'@
        Complete-GuidePhase $d 'P1' $p1 {
            param($Dir)
            $f = Join-Path $Dir 'SampleSite.Web.csproj'
            $t = [System.IO.File]::ReadAllText($f).Replace('Version="13.10.1"', 'Version="17.7.1"').Replace('net8.0', 'net10.0')
            $t = $t.Replace('<PackageReference Include="Sample.Old.Widgets" Version="3.0.0" />', "<PackageReference Include=""Sample.Modern.Widgets"" Version=""17.0.2"" />`n    <PackageReference Include=""Sample.Transitive.Lib"" Version=""2.0.0"" />")
            $t = $t.Replace("  <PropertyGroup>`n    <CopyRazorGenerateFilesToPublishDirectory>true</CopyRazorGenerateFilesToPublishDirectory>`n  </PropertyGroup>`n`n", '')
            [System.IO.File]::WriteAllText($f, $t)
        }
        if ($StopAfterP1) { [void](Set-PhaseStatus -ProjectRoot $d -PhaseId 'P2' -Status in-progress); return $d }

        $p2 = @"
# P2 summary: Custom code

## Changes

| File | Before | After | Decision |
|---|---|---|---|
| Services/NewsWriter.cs | ``SaveAndPublish(content)`` | ``SaveAndPublish(content, [])`` | D-002 |
| Services/EventWriter.cs | ``SaveAndPublish(content)`` | ``SaveAndPublish(content, [])`` | D-002 |

## Settings used

| Setting | Value | Stage | Why |
|---|---|---|---|
| ConnectionStrings:archive | Server=archive;Database=Archive;User Id=sa;Password=$($script:Fake)-guide-summary | code | seeded secret: the guide must redact it |

## Commands run

| Command | Stage | Result | What to expect |
|---|---|---|---|

## Follow-ups

None.
"@
        Complete-GuidePhase $d 'P2' $p2 {
            param($Dir)
            New-Item -ItemType Directory -Force (Join-Path $Dir 'Services') | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $Dir 'Services/NewsWriter.cs'), "public class NewsWriter { }`n")
            [System.IO.File]::WriteAllText((Join-Path $Dir 'Services/EventWriter.cs'), "public class EventWriter { }`n")
        }

        $p3 = @'
# P3 summary: Content and data

## Changes

| File | Before | After | Decision |
|---|---|---|---|
| (database) | Nested Content data | Block List data | D-003 |
| (database) | Macro rows | dropped by the migration | - |

## Settings used

| Setting | Value | Stage | Why |
|---|---|---|---|
| Umbraco:CMS:Unattended:UpgradeUnattended | `true` | database | The first start runs the migration without the installer |
| Umbraco:CMS:SystemDateMigration:LocalServerTimeZone | `<server time zone>` | database | Dates are converted to UTC |

## Commands run

| Command | Stage | Result | What to expect |
|---|---|---|---|
| `dotnet run` | database | migration completed | Log: "Starting unattended upgrade" and "Unattended upgrade completed"; warning about skipped legacy macros |
| Regenerate the models (Settings, Models Builder) | after-migration | models rebuilt | No build errors in the generated models |

## Follow-ups

- Rewrite the block labels in Umbraco Flavored Markdown on every environment
'@
        Complete-GuidePhase $d 'P3' $p3 {
            param($Dir)
            [void](Write-RedactedEvidence -ProjectRoot $Dir -Folder 'P3' -Name 'snapshot-20261201T100000Z.json' -Content '{ "engine": "sqlserver", "files": [ { "name": "umbraco-local.bak" } ] }')
            $root = (Resolve-FullPath $Dir).TrimEnd('\')
            $log = @(
                'dotnet build SampleSite.Web.csproj -c Release -nologo -v:minimal',
                "$root\Services\NewsWriter.cs(12,9): warning CS0618: 'IContentService.SaveAndPublish(IContent, string[], int)' is obsolete: 'Scheduled for removal in Umbraco 18. Use IContentService.Publish instead.' [$root\SampleSite.Web.csproj]",
                "$root\Services\EventWriter.cs(20,13): warning CS0618: 'IContentService.SaveAndPublish(IContent, string[], int)' is obsolete: 'Scheduled for removal in Umbraco 18. Use IContentService.Publish instead.' [$root\SampleSite.Web.csproj]",
                "$root\Services\NewsWriter.cs(12,9): warning CS0618: 'IContentService.SaveAndPublish(IContent, string[], int)' is obsolete: 'Scheduled for removal in Umbraco 18. Use IContentService.Publish instead.' [$root\SampleSite.Web.csproj]",
                "$root\Program.cs(5,1): warning CS0618: 'UmbracoBuilderExtensions.AddDeliveryApi(IUmbracoBuilder)' is obsolete: 'Scheduled for removal in Umbraco 19.' [$root\SampleSite.Web.csproj]",
                "$root\Program.cs(7,1): warning CS8618: Non-nullable property 'Name' must contain a non-null value. [$root\SampleSite.Web.csproj]",
                "Build succeeded. Password=$($script:Fake)-guide-log")
            [System.IO.File]::WriteAllText((Join-Path $Dir '.umbraco-upgrade/evidence/P3/build-20261201T110000Z.txt'), ($log -join "`r`n"))
        }
        [void](Set-PhaseStatus -ProjectRoot $d -PhaseId 'P4' -Status deferred)
        return $d
    }
}

Describe 'Phase summary' -Tag 'fixture-based' {
    AfterEach { if ($script:d) { Remove-TestDirectory $script:d; $script:d = $null } }

    It 'reads the four sections of the template and reports what does not follow it' {
        $script:d = New-TestDirectory
        $sd = Join-Path $script:d '.umbraco-upgrade'
        $ok = "# P1 summary`n`n## Changes`n`n| File | Before | After | Decision |`n|---|---|---|---|`n| a.cs; b.cs | ``x \| y`` | ``z`` | D-001 |`n`n## Settings used`n`n| Setting | Value | Stage | Why |`n|---|---|---|---|`n| A:B | ``<value>`` | ``database`` | first start |`n`n## Commands run`n`n| Command | Stage | Result | What to expect |`n|---|---|---|---|`n`n## Follow-ups`n`n- one`n- <placeholder>`n- None.`n"
        [void](Write-TestPhaseSummary -ProjectRoot $script:d -PhaseId 'P1' -Text $ok)
        $s = Read-PhaseSummary -StateDir $sd -PhaseId 'P1'
        $s.exists | Should -BeTrue
        @($s.errors).Count | Should -Be 0
        $s.path | Should -Be 'evidence/P1/p1-summary.md'
        @($s.changes).Count | Should -Be 1
        $s.changes[0]['before'] | Should -Be '`x | y`'
        $s.settings[0]['stage'] | Should -Be 'database'
        @($s.followUps) | Should -Be @('one')
        $bad = $ok.Replace('| Setting | Value | Stage | Why |', '| Setting | Value | Why |').Replace('## Follow-ups', '## Notes').Replace('| A:B | `<value>` | `database` | first start |', '| A:B | x | first start |')
        [void](Write-TestPhaseSummary -ProjectRoot $script:d -PhaseId 'P1' -Text $bad)
        $s = Read-PhaseSummary -StateDir $sd -PhaseId 'P1'
        (@($s.errors) -join ' ') | Should -Match "Follow-ups' is missing"
        (@($s.errors) -join ' ') | Should -Match 'table header'
        (Read-PhaseSummary -StateDir $sd -PhaseId 'P2').exists | Should -BeFalse
    }

    It 'New-Checkpoint.ps1 refuses a phase without a summary, or with one that does not follow the template' {
        $script:d = New-ApprovedUpgradeProject -StartFirstPhase
        $ev = Write-RedactedEvidence -ProjectRoot $script:d -Folder 'P1' -Name 'ok.md' -Content 'checked'
        [void](Set-AcceptanceCriterion -ProjectRoot $script:d -PhaseId 'P1' -CriterionId 'P1-AC1' -Status met -Evidence @($ev.path))
        $r = Invoke-PluginScript -Script 'scripts/New-Checkpoint.ps1' -Arguments @('-ProjectRoot', $script:d, '-PhaseId', 'P1')
        $r.Json.ok | Should -BeFalse
        $r.Json.error | Should -Match 'no summary'
        $r.Json.error | Should -Match 'p1-summary\.md'
        [void](Write-TestPhaseSummary -ProjectRoot $script:d -PhaseId 'P1' -Text "# P1`n`n## Changes`n`nSome free text.`n")
        $r = Invoke-PluginScript -Script 'scripts/New-Checkpoint.ps1' -Arguments @('-ProjectRoot', $script:d, '-PhaseId', 'P1')
        $r.Json.error | Should -Match 'does not follow'
        [void](Write-TestPhaseSummary -ProjectRoot $script:d -PhaseId 'P1')
        (Invoke-PluginScript -Script 'scripts/New-Checkpoint.ps1' -Arguments @('-ProjectRoot', $script:d, '-PhaseId', 'P1')).Json.ok | Should -BeTrue
    }
}

Describe 'New-Guide.ps1 on a finished fixture upgrade' -Tag 'fixture-based' {
    BeforeAll {
        $script:g = New-GuideUpgrade
        $script:r = Invoke-Guide $script:g
        $script:file = Join-Path $script:g 'UPGRADE-GUIDE.md'
        $script:text = $(if (Test-Path -LiteralPath $script:file) { [System.IO.File]::ReadAllText($script:file) } else { '' })
    }
    AfterAll { if ($script:g) { Remove-TestDirectory $script:g } }

    It 'writes UPGRADE-GUIDE.md in the project root and prints the result' {
        $script:r.ExitCode | Should -Be 0 -Because $script:r.StdOut
        $script:r.Json.ok | Should -BeTrue
        $script:r.Json.file | Should -Be $script:file
        @($script:r.Json.missingEvidence).Count | Should -Be 0
        $script:text | Should -Match '<!-- umbraco-upgrade guide:'
    }

    It 'produces every section of the template, in order, each with content' {
        $tpl = [System.IO.File]::ReadAllText((Join-Path (Get-RepoRoot) 'skills/upgrade-planning/templates/guide.md'))
        $want = @([regex]::Matches($tpl, '(?m)^## (.+?)\r?$') | ForEach-Object { $_.Groups[1].Value })
        $want.Count | Should -Be 8
        @([regex]::Matches($script:text, '(?m)^## (.+?)$') | ForEach-Object { $_.Groups[1].Value }) | Should -Be $want
        @($script:r.Json.sections | ForEach-Object { $_.heading }) | Should -Be $want
        foreach ($s in @($script:r.Json.sections)) { $s.entries | Should -BeGreaterThan 0 -Because $s.heading }
    }

    It 'says the guide covers the whole run, with the deferred phase and final verification marked' {
        $script:text | Should -Match 'Covers: every phase \(done or deferred\)\. Final verification \(gate 5\) is pending, so the result is \*\*not verified\*\* yet\.'
        $script:text | Should -Match 'Upgrade: Umbraco 13\.10\.1 on net8\.0 to Umbraco 17\.7\.1 on net10\.0, path in-place'
    }

    It 'lists the SDK, the local copy, the COPY_ONLY backup with placeholders, and the upgrade branch' {
        $script:text | Should -Match 'install the SDK for `net10\.0`'
        $script:text | Should -Match "BACKUP DATABASE \[<database name>\] TO DISK = N'<backup folder>\\<database name>-before-upgrade\.bak' WITH COPY_ONLY"
        $script:text | Should -Match '\*\*Not verified\*\*: this upgrade did not record a declared local copy'
        $script:text | Should -Match 'This upgrade used `umbraco-upgrade/13-to-17`'
        $script:text | Should -Match '\[evidence/P3/snapshot-20261201T100000Z\.json\]\(\.umbraco-upgrade/evidence/P3/snapshot-20261201T100000Z\.json\)'
    }

    It 'lists every package change, the replacement, the added direct reference, and the project-file changes' {
        $script:text | Should -Match '\| Umbraco\.Cms \| 13\.10\.1 \| 17\.7\.1 \| - \| SampleSite\.Web\.csproj \|'
        $script:text | Should -Match '\| Sample\.Old\.Widgets \| 3\.0\.0 \| removed \| Sample\.Modern\.Widgets \| SampleSite\.Web\.csproj \|'
        $script:text | Should -Match '\| Sample\.Transitive\.Lib \| not referenced \(added\) \| 2\.0\.0 \| - \|'
        $script:text | Should -Match '  - Removed: `<TargetFramework>net8\.0</TargetFramework>`'
        $script:text | Should -Match '  - Added: `<TargetFramework>net10\.0</TargetFramework>`'
        $script:text | Should -Match '  - Removed: `<CopyRazorGenerateFilesToPublishDirectory>true</CopyRazorGenerateFilesToPublishDirectory>`'
        $script:text | Should -Not -Match '  - (Added|Removed): `<PackageReference'
    }

    It 'lists the code changes per phase in plan order, grouped by pattern, with files and decisions' {
        $i1 = $script:text.IndexOf('### P1 '); $i2 = $script:text.IndexOf('### P2 '); $i3 = $script:text.IndexOf('### P3 '); $i4 = $script:text.IndexOf('### P4 ')
        ($i1 -lt $i2 -and $i2 -lt $i3 -and $i3 -lt $i4) | Should -BeTrue
        $script:text | Should -Match '\| `SaveAndPublish\(content\)` \| `SaveAndPublish\(content, \[\]\)` \| Services/NewsWriter\.cs; Services/EventWriter\.cs \| D-002 \|'
        $script:text | Should -Match 'Decisions: D-002 \(Content writes\)\.'
        $script:text | Should -Match 'Files touched \(2\): `Services/EventWriter\.cs` \(\+1 -0\), `Services/NewsWriter\.cs` \(\+1 -0\)\.'
        $script:text | Should -Match '\| `dotnet build -c Release` \| passed \| No errors; obsolete warnings remain \|'
        $script:text | Should -Match '### P4 Deployment rehearsal\s+\*\*Deferred\*\*'
    }

    It 'describes the database step and what comes after the migration from the summaries' {
        $db = $script:text.Substring($script:text.IndexOf('## Database step'), $script:text.IndexOf('## After the migration') - $script:text.IndexOf('## Database step'))
        $db | Should -Match 'Phases: P3 Content and data \(done\)\.'
        $db | Should -Match '\| Umbraco:CMS:Unattended:UpgradeUnattended \| `true` \| The first start runs the migration without the installer \| P3 \|'
        $db | Should -Match '\| Umbraco:CMS:SystemDateMigration:LocalServerTimeZone \| `<server time zone>` \|'
        $db | Should -Match 'Unattended upgrade completed'
        $db | Should -Match '\| Macro rows \| dropped by the migration \| - \| P3 \|'
        $db | Should -Not -Match 'Regenerate the models'
        $after = $script:text.Substring($script:text.IndexOf('## After the migration'), $script:text.IndexOf('## Per-environment checklist') - $script:text.IndexOf('## After the migration'))
        $after | Should -Match '\| Regenerate the models \(Settings, Models Builder\) \| models rebuilt \| No build errors in the generated models \| P3 \|'
    }

    It 'puts the deferred deployment first in the per-environment checklist, then what every environment needs' {
        $cl = $script:text.Substring($script:text.IndexOf('## Per-environment checklist'), $script:text.IndexOf('## Follow-ups for the next major') - $script:text.IndexOf('## Per-environment checklist'))
        $items = @($cl -split '\r?\n' | Where-Object { $_ -match '^- \[ \] ' })
        $items[0] | Should -Match '\*\*Deferred\*\* P4 Deployment rehearsal'
        $cl | Should -Match 'Set `Umbraco:CMS:Unattended:UpgradeUnattended` to `true` \(database, P3\)'
        $cl | Should -Match 'Run `Regenerate the models \(Settings, Models Builder\)` \(after-migration, P3\)'
        $cl | Should -Match 'Install the \.NET 10 runtime on every web server \(P1\)'
        $cl | Should -Match 'Rewrite the block labels in Umbraco Flavored Markdown on every environment \(P3\)'
        $cl | Should -Match '\*\*Not verified\*\*: final verification \(gate 5\) has not run\.'
        $cl | Should -Not -Match '- \[ \] None\.'
    }

    It 'groups the CS0618 warnings of the latest build log by API, without duplicates or other warnings' {
        $fu = $script:text.Substring($script:text.IndexOf('## Follow-ups for the next major'), $script:text.IndexOf('## Rollback') - $script:text.IndexOf('## Follow-ups for the next major'))
        $fu | Should -Match 'the build of phase P3'
        $fu | Should -Match "\| IContentService\.SaveAndPublish\(IContent, string\[\], int\) \| Scheduled for removal in Umbraco 18\. Use IContentService\.Publish instead\. \| Services/NewsWriter\.cs; Services/EventWriter\.cs \| 2 \|"
        $fu | Should -Match '\| UmbracoBuilderExtensions\.AddDeliveryApi\(IUmbracoBuilder\) \| Scheduled for removal in Umbraco 19\. \| Program\.cs \| 1 \|'
        $fu | Should -Not -Match 'CS8618|Non-nullable'
        $fu | Should -Not -Match ([regex]::Escape((Resolve-FullPath $script:g)))
    }

    It 'summarizes the rollback and links rollback.md from the project root' {
        $script:text | Should -Match 'See \[rollback\.md\]\(\.umbraco-upgrade/rollback\.md\)\. In short: go back to `main`'
        $script:text | Should -Match 'keeps out of git \(folder policy: exclude-local\)'
    }

    It 'never writes a seeded secret' {
        $script:text | Should -Not -Match $script:Fake
        $script:r.StdOut | Should -Not -Match $script:Fake
        $script:r.Json.redacted | Should -BeTrue
        $script:text | Should -Match '\| ConnectionStrings:archive \| \(redacted\) \| seeded secret: the guide must redact it \|'
    }

    It 'keeps the guide out of the reality check and out of checkpoint commits' {
        $rr = Invoke-PluginScript -Script 'scripts/Test-StateReality.ps1' -Arguments @('-ProjectRoot', $script:g)
        @($rr.Json.checks | Where-Object { $_.id -eq 'git.working-tree' })[0].status | Should -Be 'ok'
        (& git -C $script:g ls-files -- 'UPGRADE-GUIDE.md') | Should -BeNullOrEmpty
    }
}

Describe 'New-Guide.ps1 refusals, gaps, and locations' -Tag 'fixture-based' {
    AfterEach { if ($script:d) { Remove-TestDirectory $script:d; $script:d = $null } }

    It 'refuses in plan mode, before gate 3, and while the location is not decided' {
        $script:d = New-UpgradeProject -Mode plan
        (Invoke-Guide $script:d).Json.error | Should -Match 'Plan only'
        Remove-TestDirectory $script:d
        $script:d = New-UpgradeProject -Mode upgrade
        (Invoke-Guide $script:d).Json.error | Should -Match 'Gate 3'
        Remove-TestDirectory $script:d
        $script:d = New-ApprovedUpgradeProject
        $r = Invoke-Guide $script:d
        $r.Json.ok | Should -BeFalse
        $r.Json.error | Should -Match 'not decided'
        Test-Path -LiteralPath (Join-Path $script:d 'UPGRADE-GUIDE.md') | Should -BeFalse
    }

    It 'records the location choice in state at schema 1.2.0' {
        $script:d = New-ApprovedUpgradeProject
        $p = Join-Path $script:d '.umbraco-upgrade/state.json'
        [System.IO.File]::WriteAllText($p, ([System.IO.File]::ReadAllText($p) -replace '"schemaVersion":\s*"1\.\d+\.\d+"', '"schemaVersion": "1.1.0"'))
        $r = Invoke-PluginScript -Script 'scripts/state.ps1' -Arguments @('set', '-ProjectRoot', $script:d, '-Section', 'project', '-Set', 'guideLocation=state-folder')
        $r.Json.ok | Should -BeTrue
        $s = Read-UpgradeState $script:d
        $s['project']['guideLocation'] | Should -Be 'state-folder'
        $s['schemaVersion'] | Should -Be '1.2.0'
        (Invoke-PluginScript -Script 'scripts/state.ps1' -Arguments @('set', '-ProjectRoot', $script:d, '-Section', 'project', '-Set', 'guideLocation=elsewhere')).Json.ok | Should -BeFalse
    }

    It 'covers only the phases done so far in the middle of an upgrade, and says so at the top' {
        $script:d = New-GuideUpgrade -StopAfterP1
        $r = Invoke-Guide $script:d
        $r.Json.ok | Should -BeTrue -Because $r.StdOut
        $r.Json.complete | Should -BeFalse
        @($r.Json.covered) | Should -Be @('P1')
        $t = [System.IO.File]::ReadAllText((Join-Path $script:d 'UPGRADE-GUIDE.md'))
        $t | Should -Match 'Covers: \*\*only the phases done so far\*\* \(P1\)\. Not covered yet: P2 \(in-progress\), P3 \(pending\), P4 \(pending\)\.'
        $t | Should -Match 'Not covered yet: P2 Custom code \(in-progress\)'
        $t | Should -Not -Match '### P2 '
        # A guide in the project root never goes into a checkpoint commit.
        Complete-GuidePhase $script:d 'P2' ''
        ((& git -C $script:d show --name-only --pretty=format: HEAD) -join ' ') | Should -Not -Match 'UPGRADE-GUIDE'
        Test-Path -LiteralPath (Join-Path $script:d 'UPGRADE-GUIDE.md') | Should -BeTrue
    }

    It 'reports a missing summary in missingEvidence and marks the gap in the guide' {
        $script:d = New-GuideUpgrade
        Remove-Item -LiteralPath (Join-Path $script:d '.umbraco-upgrade/evidence/P2/p2-summary.md')
        $r = Invoke-Guide $script:d
        $r.Json.ok | Should -BeTrue
        @($r.Json.missingEvidence).Count | Should -Be 1
        $r.Json.missingEvidence[0].path | Should -Be 'evidence/P2/p2-summary.md'
        $r.Json.missingEvidence[0].problem | Should -Be 'missing'
        $r.Json.note | Should -Match 'no valid summary'
        [System.IO.File]::ReadAllText((Join-Path $script:d 'UPGRADE-GUIDE.md')) | Should -Match '\*\*Missing evidence\*\*: evidence/P2/p2-summary\.md was not recorded'
    }

    It 'writes .umbraco-upgrade/guide.md with links inside the folder, and never replaces a guide it did not write' {
        $script:d = New-GuideUpgrade -StopAfterP1 -Location 'state-folder'
        $r = Invoke-Guide $script:d
        $r.Json.ok | Should -BeTrue
        $r.Json.relativePath | Should -Be '.umbraco-upgrade/guide.md'
        $t = [System.IO.File]::ReadAllText((Join-Path $script:d '.umbraco-upgrade/guide.md'))
        $t | Should -Match '\[rollback\.md\]\(rollback\.md\)'
        Test-Path -LiteralPath (Join-Path $script:d 'UPGRADE-GUIDE.md') | Should -BeFalse
        [void](Update-StateSection -ProjectRoot $script:d -Section project -Values @{ guideLocation = 'project-root' })
        [System.IO.File]::WriteAllText((Join-Path $script:d 'UPGRADE-GUIDE.md'), "# Our own upgrade notes`n")
        $r = Invoke-Guide $script:d
        $r.Json.ok | Should -BeFalse
        $r.Json.error | Should -Match 'was not written by the plugin'
        [System.IO.File]::ReadAllText((Join-Path $script:d 'UPGRADE-GUIDE.md')) | Should -Be "# Our own upgrade notes`n"
    }
}
