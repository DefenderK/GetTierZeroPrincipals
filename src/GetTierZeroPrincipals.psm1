Set-StrictMode -Version Latest

function Import-GTZEnvFile {
    [CmdletBinding()]
    param([string]$Path = (Join-Path (Get-Location) '.env'))

    $values = @{}
    if (-not (Test-Path -LiteralPath $Path)) {
        return $values
    }

    foreach ($line in Get-Content -LiteralPath $Path) {
        $trimmed = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed) -or $trimmed.StartsWith('#')) {
            continue
        }

        $separator = $trimmed.IndexOf('=')
        if ($separator -lt 1) {
            continue
        }

        $key = $trimmed.Substring(0, $separator).Trim()
        $value = $trimmed.Substring($separator + 1).Trim()
        if (($value.StartsWith('"') -and $value.EndsWith('"')) -or ($value.StartsWith("'") -and $value.EndsWith("'"))) {
            $value = $value.Substring(1, $value.Length - 2)
        }
        $values[$key] = $value
    }

    return $values
}

function Resolve-GTZConfigValue {
    [CmdletBinding()]
    param(
        [AllowNull()][string]$ParameterValue,
        [Parameter(Mandatory)][hashtable]$EnvValues,
        [Parameter(Mandatory)][string]$Name,
        [switch]$Required
    )

    if (-not [string]::IsNullOrWhiteSpace($ParameterValue)) {
        return $ParameterValue
    }
    if ($EnvValues.ContainsKey($Name) -and -not [string]::IsNullOrWhiteSpace([string]$EnvValues[$Name])) {
        return [string]$EnvValues[$Name]
    }
    if ($Required) {
        throw "Missing required value $Name. Provide it as a parameter or in .env."
    }
    return $null
}

function Get-GTZFieldValue {
    param(
        [AllowNull()]$InputObject,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $InputObject) {
        return $null
    }
    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($key in $InputObject.Keys) {
            if ([string]::Equals([string]$key, $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $InputObject[$key]
            }
        }
        return $null
    }
    foreach ($property in $InputObject.PSObject.Properties) {
        if ([string]::Equals($property.Name, $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $property.Value
        }
    }
    return $null
}

function ConvertTo-GTZApiPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $normalized = $Path.Trim()
    if (-not $normalized.StartsWith('/')) {
        $normalized = '/' + $normalized
    }
    if (-not $normalized.StartsWith('/api/')) {
        $normalized = '/api/v2' + $normalized
    }
    return $normalized
}

function ConvertTo-GTZQueryValue {
    param([AllowNull()]$Value)

    if ($Value -is [bool]) {
        return $Value.ToString().ToLowerInvariant()
    }
    return [uri]::EscapeDataString([string]$Value)
}

function New-GTZQueryPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$BasePath,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Parameters
    )

    $pairs = [System.Collections.Generic.List[string]]::new()
    foreach ($entry in $Parameters.GetEnumerator()) {
        if ($null -eq $entry.Value) {
            continue
        }
        $values = if (($entry.Value -is [System.Collections.IEnumerable]) -and -not ($entry.Value -is [string])) {
            @($entry.Value)
        }
        else {
            @($entry.Value)
        }
        foreach ($value in $values) {
            if ($null -eq $value -or [string]::IsNullOrWhiteSpace([string]$value)) {
                continue
            }
            $pairs.Add(('{0}={1}' -f ([uri]::EscapeDataString([string]$entry.Key)), (ConvertTo-GTZQueryValue -Value $value)))
        }
    }

    $path = ConvertTo-GTZApiPath -Path $BasePath
    if ($pairs.Count -eq 0) {
        return $path
    }
    return ('{0}?{1}' -f $path, ($pairs -join '&'))
}

