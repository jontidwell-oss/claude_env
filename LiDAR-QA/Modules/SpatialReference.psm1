function New-SrsSimpleObject {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][System.Collections.IDictionary]$Properties)

    $obj = New-Object -TypeName PSObject
    foreach ($key in $Properties.Keys) {
        $obj | Add-Member -MemberType NoteProperty -Name ([string]$key) -Value $Properties[$key] -Force
    }
    return $obj
}

function Set-SrsNoteProperty {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]$Object,
        [Parameter(Mandatory=$true)][string]$Name,
        $Value
    )

    if ($Object.PSObject.Properties[$Name]) {
        $Object.PSObject.Properties[$Name].Value = $Value
    }
    else {
        $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value -Force
    }
}

function Get-SrsSettingBool {
    [CmdletBinding()]
    param(
        [hashtable]$Settings,
        [string]$Name,
        [bool]$DefaultValue = $false
    )

    if ($null -ne $Settings -and $Settings.ContainsKey($Name) -and $null -ne $Settings[$Name]) {
        return [bool]$Settings[$Name]
    }
    return $DefaultValue
}

function Get-SrsSettingString {
    [CmdletBinding()]
    param(
        [hashtable]$Settings,
        [string]$Name,
        [string]$DefaultValue = ''
    )

    if ($null -ne $Settings -and $Settings.ContainsKey($Name) -and $null -ne $Settings[$Name]) {
        return [string]$Settings[$Name]
    }
    return $DefaultValue
}

function Get-SrsSettingInt {
    [CmdletBinding()]
    param(
        [hashtable]$Settings,
        [string]$Name,
        [int]$DefaultValue = 10
    )

    if ($null -ne $Settings -and $Settings.ContainsKey($Name) -and $null -ne $Settings[$Name]) {
        $value = 0
        if ([int]::TryParse([string]$Settings[$Name], [ref]$value)) { return $value }
    }
    return $DefaultValue
}

function ConvertTo-SrsNormalizedName {
    [CmdletBinding()]
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    $out = $Value.ToLowerInvariant()
    $out = $out -replace '[^a-z0-9]+', ' '
    $out = $out -replace '\s+', ' '
    return $out.Trim()
}

function Test-SrsNameSimilar {
    [CmdletBinding()]
    param(
        [string]$LasName,
        [string]$ReferenceName
    )

    $a = ConvertTo-SrsNormalizedName $LasName
    $b = ConvertTo-SrsNormalizedName $ReferenceName
    if ([string]::IsNullOrWhiteSpace($a) -or [string]::IsNullOrWhiteSpace($b)) { return $false }
    return ($a.Contains($b) -or $b.Contains($a))
}

function Get-LasInfoWktText {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Raw)

    $match = [regex]::Match($Raw, '(?is)WKT\s+OGC\s+COORDINATE\s+SYSTEM:\s*(?<wkt>.*?)(?:\r?\n\s*variable\s+length\s+header\s+record|\r?\n\s*the\s+header\s+is\s+followed|\r?\n\s*reporting\s+minimum|\z)')
    if ($match.Success) {
        $wktRaw = [string]$match.Groups['wkt'].Value
        $parts = New-Object System.Collections.Generic.List[string]
        foreach ($line in @($wktRaw -split "`r?`n")) {
            $trimmed = ([string]$line).Trim()
            if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
            if ($trimmed -match '^(variable length header record|the header is followed|reporting minimum)') { break }
            $parts.Add($trimmed) | Out-Null
        }
        $candidate = ($parts.ToArray() -join ' ')
        if ($candidate -match '(COMPD_CS|PROJCS|GEOGCS|VERT_CS|COMPOUNDCRS|PROJCRS|GEODCRS|VERTCRS)\s*\[') {
            return $candidate.Trim()
        }
    }

    foreach ($line in @($Raw -split "`r?`n")) {
        $trimmed = ([string]$line).Trim()
        if ($trimmed -match '^(COMPD_CS|PROJCS|GEOGCS|VERT_CS|COMPOUNDCRS|PROJCRS|GEODCRS|VERTCRS)\s*\[') {
            return $trimmed
        }
    }

    return ''
}

