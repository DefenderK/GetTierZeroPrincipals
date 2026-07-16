<#
.SYNOPSIS
Builds a current Tier Zero inventory and compares it with a prior local snapshot.

.DESCRIPTION
Uses BloodHound signed API requests for unattended integrations. The first run
creates a baseline and intentionally does not label every current object as new.
Use -Demo to exercise the full analysis without credentials or network access.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File .\Get-TierZeroPrincipals.ps1 -Demo

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File .\Get-TierZeroPrincipals.ps1 -IncludePostureHistory
#>
[CmdletBinding()]
param(
    [string]$BHEHost,
    [string]$BHETokenId,
    [string]$BHETokenKey,
    [string]$EnvFile,
    [string]$TagName = 'Tier Zero',
    [int]$TagId,
    [int]$TagType = 1,
    [string[]]$EnvironmentId = @(),
    [ValidateRange(1, 10000)][int]$PageSize = 1000,
    [switch]$SkipDomainLookup,
    [switch]$IncludePostureHistory,
    [Nullable[datetime]]$HistoryStart,
    [Nullable[datetime]]$HistoryEnd,
    [string]$PreviousSnapshotPath,
    [switch]$AllowScopeChange,
    [string]$SnapshotDirectory,
    [string]$OutputDirectory,
    [switch]$NoSnapshot,
    [switch]$NoExport,
    [string]$OfflineDataPath,
    [switch]$Demo,
    [switch]$SummaryOnly,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
$modulePath = Join-Path $PSScriptRoot 'src\GetTierZeroPrincipals.psm1'
Import-Module $modulePath -Force

if ([string]::IsNullOrWhiteSpace($EnvFile)) { $EnvFile = Join-Path $PSScriptRoot '.env' }
if ([string]::IsNullOrWhiteSpace($SnapshotDirectory)) { $SnapshotDirectory = Join-Path $PSScriptRoot 'snapshots' }
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) { $OutputDirectory = Join-Path $PSScriptRoot 'reports' }

function Write-GTZTable {
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)][string[]]$Properties
    )

    Write-Host ''
    Write-Host $Title -ForegroundColor Cyan
    if ($Items.Count -eq 0) {
        Write-Host '(none)'
        return
    }
    $text = $Items | Format-Table -Property $Properties -AutoSize | Out-String -Width 240
    Write-Host $text.TrimEnd()
}