function Invoke-GTZHmacSha256 {
    param(
        [Parameter(Mandatory)][byte[]]$Key,
        [Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Data
    )

    $hmac = [System.Security.Cryptography.HMACSHA256]::new($Key)
    try {
        return $hmac.ComputeHash($Data)
    }
    finally {
        $hmac.Dispose()
    }
}

function New-GTZSignedHeaders {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('GET', 'POST', 'PUT', 'PATCH', 'DELETE')][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$TokenId,
        [Parameter(Mandatory)][string]$TokenKey,
        [AllowNull()][string]$Body = '',
        [datetime]$RequestDate = (Get-Date).ToUniversalTime()
    )

    $apiPath = ConvertTo-GTZApiPath -Path $Path
    $timestamp = $RequestDate.ToUniversalTime().ToString('o')
    $dateComponent = $timestamp.Substring(0, 13)
    $bodyText = if ($null -eq $Body) { '' } else { $Body }

    $keyBytes = [System.Text.Encoding]::UTF8.GetBytes($TokenKey)
    $operationBytes = [System.Text.Encoding]::UTF8.GetBytes(('{0}{1}' -f $Method.ToUpperInvariant(), $apiPath))
    $dateBytes = [System.Text.Encoding]::UTF8.GetBytes($dateComponent)
    $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($bodyText)

    $operationDigest = Invoke-GTZHmacSha256 -Key $keyBytes -Data $operationBytes
    $dateDigest = Invoke-GTZHmacSha256 -Key $operationDigest -Data $dateBytes
    $bodyDigest = Invoke-GTZHmacSha256 -Key $dateDigest -Data $bodyBytes

    return @{
        Authorization  = "bhesignature $TokenId"
        RequestDate    = $timestamp
        Signature      = [Convert]::ToBase64String($bodyDigest)
        'Content-Type' = 'application/json'
    }
}

function Invoke-GTZApiRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('GET', 'POST', 'PUT', 'PATCH', 'DELETE')][string]$Method,
        [Parameter(Mandatory)][string]$HostName,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$TokenId,
        [Parameter(Mandatory)][string]$TokenKey,
        [AllowNull()][string]$Body = ''
    )

    $apiPath = ConvertTo-GTZApiPath -Path $Path
    $headers = New-GTZSignedHeaders -Method $Method -Path $apiPath -TokenId $TokenId -TokenKey $TokenKey -Body $Body
    $uri = '{0}{1}' -f $HostName.TrimEnd('/'), $apiPath
    $params = @{
        Method      = $Method
        Uri         = $uri
        Headers     = $headers
        ErrorAction = 'Stop'
    }
    if ($Method -in @('POST', 'PUT', 'PATCH')) {
        $params['Body'] = $Body
    }

    Write-Verbose ("BloodHound {0} {1}" -f $Method, $apiPath)
    return Invoke-RestMethod @params
}

function Get-GTZTierZeroTag {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$HostName,
        [Parameter(Mandatory)][string]$TokenId,
        [Parameter(Mandatory)][string]$TokenKey,
        [string]$TagName = 'Tier Zero',
        [int]$TagType = 1
    )

    $path = New-GTZQueryPath -BasePath '/api/v2/asset-group-tags' -Parameters ([ordered]@{
        type = "eq:$TagType"
        name = "eq:$TagName"
    })
    $response = Invoke-GTZApiRequest -Method GET -HostName $HostName -Path $path -TokenId $TokenId -TokenKey $TokenKey
    $data = Get-GTZFieldValue -InputObject $response -Name 'data'
    $tags = @(Get-GTZFieldValue -InputObject $data -Name 'tags')
    $matches = @($tags | Where-Object {
        [string]::Equals([string](Get-GTZFieldValue -InputObject $_ -Name 'name'), $TagName, [System.StringComparison]::OrdinalIgnoreCase) -and
        [int](Get-GTZFieldValue -InputObject $_ -Name 'type') -eq $TagType
    })

    if ($matches.Count -eq 0) {
        throw "No asset group tag named '$TagName' with type $TagType was returned. Supply -TagId if the zone has a different name."
    }
    if ($matches.Count -gt 1) {
        throw "More than one asset group tag matched '$TagName' and type $TagType. Supply -TagId explicitly."
    }
    return $matches[0]
}

function Get-GTZAvailableDomains {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$HostName,
        [Parameter(Mandatory)][string]$TokenId,
        [Parameter(Mandatory)][string]$TokenKey
    )

    $response = Invoke-GTZApiRequest -Method GET -HostName $HostName -Path '/api/v2/available-domains' -TokenId $TokenId -TokenKey $TokenKey
    return @(Get-GTZFieldValue -InputObject $response -Name 'data')
}