function Get-WktSectionText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Wkt,
        [Parameter(Mandatory=$true)][string[]]$SectionNames
    )

    foreach ($sectionName in $SectionNames) {
        $escapedName = [regex]::Escape($sectionName)
        $m = [regex]::Match($Wkt, ('(?i)\b{0}\s*\[' -f $escapedName))
        if (-not $m.Success) { continue }

        $start = $m.Index
        $bracketIndex = $Wkt.IndexOf('[', $m.Index)
        if ($bracketIndex -lt 0) { continue }

        $depth = 0
        $inQuote = $false
        for ($i = $bracketIndex; $i -lt $Wkt.Length; $i++) {
            $ch = $Wkt[$i]
            if ($ch -eq '"') {
                $inQuote = -not $inQuote
                continue
            }
            if ($inQuote) { continue }
            if ($ch -eq '[') { $depth++ }
            elseif ($ch -eq ']') {
                $depth--
                if ($depth -eq 0) {
                    return $Wkt.Substring($start, ($i - $start + 1))
                }
            }
        }
    }

    return ''
}

function Get-WktSectionName {
    [CmdletBinding()]
    param([string]$SectionText)

    if ([string]::IsNullOrWhiteSpace($SectionText)) { return '' }
    $m = [regex]::Match($SectionText, '^\s*[A-Z_]+\s*\[\s*"(?<name>[^"]+)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($m.Success) { return [string]$m.Groups['name'].Value }
    return ''
}

function Get-WktEpsgCodes {
    [CmdletBinding()]
    param([string]$Text)

    $codes = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Text)) { return $codes.ToArray() }

    $patterns = @(
        'AUTHORITY\s*\[\s*"EPSG"\s*,\s*"(?<code>\d+)"\s*\]',
        'ID\s*\[\s*"EPSG"\s*,\s*"?(?<code>\d+)"?\s*\]'
    )

    foreach ($pattern in $patterns) {
        foreach ($m in [regex]::Matches($Text, $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
            $code = [string]$m.Groups['code'].Value
            if (-not [string]::IsNullOrWhiteSpace($code)) { $codes.Add($code) | Out-Null }
        }
    }

    return $codes.ToArray()
}

function Get-WktLastEpsgCode {
    [CmdletBinding()]
    param([string]$Text)

    $codes = @(Get-WktEpsgCodes -Text $Text)
    if ($codes.Count -eq 0) { return '' }
    return [string]$codes[$codes.Count - 1]
}