try {
    $envValues = Import-GTZEnvFile -Path $EnvFile

    if ($Demo) {
        if ([string]::IsNullOrWhiteSpace($OfflineDataPath)) {
            $OfflineDataPath = Join-Path $PSScriptRoot 'examples\offline-bloodhound-data.json'
        }
        if ([string]::IsNullOrWhiteSpace($PreviousSnapshotPath)) {
            $PreviousSnapshotPath = Join-Path $PSScriptRoot 'examples\previous-snapshot.json'
        }
        $IncludePostureHistory = $true
    }

    $generatedAt = (Get-Date).ToUniversalTime()
    $reportId = 't0-{0}-{1}' -f $generatedAt.ToString('yyyyMMddTHHmmssZ'), ([guid]::NewGuid().ToString('n').Substring(0, 8))
    $domains = @()
    $members = @()
    $postureHistory = $null
    $tag = $null

    if (-not [string]::IsNullOrWhiteSpace($OfflineDataPath)) {
        if (-not (Test-Path -LiteralPath $OfflineDataPath)) {
            throw "Offline BloodHound data file not found: $OfflineDataPath"
        }
        $offline = Get-Content -LiteralPath $OfflineDataPath -Raw | ConvertFrom-Json
        $tag = Get-GTZFieldValue -InputObject $offline -Name 'tag'
        $domains = @(Get-GTZFieldValue -InputObject $offline -Name 'domains')
        $members = @(Get-GTZFieldValue -InputObject $offline -Name 'members')
        if ($EnvironmentId.Count -gt 0) {
            $wantedEnvironments = @{}
            foreach ($id in $EnvironmentId) { $wantedEnvironments[$id.ToUpperInvariant()] = $true }
            $members = @($members | Where-Object {
                $memberEnvironment = [string](Get-GTZFieldValue -InputObject $_ -Name 'environment_id')
                $wantedEnvironments.ContainsKey($memberEnvironment.ToUpperInvariant())
            })
        }
        if ($IncludePostureHistory) {
            $postureHistory = Get-GTZFieldValue -InputObject $offline -Name 'posture_history'
        }
    }
    else {
        $resolvedHost = Resolve-GTZConfigValue -ParameterValue $BHEHost -EnvValues $envValues -Name 'BHE_HOST' -Required
        $resolvedTokenId = Resolve-GTZConfigValue -ParameterValue $BHETokenId -EnvValues $envValues -Name 'BHE_TOKEN_ID' -Required
        $resolvedTokenKey = Resolve-GTZConfigValue -ParameterValue $BHETokenKey -EnvValues $envValues -Name 'BHE_TOKEN_KEY' -Required

        if ($TagId -gt 0) {
            $tag = [pscustomobject]@{ id = $TagId; name = $TagName; type = $TagType }
        }
        else {
            $tag = Get-GTZTierZeroTag -HostName $resolvedHost -TokenId $resolvedTokenId -TokenKey $resolvedTokenKey -TagName $TagName -TagType $TagType -Verbose:$($VerbosePreference -eq 'Continue')
        }
        $resolvedTagId = [int](Get-GTZFieldValue -InputObject $tag -Name 'id')

        if (-not $SkipDomainLookup) {
            try {
                $domains = @(Get-GTZAvailableDomains -HostName $resolvedHost -TokenId $resolvedTokenId -TokenKey $resolvedTokenKey -Verbose:$($VerbosePreference -eq 'Continue'))
            }
            catch {
                Write-Warning "Available-domain lookup failed; environment names will fall back to IDs. $($_.Exception.Message)"
            }
        }
        $members = @(Get-GTZTierZeroMembers -HostName $resolvedHost -TokenId $resolvedTokenId -TokenKey $resolvedTokenKey -TagId $resolvedTagId -EnvironmentId $EnvironmentId -PageSize $PageSize -Verbose:$($VerbosePreference -eq 'Continue'))
    }

    if ($null -eq $tag) {
        throw 'The BloodHound input did not provide Tier Zero tag metadata.'
    }
    $tierZeroRecords = @(ConvertTo-GTZTierZeroRecords -Members $members -Domains $domains)

    if ([string]::IsNullOrWhiteSpace($PreviousSnapshotPath)) {
        $PreviousSnapshotPath = Get-GTZLatestSnapshotPath -SnapshotDirectory $SnapshotDirectory
    }
    $hasBaseline = -not [string]::IsNullOrWhiteSpace($PreviousSnapshotPath)
    $previousRecords = @()
    $previousSnapshot = $null
    if ($hasBaseline) {
        $previousSnapshot = Import-GTZSnapshot -Path $PreviousSnapshotPath
        $previousRecords = @(Get-GTZFieldValue -InputObject $previousSnapshot -Name 'records')
        if (-not $AllowScopeChange) {
            $previousTag = Get-GTZFieldValue -InputObject $previousSnapshot -Name 'tier_zero_tag'
            $previousTagId = [string](Get-GTZFieldValue -InputObject $previousTag -Name 'id')
            $currentTagId = [string](Get-GTZFieldValue -InputObject $tag -Name 'id')
            if (-not [string]::IsNullOrWhiteSpace($previousTagId) -and $previousTagId -ne $currentTagId) {
                throw "The previous snapshot used Tier Zero tag ID $previousTagId, but this run uses $currentTagId. Use the correct baseline or explicitly pass -AllowScopeChange."
            }

            $previousScope = Get-GTZFieldValue -InputObject $previousSnapshot -Name 'scope'
            if ($null -ne $previousScope) {
                $previousEnvironmentIds = @((Get-GTZFieldValue -InputObject $previousScope -Name 'environment_ids') | ForEach-Object { ([string]$_).ToUpperInvariant() } | Sort-Object -Unique)
                $currentEnvironmentIds = @($EnvironmentId | ForEach-Object { ([string]$_).ToUpperInvariant() } | Sort-Object -Unique)
                if (($previousEnvironmentIds -join '|') -ne ($currentEnvironmentIds -join '|')) {
                    throw 'The environment filter differs from the previous snapshot. Use the same -EnvironmentId scope or explicitly pass -AllowScopeChange.'
                }
            }
        }
    }

    $drift = Compare-GTZSnapshots -CurrentRecords $tierZeroRecords -PreviousRecords $previousRecords -HasBaseline:$hasBaseline

    if ($IncludePostureHistory -and [string]::IsNullOrWhiteSpace($OfflineDataPath)) {
        $historyEnvironmentIds = if ($EnvironmentId.Count -gt 0) {
            @($EnvironmentId | Select-Object -Unique)
        }
        else {
            @($tierZeroRecords | ForEach-Object EnvironmentId | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        }
        if ($historyEnvironmentIds.Count -eq 0) {
            Write-Warning 'Posture history was requested, but no environment IDs were available.'
        }
        else {
            $historyStartValue = if ($null -ne $HistoryStart) {
                [datetime]$HistoryStart
            }
            elseif ($null -ne $previousSnapshot) {
                [datetime](Get-GTZFieldValue -InputObject $previousSnapshot -Name 'generated_at_utc')
            }
            else {
                $generatedAt.AddMonths(-3)
            }
            $historyEndValue = if ($null -ne $HistoryEnd) { [datetime]$HistoryEnd } else { $generatedAt }
            $resolvedTagId = [int](Get-GTZFieldValue -InputObject $tag -Name 'id')
            $postureHistory = Get-GTZPostureHistory -HostName $resolvedHost -TokenId $resolvedTokenId -TokenKey $resolvedTokenKey -TagId $resolvedTagId -EnvironmentId $historyEnvironmentIds -Start $historyStartValue -End $historyEndValue -Verbose:$($VerbosePreference -eq 'Continue')
        }
    }

    $currentSnapshotPath = $null
    if (-not $NoSnapshot) {
        $currentSnapshotPath = Save-GTZSnapshot -SnapshotDirectory $SnapshotDirectory -Tag $tag -Records $tierZeroRecords -GeneratedAt $generatedAt -ReportId $reportId -EnvironmentId $EnvironmentId
    }

    $report = New-GTZReport `
        -ReportId $reportId `
        -GeneratedAt $generatedAt `
        -Tag $tag `
        -CurrentRecords $tierZeroRecords `
        -Drift $drift `
        -EnvironmentId $EnvironmentId `
        -PostureHistory $postureHistory `
        -PreviousSnapshotPath $PreviousSnapshotPath `
        -CurrentSnapshotPath $currentSnapshotPath

    $artifacts = $null
    if (-not $NoExport) {
        $artifacts = Write-GTZReportArtifacts -Report $report -OutputDirectory $OutputDirectory
    }

    Write-Host ''
    Write-Host 'Tier Zero quarterly drift report' -ForegroundColor Green
    Write-Host ("Report ID: {0}" -f $report.ReportId)
    Write-Host ("Generated: {0}" -f $report.GeneratedAtUtc)
    if (-not $report.HasBaseline) {
        Write-Warning 'No previous snapshot was available. This run establishes a baseline; current objects are not reported as newly added.'
    }
    Write-GTZTable -Title 'Summary' -Items @($report.Summary) -Properties @('CurrentTierZero', 'PreviousTierZero', 'Added', 'Removed', 'Changed')
    if (-not $SummaryOnly) {
        Write-GTZTable -Title 'Current Tier Zero membership' -Items @($report.CurrentTierZero) -Properties @('EnvironmentName', 'Name', 'PrimaryKind', 'ObjectId')
        Write-GTZTable -Title 'Newly identified Tier Zero objects' -Items @($report.Added) -Properties @('EnvironmentName', 'Name', 'PrimaryKind', 'ObjectId')
        Write-GTZTable -Title 'Removed from Tier Zero since the previous snapshot' -Items @($report.Removed) -Properties @('EnvironmentName', 'Name', 'PrimaryKind', 'ObjectId')
        Write-GTZTable -Title 'Changed objects' -Items @($report.Changed) -Properties @('EnvironmentName', 'Name', 'PrimaryKind', 'ObjectId', 'ChangedFields')
    }

    if ($null -ne $artifacts) {
        Write-Host ''
        Write-Host 'Artifacts' -ForegroundColor Cyan
        $artifacts | Format-List | Out-String | ForEach-Object { Write-Host $_.TrimEnd() }
    }

    if ($PassThru) {
        Write-Output $report
    }
}
catch {
    [Console]::Error.WriteLine("ERROR: {0}" -f $_.Exception.Message)
    exit 1
}