function Get-GTZTierZeroMembers {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$HostName,
        [Parameter(Mandatory)][string]$TokenId,
        [Parameter(Mandatory)][string]$TokenKey,
        [Parameter(Mandatory)][int]$TagId,
        [AllowEmptyCollection()][string[]]$EnvironmentId = @(),
        [ValidateRange(1, 10000)][int]$PageSize = 1000
    )

    $members = [System.Collections.Generic.List[object]]::new()
    $skip = 0
    do {
        $path = New-GTZQueryPath -BasePath "/api/v2/asset-group-tags/$TagId/members" -Parameters ([ordered]@{
            skip         = $skip
            limit        = $PageSize
            environments = $EnvironmentId
            sort_by      = 'id'
        })
        $response = Invoke-GTZApiRequest -Method GET -HostName $HostName -Path $path -TokenId $TokenId -TokenKey $TokenKey
        $data = Get-GTZFieldValue -InputObject $response -Name 'data'
        $pageMembers = @(Get-GTZFieldValue -InputObject $data -Name 'members')
        foreach ($member in $pageMembers) {
            if ($null -ne $member) {
                $members.Add($member)
            }
        }

        $reportedCount = Get-GTZFieldValue -InputObject $response -Name 'count'
        $skip += $pageMembers.Count
        $hasMore = $pageMembers.Count -gt 0 -and (($null -eq $reportedCount) -or ($skip -lt [int]$reportedCount))
    } while ($hasMore)

    return $members.ToArray()
}

function Get-GTZPostureHistory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$HostName,
        [Parameter(Mandatory)][string]$TokenId,
        [Parameter(Mandatory)][string]$TokenKey,
        [Parameter(Mandatory)][int]$TagId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$EnvironmentId,
        [Parameter(Mandatory)][datetime]$Start,
        [Parameter(Mandatory)][datetime]$End
    )

    $path = New-GTZQueryPath -BasePath '/api/v2/posture-history/assets' -Parameters ([ordered]@{
        environments       = $EnvironmentId
        asset_group_tag_id = $TagId
        start              = $Start.ToUniversalTime().ToString('o')
        end                = $End.ToUniversalTime().ToString('o')
    })
    return Invoke-GTZApiRequest -Method GET -HostName $HostName -Path $path -TokenId $TokenId -TokenKey $TokenKey
}

function ConvertTo-GTZCanonicalObject {
    param([AllowNull()]$InputObject)

    if ($null -eq $InputObject) {
        return $null
    }
    if ($InputObject -is [string] -or $InputObject -is [ValueType]) {
        return $InputObject
    }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $ordered = [ordered]@{}
        foreach ($key in @($InputObject.Keys | Sort-Object { [string]$_ })) {
            $ordered[[string]$key] = ConvertTo-GTZCanonicalObject -InputObject $InputObject[$key]
        }
        return $ordered
    }
    if (($InputObject -is [System.Collections.IEnumerable]) -and -not ($InputObject -is [string])) {
        return @($InputObject | ForEach-Object { ConvertTo-GTZCanonicalObject -InputObject $_ })
    }

    $orderedProperties = [ordered]@{}
    foreach ($property in @($InputObject.PSObject.Properties | Sort-Object Name)) {
        $orderedProperties[$property.Name] = ConvertTo-GTZCanonicalObject -InputObject $property.Value
    }
    return $orderedProperties
}

function Get-GTZObjectHash {
    [CmdletBinding()]
    param([AllowNull()]$InputObject)

    $canonical = ConvertTo-GTZCanonicalObject -InputObject $InputObject
    $json = if ($null -eq $canonical) {
        'null'
    }
    else {
        ConvertTo-Json -InputObject $canonical -Depth 30 -Compress
    }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha256.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha256.Dispose()
    }
}