function Get-WktLastUnitName {
    [CmdletBinding()]
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $matches = [regex]::Matches($Text, 'UNIT\s*\[\s*"(?<name>[^"]+)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($matches.Count -eq 0) { return '' }
    return [string]$matches[$matches.Count - 1].Groups['name'].Value
}

function Get-WktProjectionMethod {
    [CmdletBinding()]
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $m = [regex]::Match($Text, 'PROJECTION\s*\[\s*"(?<name>[^"]+)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($m.Success) { return [string]$m.Groups['name'].Value }
    $m2 = [regex]::Match($Text, 'METHOD\s*\[\s*"(?<name>[^"]+)"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($m2.Success) { return [string]$m2.Groups['name'].Value }
    return ''
}

function Get-WktCrsSummary {
    [CmdletBinding()]
    param([string]$Wkt)

    $compoundSection = Get-WktSectionText -Wkt $Wkt -SectionNames @('COMPD_CS','COMPOUNDCRS')
    $projectedSection = Get-WktSectionText -Wkt $Wkt -SectionNames @('PROJCS','PROJCRS')
    $geographicSection = Get-WktSectionText -Wkt $Wkt -SectionNames @('GEOGCS','GEODCRS','GEOGCRS')
    $verticalSection = Get-WktSectionText -Wkt $Wkt -SectionNames @('VERT_CS','VERTCRS')

    $horizontalSection = $projectedSection
    if ([string]::IsNullOrWhiteSpace($horizontalSection)) { $horizontalSection = $geographicSection }

    $allCodes = @(Get-WktEpsgCodes -Text $Wkt)
    $allUnique = @($allCodes | Select-Object -Unique)

    $props = [ordered]@{}
    $props['WktText'] = $Wkt
    $props['WktLength'] = if ($null -ne $Wkt) { [int]$Wkt.Length } else { 0 }
    $props['AllEPSGCodes'] = ($allUnique -join '; ')
    $props['CompoundCRSName'] = Get-WktSectionName -SectionText $compoundSection
    $props['HorizontalCRSName'] = Get-WktSectionName -SectionText $horizontalSection
    $props['HorizontalEPSG'] = Get-WktLastEpsgCode -Text $horizontalSection
    $props['HorizontalUnit'] = Get-WktLastUnitName -Text $horizontalSection
    $props['ProjectionMethod'] = Get-WktProjectionMethod -Text $projectedSection
    $props['GeographicCRSName'] = Get-WktSectionName -SectionText $geographicSection
    $props['GeographicEPSG'] = Get-WktLastEpsgCode -Text $geographicSection
    $props['VerticalCRSName'] = Get-WktSectionName -SectionText $verticalSection
    $props['VerticalEPSG'] = Get-WktLastEpsgCode -Text $verticalSection
    $props['VerticalUnit'] = Get-WktLastUnitName -Text $verticalSection

    return (New-SrsSimpleObject -Properties $props)
}

function Invoke-EpsgIoLookup {
    [CmdletBinding()]
    param(
        [string]$Code,
        [int]$TimeoutSec = 5
    )

    $props = [ordered]@{}
    $props['Code'] = $Code
    $props['LookupStatus'] = 'SKIPPED'
    $props['Name'] = ''
    $props['Type'] = ''
    $props['Deprecated'] = $null
    $props['Url'] = ''
    $props['Error'] = ''

    if ([string]::IsNullOrWhiteSpace($Code)) {
        $props['Error'] = 'No EPSG code parsed from WKT.'
        return (New-SrsSimpleObject -Properties $props)
    }

    $uri = "https://epsg.io/$Code.json"
    $props['Url'] = $uri

    try {
        # Windows PowerShell 5.1 can default to older TLS settings on some machines.
        # This is a best-effort setting; firewall/proxy/offline environments may still block the lookup.
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls
        }
        catch { }

        $response = Invoke-RestMethod -Uri $uri -Method Get -TimeoutSec $TimeoutSec -ErrorAction Stop
        $props['LookupStatus'] = 'OK'
        if ($response.PSObject.Properties['name']) { $props['Name'] = [string]$response.name }
        elseif ($response.PSObject.Properties['title']) { $props['Name'] = [string]$response.title }
        elseif ($response.PSObject.Properties['results'] -and @($response.results).Count -gt 0 -and $response.results[0].PSObject.Properties['name']) { $props['Name'] = [string]$response.results[0].name }

        if ($response.PSObject.Properties['type']) { $props['Type'] = [string]$response.type }
        elseif ($response.PSObject.Properties['kind']) { $props['Type'] = [string]$response.kind }

        if ($response.PSObject.Properties['deprecated']) { $props['Deprecated'] = $response.deprecated }
    }
    catch {
        $message = $_.Exception.Message
        $props['LookupStatus'] = 'ERROR'
        $props['Error'] = $message

        # Treat common network/proxy/firewall conditions as unavailable instead of an SRS failure.
        if ($message -match '(Unable to connect|timed out|timeout|remote name could not be resolved|proxy|SSL/TLS|secure channel|connection|network)') {
            $props['LookupStatus'] = 'UNAVAILABLE'
        }
    }

    return (New-SrsSimpleObject -Properties $props)
}

function Invoke-SrsValidation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object[]]$Records,
        [Parameter(Mandatory=$true)][hashtable]$Settings,
        [switch]$CheckEpsgIo
    )

    $recordsOut = New-Object System.Collections.Generic.List[object]
    $rows = New-Object System.Collections.Generic.List[object]

    $expectedHorizontal = Get-SrsSettingString -Settings $Settings -Name 'ExpectedHorizontalEPSG' -DefaultValue ''
    $expectedVertical = Get-SrsSettingString -Settings $Settings -Name 'ExpectedVerticalEPSG' -DefaultValue ''
    $strictNameCompare = Get-SrsSettingBool -Settings $Settings -Name 'StrictSrsNameComparison' -DefaultValue $false
    $treatLookupErrorsAsWarnings = Get-SrsSettingBool -Settings $Settings -Name 'TreatEpsgIoErrorsAsWarnings' -DefaultValue $false
    $includeLookupErrorsInIssues = Get-SrsSettingBool -Settings $Settings -Name 'IncludeEpsgIoErrorsInSrsIssues' -DefaultValue $false
    $timeoutSec = Get-SrsSettingInt -Settings $Settings -Name 'EpsgIoTimeoutSec' -DefaultValue 10

    $doOnlineCheck = [bool]$CheckEpsgIo
    $lookupCache = @{}
    if (-not $doOnlineCheck) {
        $doOnlineCheck = Get-SrsSettingBool -Settings $Settings -Name 'EnableEpsgIoValidation' -DefaultValue $false
    }

    foreach ($record in @($Records)) {
        $issues = New-Object System.Collections.Generic.List[string]
        $severity = 'PASS'
        $wkt = ''
        $wktExtractStatus = 'NOT_FOUND'
        $srs = $null

        if ($record.PSObject.Properties['ReportPath'] -and -not [string]::IsNullOrWhiteSpace([string]$record.ReportPath) -and (Test-Path -LiteralPath ([string]$record.ReportPath) -PathType Leaf)) {
            try {
                $raw = Get-Content -LiteralPath ([string]$record.ReportPath) -Raw -ErrorAction Stop
                $wkt = Get-LasInfoWktText -Raw $raw
                if (-not [string]::IsNullOrWhiteSpace($wkt)) {
                    $wktExtractStatus = 'OK'
                    $srs = Get-WktCrsSummary -Wkt $wkt
                }
            }
            catch {
                $wktExtractStatus = 'ERROR'
                $issues.Add(('Unable to read/parse WKT: {0}' -f $_.Exception.Message)) | Out-Null
                if ($severity -ne 'CRITICAL') { $severity = 'WARNING' }
            }
        }
        else {
            $issues.Add('lasinfo report path missing or unavailable for SRS parsing') | Out-Null
            if ($severity -ne 'CRITICAL') { $severity = 'WARNING' }
        }

        if ($null -eq $srs) {
            $emptyProps = [ordered]@{}
            $emptyProps['WktText'] = ''
            $emptyProps['WktLength'] = 0
            $emptyProps['AllEPSGCodes'] = ''
            $emptyProps['CompoundCRSName'] = ''
            $emptyProps['HorizontalCRSName'] = ''
            $emptyProps['HorizontalEPSG'] = ''
            $emptyProps['HorizontalUnit'] = ''
            $emptyProps['ProjectionMethod'] = ''
            $emptyProps['GeographicCRSName'] = ''
            $emptyProps['GeographicEPSG'] = ''
            $emptyProps['VerticalCRSName'] = ''
            $emptyProps['VerticalEPSG'] = ''
            $emptyProps['VerticalUnit'] = ''
            $srs = New-SrsSimpleObject -Properties $emptyProps
        }

        if ([string]::IsNullOrWhiteSpace([string]$srs.HorizontalEPSG)) {
            $issues.Add('No horizontal/projected EPSG code parsed from WKT') | Out-Null
            if ($severity -ne 'CRITICAL') { $severity = 'WARNING' }
        }

        if (-not [string]::IsNullOrWhiteSpace($expectedHorizontal) -and [string]$srs.HorizontalEPSG -ne $expectedHorizontal) {
            $issues.Add(('Horizontal EPSG mismatch. Expected {0}; parsed {1}' -f $expectedHorizontal, [string]$srs.HorizontalEPSG)) | Out-Null
            $severity = 'CRITICAL'
        }

        if (-not [string]::IsNullOrWhiteSpace($expectedVertical) -and [string]$srs.VerticalEPSG -ne $expectedVertical) {
            $issues.Add(('Vertical EPSG mismatch. Expected {0}; parsed {1}' -f $expectedVertical, [string]$srs.VerticalEPSG)) | Out-Null
            $severity = 'CRITICAL'
        }

        $horizontalLookup = $null
        $verticalLookup = $null
        if ($doOnlineCheck) {
            $hCode = [string]$srs.HorizontalEPSG
            $vCode = [string]$srs.VerticalEPSG

            if (-not [string]::IsNullOrWhiteSpace($hCode)) {
                if (-not $lookupCache.ContainsKey($hCode)) { $lookupCache[$hCode] = Invoke-EpsgIoLookup -Code $hCode -TimeoutSec $timeoutSec }
                $horizontalLookup = $lookupCache[$hCode]
            }
            else {
                $horizontalLookup = Invoke-EpsgIoLookup -Code '' -TimeoutSec $timeoutSec
            }

            if (-not [string]::IsNullOrWhiteSpace($vCode)) {
                if (-not $lookupCache.ContainsKey($vCode)) { $lookupCache[$vCode] = Invoke-EpsgIoLookup -Code $vCode -TimeoutSec $timeoutSec }
                $verticalLookup = $lookupCache[$vCode]
            }
            else {
                $verticalLookup = Invoke-EpsgIoLookup -Code '' -TimeoutSec $timeoutSec
            }

            foreach ($lookup in @($horizontalLookup, $verticalLookup)) {
                if ($null -eq $lookup) { continue }
                if ([string]$lookup.LookupStatus -eq 'ERROR' -or [string]$lookup.LookupStatus -eq 'UNAVAILABLE') {
                    $msg = ('EPSG.io lookup {0} for EPSG:{1}: {2}' -f ([string]$lookup.LookupStatus).ToLowerInvariant(), $lookup.Code, $lookup.Error)
                    if ($includeLookupErrorsInIssues) {
                        $issues.Add($msg) | Out-Null
                        if ($treatLookupErrorsAsWarnings -and $severity -ne 'CRITICAL') { $severity = 'WARNING' }
                    }
                }
            }

            if ($null -ne $horizontalLookup -and [string]$horizontalLookup.LookupStatus -eq 'OK' -and [string]$horizontalLookup.Deprecated -eq 'True') {
                $issues.Add(('Horizontal EPSG:{0} is marked deprecated by EPSG.io' -f $horizontalLookup.Code)) | Out-Null
                if ($severity -ne 'CRITICAL') { $severity = 'WARNING' }
            }
            if ($null -ne $verticalLookup -and [string]$verticalLookup.LookupStatus -eq 'OK' -and [string]$verticalLookup.Deprecated -eq 'True') {
                $issues.Add(('Vertical EPSG:{0} is marked deprecated by EPSG.io' -f $verticalLookup.Code)) | Out-Null
                if ($severity -ne 'CRITICAL') { $severity = 'WARNING' }
            }

            if ($strictNameCompare -and $null -ne $horizontalLookup -and [string]$horizontalLookup.LookupStatus -eq 'OK' -and -not (Test-SrsNameSimilar -LasName ([string]$srs.HorizontalCRSName) -ReferenceName ([string]$horizontalLookup.Name))) {
                $issues.Add(('Horizontal CRS name differs from EPSG.io. LAS="{0}"; EPSG.io="{1}"' -f [string]$srs.HorizontalCRSName, [string]$horizontalLookup.Name)) | Out-Null
                if ($severity -ne 'CRITICAL') { $severity = 'WARNING' }
            }
            if ($strictNameCompare -and $null -ne $verticalLookup -and [string]$verticalLookup.LookupStatus -eq 'OK' -and -not [string]::IsNullOrWhiteSpace([string]$srs.VerticalEPSG) -and -not (Test-SrsNameSimilar -LasName ([string]$srs.VerticalCRSName) -ReferenceName ([string]$verticalLookup.Name))) {
                $issues.Add(('Vertical CRS name differs from EPSG.io. LAS="{0}"; EPSG.io="{1}"' -f [string]$srs.VerticalCRSName, [string]$verticalLookup.Name)) | Out-Null
                if ($severity -ne 'CRITICAL') { $severity = 'WARNING' }
            }
        }

        $hLookupStatus = if ($null -ne $horizontalLookup) { [string]$horizontalLookup.LookupStatus } else { if ($doOnlineCheck) { 'SKIPPED' } else { 'DISABLED' } }
        $vLookupStatus = if ($null -ne $verticalLookup) { [string]$verticalLookup.LookupStatus } else { if ($doOnlineCheck) { 'SKIPPED' } else { 'DISABLED' } }
        $hName = if ($null -ne $horizontalLookup) { [string]$horizontalLookup.Name } else { '' }
        $vName = if ($null -ne $verticalLookup) { [string]$verticalLookup.Name } else { '' }
        $hDep = if ($null -ne $horizontalLookup) { $horizontalLookup.Deprecated } else { $null }
        $vDep = if ($null -ne $verticalLookup) { $verticalLookup.Deprecated } else { $null }
        $hErr = if ($null -ne $horizontalLookup) { [string]$horizontalLookup.Error } else { '' }
        $vErr = if ($null -ne $verticalLookup) { [string]$verticalLookup.Error } else { '' }

        $issueText = ($issues.ToArray() -join ' | ')
        if ([string]::IsNullOrWhiteSpace($issueText)) { $issueText = '' }

        Set-SrsNoteProperty -Object $record -Name 'SRSSeverity' -Value $severity
        Set-SrsNoteProperty -Object $record -Name 'SRSIssues' -Value $issueText
        Set-SrsNoteProperty -Object $record -Name 'WKTExtractStatus' -Value $wktExtractStatus
        Set-SrsNoteProperty -Object $record -Name 'WKTLength' -Value $srs.WktLength
        Set-SrsNoteProperty -Object $record -Name 'AllEPSGCodes' -Value $srs.AllEPSGCodes
        Set-SrsNoteProperty -Object $record -Name 'CompoundCRSName' -Value $srs.CompoundCRSName
        Set-SrsNoteProperty -Object $record -Name 'HorizontalCRSName' -Value $srs.HorizontalCRSName
        Set-SrsNoteProperty -Object $record -Name 'HorizontalEPSG' -Value $srs.HorizontalEPSG
        Set-SrsNoteProperty -Object $record -Name 'HorizontalUnit' -Value $srs.HorizontalUnit
        Set-SrsNoteProperty -Object $record -Name 'ProjectionMethod' -Value $srs.ProjectionMethod
        Set-SrsNoteProperty -Object $record -Name 'GeographicCRSName' -Value $srs.GeographicCRSName
        Set-SrsNoteProperty -Object $record -Name 'GeographicEPSG' -Value $srs.GeographicEPSG
        Set-SrsNoteProperty -Object $record -Name 'VerticalCRSName' -Value $srs.VerticalCRSName
        Set-SrsNoteProperty -Object $record -Name 'VerticalEPSG' -Value $srs.VerticalEPSG
        Set-SrsNoteProperty -Object $record -Name 'VerticalUnit' -Value $srs.VerticalUnit
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoCheckEnabled' -Value $doOnlineCheck
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoHorizontalLookupStatus' -Value $hLookupStatus
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoVerticalLookupStatus' -Value $vLookupStatus
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoHorizontalName' -Value $hName
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoVerticalName' -Value $vName
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoHorizontalDeprecated' -Value $hDep
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoVerticalDeprecated' -Value $vDep
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoHorizontalError' -Value $hErr
        Set-SrsNoteProperty -Object $record -Name 'EpsgIoVerticalError' -Value $vErr

        $rowProps = [ordered]@{}
        $rowProps['FileName'] = $record.FileName
        $rowProps['SourceFile'] = $record.SourceFile
        $rowProps['ReportPath'] = $record.ReportPath
        $rowProps['SRSSeverity'] = $severity
        $rowProps['SRSIssues'] = $issueText
        $rowProps['WKTExtractStatus'] = $wktExtractStatus
        $rowProps['AllEPSGCodes'] = $srs.AllEPSGCodes
        $rowProps['CompoundCRSName'] = $srs.CompoundCRSName
        $rowProps['HorizontalEPSG'] = $srs.HorizontalEPSG
        $rowProps['HorizontalCRSName'] = $srs.HorizontalCRSName
        $rowProps['HorizontalUnit'] = $srs.HorizontalUnit
        $rowProps['ProjectionMethod'] = $srs.ProjectionMethod
        $rowProps['GeographicEPSG'] = $srs.GeographicEPSG
        $rowProps['GeographicCRSName'] = $srs.GeographicCRSName
        $rowProps['VerticalEPSG'] = $srs.VerticalEPSG
        $rowProps['VerticalCRSName'] = $srs.VerticalCRSName
        $rowProps['VerticalUnit'] = $srs.VerticalUnit
        $rowProps['EpsgIoCheckEnabled'] = $doOnlineCheck
        $rowProps['EpsgIoHorizontalLookupStatus'] = $hLookupStatus
        $rowProps['EpsgIoHorizontalName'] = $hName
        $rowProps['EpsgIoHorizontalDeprecated'] = $hDep
        $rowProps['EpsgIoHorizontalError'] = $hErr
        $rowProps['EpsgIoVerticalLookupStatus'] = $vLookupStatus
        $rowProps['EpsgIoVerticalName'] = $vName
        $rowProps['EpsgIoVerticalDeprecated'] = $vDep
        $rowProps['EpsgIoVerticalError'] = $vErr
        $rows.Add((New-SrsSimpleObject -Properties $rowProps)) | Out-Null
        $recordsOut.Add($record) | Out-Null
    }

    $resultProps = [ordered]@{}
    $resultProps['Records'] = $recordsOut.ToArray()
    $resultProps['Rows'] = $rows.ToArray()
    $resultProps['OnlineCheckEnabled'] = $doOnlineCheck
    return (New-SrsSimpleObject -Properties $resultProps)
}

Export-ModuleMember -Function Invoke-SrsValidation, Get-LasInfoWktText, Get-WktCrsSummary, Invoke-EpsgIoLookup