function ConvertTo-GTZTierZeroRecords {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Members,
        [AllowEmptyCollection()][object[]]$Domains = @()
    )

    $domainNames = @{}
    foreach ($domain in $Domains) {
        $id = [string](Get-GTZFieldValue -InputObject $domain -Name 'id')
        if (-not [string]::IsNullOrWhiteSpace($id)) {
            $domainNames[$id.ToUpperInvariant()] = [string](Get-GTZFieldValue -InputObject $domain -Name 'name')
        }
    }

    $records = foreach ($member in $Members) {
        $environmentId = [string](Get-GTZFieldValue -InputObject $member -Name 'environment_id')
        $objectId = [string](Get-GTZFieldValue -InputObject $member -Name 'object_id')
        if ([string]::IsNullOrWhiteSpace($environmentId) -or [string]::IsNullOrWhiteSpace($objectId)) {
            continue
        }
        $environmentName = if ($domainNames.ContainsKey($environmentId.ToUpperInvariant())) {
            $domainNames[$environmentId.ToUpperInvariant()]
        }
        else {
            $environmentId
        }
        $properties = Get-GTZFieldValue -InputObject $member -Name 'properties'
        [pscustomobject]@{
            Key             = ('{0}|{1}' -f $environmentId.Trim().ToUpperInvariant(), $objectId.Trim().ToUpperInvariant())
            MembershipId    = [string](Get-GTZFieldValue -InputObject $member -Name 'id')
            EnvironmentId   = $environmentId
            EnvironmentName = $environmentName
            ObjectId        = $objectId
            Name            = [string](Get-GTZFieldValue -InputObject $member -Name 'name')
            PrimaryKind     = [string](Get-GTZFieldValue -InputObject $member -Name 'primary_kind')
            Source          = Get-GTZFieldValue -InputObject $member -Name 'source'
            MetadataHash    = Get-GTZObjectHash -InputObject $properties
        }
    }

    $duplicates = @($records | Group-Object Key | Where-Object Count -gt 1)
    if ($duplicates.Count -gt 0) {
        throw "BloodHound returned duplicate environment_id + object_id membership keys: $($duplicates.Name -join ', ')"
    }
    return @($records | Sort-Object EnvironmentName, PrimaryKind, Name, ObjectId)
}

function Import-GTZSnapshot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Previous snapshot not found: $Path"
    }
    return Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
}

function Get-GTZLatestSnapshotPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SnapshotDirectory)

    if (-not (Test-Path -LiteralPath $SnapshotDirectory)) {
        return $null
    }
    $latest = Get-ChildItem -LiteralPath $SnapshotDirectory -File -Filter 'tier-zero-snapshot-*.json' |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1
    if ($null -eq $latest) { return $null }
    return $latest.FullName
}

function Compare-GTZSnapshots {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$CurrentRecords,
        [AllowEmptyCollection()][object[]]$PreviousRecords = @(),
        [switch]$HasBaseline
    )

    if (-not $HasBaseline) {
        return [pscustomobject]@{
            HasBaseline   = $false
            PreviousCount = 0
            Baseline      = @($CurrentRecords)
            Added         = @()
            Removed       = @()
            Changed       = @()
        }
    }

    $currentByKey = @{}
    foreach ($record in $CurrentRecords) { $currentByKey[[string]$record.Key] = $record }
    $previousByKey = @{}
    foreach ($record in $PreviousRecords) { $previousByKey[[string]$record.Key] = $record }

    $added = @($CurrentRecords | Where-Object { -not $previousByKey.ContainsKey([string]$_.Key) })
    $removed = @($PreviousRecords | Where-Object { -not $currentByKey.ContainsKey([string]$_.Key) })
    $changed = [System.Collections.Generic.List[object]]::new()
    $fields = @('Name', 'PrimaryKind', 'EnvironmentName', 'Source', 'MetadataHash')
    foreach ($current in $CurrentRecords) {
        if (-not $previousByKey.ContainsKey([string]$current.Key)) {
            continue
        }
        $previous = $previousByKey[[string]$current.Key]
        $changedFields = [System.Collections.Generic.List[string]]::new()
        foreach ($field in $fields) {
            $before = Get-GTZFieldValue -InputObject $previous -Name $field
            $after = Get-GTZFieldValue -InputObject $current -Name $field
            if ([string]$before -cne [string]$after) {
                $changedFields.Add($(if ($field -eq 'MetadataHash') { 'Properties' } else { $field }))
            }
        }
        if ($changedFields.Count -gt 0) {
            $changed.Add([pscustomobject]@{
                Key                 = $current.Key
                EnvironmentId       = $current.EnvironmentId
                EnvironmentName     = $current.EnvironmentName
                ObjectId            = $current.ObjectId
                Name                = $current.Name
                PrimaryKind         = $current.PrimaryKind
                ChangedFields       = $changedFields -join ', '
                PreviousName        = Get-GTZFieldValue -InputObject $previous -Name 'Name'
                PreviousPrimaryKind = Get-GTZFieldValue -InputObject $previous -Name 'PrimaryKind'
            })
        }
    }

    return [pscustomobject]@{
        HasBaseline   = $true
        PreviousCount = $PreviousRecords.Count
        Baseline      = @()
        Added         = @($added | Sort-Object EnvironmentName, PrimaryKind, Name)
        Removed       = @($removed | Sort-Object EnvironmentName, PrimaryKind, Name)
        Changed       = @($changed.ToArray() | Sort-Object EnvironmentName, PrimaryKind, Name)
    }
}

function Save-GTZSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SnapshotDirectory,
        [Parameter(Mandatory)]$Tag,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Records,
        [Parameter(Mandatory)][datetime]$GeneratedAt,
        [Parameter(Mandatory)][string]$ReportId,
        [AllowEmptyCollection()][string[]]$EnvironmentId = @()
    )

    if (-not (Test-Path -LiteralPath $SnapshotDirectory)) {
        New-Item -ItemType Directory -Path $SnapshotDirectory -Force | Out-Null
    }
    $stamp = $GeneratedAt.ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    $path = Join-Path $SnapshotDirectory "tier-zero-snapshot-$stamp-$ReportId.json"
    $payload = [ordered]@{
        schema_version   = 1
        report_id       = $ReportId
        generated_at_utc = $GeneratedAt.ToUniversalTime().ToString('o')
        tier_zero_tag   = $Tag
        scope           = [ordered]@{
            environment_ids = @($EnvironmentId | Sort-Object -Unique)
        }
        records         = @($Records)
    }
    $payload | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $path -Encoding UTF8
    return $path
}

function New-GTZReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ReportId,
        [Parameter(Mandatory)][datetime]$GeneratedAt,
        [Parameter(Mandatory)]$Tag,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$CurrentRecords,
        [Parameter(Mandatory)]$Drift,
        [AllowEmptyCollection()][string[]]$EnvironmentId = @(),
        [AllowNull()]$PostureHistory,
        [AllowNull()][string]$PreviousSnapshotPath,
        [AllowNull()][string]$CurrentSnapshotPath
    )

    return [pscustomobject]@{
        SchemaVersion        = 1
        ReportId             = $ReportId
        GeneratedAtUtc       = $GeneratedAt.ToUniversalTime().ToString('o')
        TierZeroTag          = $Tag
        Scope                = [pscustomobject]@{
            EnvironmentIds = @($EnvironmentId | Sort-Object -Unique)
        }
        PreviousSnapshotPath = $PreviousSnapshotPath
        CurrentSnapshotPath  = $CurrentSnapshotPath
        HasBaseline          = $Drift.HasBaseline
        Summary              = [pscustomobject]@{
            CurrentTierZero  = $CurrentRecords.Count
            PreviousTierZero = $Drift.PreviousCount
            Added            = @($Drift.Added).Count
            Removed          = @($Drift.Removed).Count
            Changed          = @($Drift.Changed).Count
        }
        CurrentTierZero = @($CurrentRecords)
        Baseline        = @($Drift.Baseline)
        Added           = @($Drift.Added)
        Removed         = @($Drift.Removed)
        Changed         = @($Drift.Changed)
        PostureHistory  = $PostureHistory
    }
}

function ConvertTo-GTZFindingRows {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Report)

    $rows = [System.Collections.Generic.List[object]]::new()
    $sets = @(
        [pscustomobject]@{ Name = 'Added'; Items = @($Report.Added); DetailField = $null },
        [pscustomobject]@{ Name = 'Removed'; Items = @($Report.Removed); DetailField = $null },
        [pscustomobject]@{ Name = 'Changed'; Items = @($Report.Changed); DetailField = 'ChangedFields' }
    )
    foreach ($set in $sets) {
        foreach ($item in $set.Items) {
            $details = if ($null -eq $set.DetailField) { $null } else { Get-GTZFieldValue -InputObject $item -Name $set.DetailField }
            $rows.Add([pscustomobject]@{
                Finding         = $set.Name
                Key             = Get-GTZFieldValue -InputObject $item -Name 'Key'
                EnvironmentId   = Get-GTZFieldValue -InputObject $item -Name 'EnvironmentId'
                EnvironmentName = Get-GTZFieldValue -InputObject $item -Name 'EnvironmentName'
                ObjectId        = Get-GTZFieldValue -InputObject $item -Name 'ObjectId'
                Name            = Get-GTZFieldValue -InputObject $item -Name 'Name'
                PrimaryKind     = Get-GTZFieldValue -InputObject $item -Name 'PrimaryKind'
                Details         = $details
            })
        }
    }
    return $rows.ToArray()
}

function Write-GTZReportArtifacts {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Report,
        [Parameter(Mandatory)][string]$OutputDirectory
    )

    if (-not (Test-Path -LiteralPath $OutputDirectory)) {
        New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    }
    $stamp = ([datetime]$Report.GeneratedAtUtc).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    $jsonPath = Join-Path $OutputDirectory "tier-zero-drift-$stamp-$($Report.ReportId).json"
    $inventoryPath = Join-Path $OutputDirectory "tier-zero-current-$stamp-$($Report.ReportId).csv"
    $findingsPath = Join-Path $OutputDirectory "tier-zero-findings-$stamp-$($Report.ReportId).csv"

    $Report | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $jsonPath -Encoding UTF8

    $inventoryColumns = @('Key', 'EnvironmentId', 'EnvironmentName', 'ObjectId', 'Name', 'PrimaryKind', 'Source', 'MetadataHash')
    $inventoryRows = @($Report.CurrentTierZero)
    if ($inventoryRows.Count -gt 0) {
        $inventoryRows | Select-Object -Property $inventoryColumns | Export-Csv -LiteralPath $inventoryPath -NoTypeInformation -Encoding UTF8
    }
    else {
        ($inventoryColumns | ForEach-Object { '"{0}"' -f $_ }) -join ',' | Set-Content -LiteralPath $inventoryPath -Encoding UTF8
    }

    $findingColumns = @('Finding', 'Key', 'EnvironmentId', 'EnvironmentName', 'ObjectId', 'Name', 'PrimaryKind', 'Details')
    $findingRows = @(ConvertTo-GTZFindingRows -Report $Report)
    if ($findingRows.Count -gt 0) {
        $findingRows | Select-Object -Property $findingColumns | Export-Csv -LiteralPath $findingsPath -NoTypeInformation -Encoding UTF8
    }
    else {
        ($findingColumns | ForEach-Object { '"{0}"' -f $_ }) -join ',' | Set-Content -LiteralPath $findingsPath -Encoding UTF8
    }

    return [pscustomobject]@{
        JsonReport   = $jsonPath
        InventoryCsv = $inventoryPath
        FindingsCsv  = $findingsPath
    }
}

Export-ModuleMember -Function @(
    'Import-GTZEnvFile',
    'Resolve-GTZConfigValue',
    'Get-GTZFieldValue',
    'ConvertTo-GTZApiPath',
    'New-GTZQueryPath',
    'New-GTZSignedHeaders',
    'Invoke-GTZApiRequest',
    'Get-GTZTierZeroTag',
    'Get-GTZAvailableDomains',
    'Get-GTZTierZeroMembers',
    'Get-GTZPostureHistory',
    'Get-GTZObjectHash',
    'ConvertTo-GTZTierZeroRecords',
    'Import-GTZSnapshot',
    'Get-GTZLatestSnapshotPath',
    'Compare-GTZSnapshots',
    'Save-GTZSnapshot',
    'New-GTZReport',
    'ConvertTo-GTZFindingRows',
    'Write-GTZReportArtifacts'
)
