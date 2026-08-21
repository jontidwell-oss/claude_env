function New-QASimpleObject {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][System.Collections.IDictionary]$Properties)

    $obj = New-Object -TypeName PSObject
    foreach ($key in $Properties.Keys) {
        $obj | Add-Member -MemberType NoteProperty -Name ([string]$key) -Value $Properties[$key] -Force
    }
    return $obj
}

function Get-QAModeValue {
    [CmdletBinding()]
    param([object[]]$Values)

    $clean = @($Values | Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace([string]$_) })
    if ($clean.Count -eq 0) { return $null }

    return ($clean | Group-Object | Sort-Object -Property @{Expression='Count';Descending=$true}, Name | Select-Object -First 1).Name
}

function Join-QAValues {
    [CmdletBinding()]
    param([object[]]$Values)

    $clean = @($Values | Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace([string]$_) } | Sort-Object -Unique)
    if ($clean.Count -eq 0) { return '' }
    return ($clean -join '; ')
}

function ConvertFrom-QAJsonArray {
    [CmdletBinding()]
    param([string]$Json)

    if ([string]::IsNullOrWhiteSpace($Json)) { return @() }

    try {
        $items = ConvertFrom-Json -InputObject $Json
        return @($items)
    }
    catch {
        return @()
    }
}

function Get-QAClassCount {
    [CmdletBinding()]
    param(
        [object[]]$ClassItems,
        [int]$ClassCode
    )

    $sum = 0L
    foreach ($item in @($ClassItems | Where-Object { $null -ne $_.ClassCode -and [int]$_.ClassCode -eq $ClassCode })) {
        $sum += [int64]$item.Count
    }
    return $sum
}

function Get-QAFlagClassCount {
    [CmdletBinding()]
    param(
        [object[]]$FlagItems,
        [string]$FlagType,
        [int]$ClassCode
    )

    $sum = 0L
    foreach ($item in @($FlagItems | Where-Object { $_.Scope -eq 'Class' -and [string]$_.FlagType -eq $FlagType -and $null -ne $_.ClassCode -and [int]$_.ClassCode -eq $ClassCode })) {
        $sum += [int64]$item.Count
    }
    return $sum
}

function Get-QAFlagTotalsByType {
    [CmdletBinding()]
    param([object[]]$FlagItems)

    $rows = @($FlagItems | Where-Object { $_.Scope -eq 'Total' })
    return @($rows | Group-Object FlagType | ForEach-Object {
        $sum = 0L
        foreach ($item in @($_.Group)) { $sum += [int64]$item.Count }
        $props = [ordered]@{}
        $props['FlagType'] = [string]$_.Name
        $props['Count'] = $sum
        New-QASimpleObject -Properties $props
    })
}

function Get-QAFlagClassSumsByType {
    [CmdletBinding()]
    param([object[]]$FlagItems)

    $rows = @($FlagItems | Where-Object { $_.Scope -eq 'Class' })
    return @($rows | Group-Object FlagType | ForEach-Object {
        $sum = 0L
        foreach ($item in @($_.Group)) { $sum += [int64]$item.Count }
        $props = [ordered]@{}
        $props['FlagType'] = [string]$_.Name
        $props['Count'] = $sum
        New-QASimpleObject -Properties $props
    })
}

function Get-QASettingBool {
    [CmdletBinding()]
    param(
        [hashtable]$Settings,
        [string]$Name,
        [bool]$DefaultValue = $false
    )

    if ($Settings.ContainsKey($Name) -and $null -ne $Settings[$Name]) {
        return [bool]$Settings[$Name]
    }
    return $DefaultValue
}

function Copy-QARecordWithStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]$Record,
        [Parameter(Mandatory=$true)][string]$Severity,
        [string]$IssueText
    )

    $out = [ordered]@{}
    foreach ($prop in $Record.PSObject.Properties) {
        if ($prop.Name -ne 'QASeverity' -and $prop.Name -ne 'QAIssues') {
            $out[$prop.Name] = $prop.Value
        }
    }
    $out['QASeverity'] = $Severity
    $out['QAIssues'] = $IssueText
    return (New-QASimpleObject -Properties $out)
}

function Test-LiDARQaRules {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object[]]$Records,
        [Parameter(Mandatory=$true)][hashtable]$Settings
    )

    $recordsIn = @($Records)
    $recordsOut = New-Object System.Collections.Generic.List[object]
    $failures = New-Object System.Collections.Generic.List[object]

    $modeVersion = Get-QAModeValue -Values @($recordsIn | ForEach-Object { $_.LASVersion })
    $modeFormat  = Get-QAModeValue -Values @($recordsIn | ForEach-Object { $_.PointDataFormat })
    $modeScale   = Get-QAModeValue -Values @($recordsIn | ForEach-Object { $_.ScaleXYZ })
    $modeLAH     = Get-QAModeValue -Values @($recordsIn | ForEach-Object { $_.LengthAfterHeaderValues })

    $checkNoiseWithheld = Get-QASettingBool -Settings $Settings -Name 'CheckNoiseClassesWithheld' -DefaultValue $true
    $noiseClassCodes = @(7,18)
    if ($Settings.ContainsKey('NoiseClassCodes') -and $null -ne $Settings.NoiseClassCodes) {
        $noiseClassCodes = @($Settings.NoiseClassCodes)
    }

    foreach ($record in $recordsIn) {
        $critical = New-Object System.Collections.Generic.List[string]
        $warnings = New-Object System.Collections.Generic.List[string]

        if ($record.ParseStatus -ne 'OK') {
            $critical.Add(('Parse status: {0}' -f $record.ParseStatus)) | Out-Null
        }

        if ($null -eq $record.PointCount -or [int64]$record.PointCount -le 0) {
            $critical.Add('Zero or missing point count') | Out-Null
        }

        if ([bool]$Settings.RequireWKT -and -not [bool]$record.WKTPresent) {
            $critical.Add('Missing WKT') | Out-Null
        }

        if (-not [bool]$record.ProjectionInfoPresent) {
            $warnings.Add('No projection info detected') | Out-Null
        }

        if ($null -eq $record.VLRCount) {
            $warnings.Add('Missing VLR count') | Out-Null
        }

        if ([string]$record.LASVersion -eq '1.4' -and $null -eq $record.ExtendedPointRecords) {
            $warnings.Add('LAS 1.4 report missing extended point record field') | Out-Null
        }

        if ($null -eq $record.ScaleXYZ) {
            $warnings.Add('Missing scale factor') | Out-Null
        }

        if ($null -ne $record.MinX -and $null -ne $record.MaxX -and [double]$record.MinX -ge [double]$record.MaxX) {
            $warnings.Add('Suspicious X coordinate range') | Out-Null
        }
        if ($null -ne $record.MinY -and $null -ne $record.MaxY -and [double]$record.MinY -ge [double]$record.MaxY) {
            $warnings.Add('Suspicious Y coordinate range') | Out-Null
        }
        if ($null -ne $record.MinZ -and $null -ne $record.MaxZ -and [double]$record.MinZ -ge [double]$record.MaxZ) {
            $warnings.Add('Suspicious Z coordinate range') | Out-Null
        }

        if (-not [string]::IsNullOrWhiteSpace([string]$Settings.ExpectedLasVersion)) {
            if ([string]$record.LASVersion -ne [string]$Settings.ExpectedLasVersion) {
                $critical.Add(('Unexpected LAS version: {0}' -f $record.LASVersion)) | Out-Null
            }
        }
        elseif ($null -ne $modeVersion -and [string]$record.LASVersion -ne [string]$modeVersion) {
            $warnings.Add(('Mixed LAS version: {0}' -f $record.LASVersion)) | Out-Null
        }

        if ($null -ne $Settings.ExpectedPointFormat -and -not [string]::IsNullOrWhiteSpace([string]$Settings.ExpectedPointFormat)) {
            if ([string]$record.PointDataFormat -ne [string]$Settings.ExpectedPointFormat) {
                $critical.Add(('Unexpected point format: {0}' -f $record.PointDataFormat)) | Out-Null
            }
        }
        elseif ($null -ne $modeFormat -and [string]$record.PointDataFormat -ne [string]$modeFormat) {
            $warnings.Add(('Mixed point format: {0}' -f $record.PointDataFormat)) | Out-Null
        }

        if (-not [string]::IsNullOrWhiteSpace([string]$Settings.RequiredScaleXYZ)) {
            if ([string]$record.ScaleXYZ -ne [string]$Settings.RequiredScaleXYZ) {
                $critical.Add(('Unexpected scale XYZ: {0}' -f $record.ScaleXYZ)) | Out-Null
            }
        }
        elseif ($null -ne $modeScale -and [string]$record.ScaleXYZ -ne [string]$modeScale) {
            $warnings.Add(('Mixed scale XYZ: {0}' -f $record.ScaleXYZ)) | Out-Null
        }

        if (-not [string]::IsNullOrWhiteSpace([string]$Settings.ExpectedGeneratingSoftware)) {
            $expectedSoftware = [regex]::Escape([string]$Settings.ExpectedGeneratingSoftware)
            if ([string]$record.GeneratingSoftware -notmatch $expectedSoftware) {
                $warnings.Add(('Unexpected generating software: {0}' -f $record.GeneratingSoftware)) | Out-Null
            }
        }



        # Keyword-search / old qc_errors QA.
        if ($record.PSObject.Properties['KeywordCriticalHitCount'] -and [int]$record.KeywordCriticalHitCount -gt 0) {
            $critical.Add(('Keyword search found {0} critical hit(s)' -f $record.KeywordCriticalHitCount)) | Out-Null
        }
        if ($record.PSObject.Properties['KeywordWarningHitCount'] -and [int]$record.KeywordWarningHitCount -gt 0) {
            $warnings.Add(('Keyword search found {0} warning hit(s)' -f $record.KeywordWarningHitCount)) | Out-Null
        }

        if ($record.PSObject.Properties['LengthAfterHeaderValues']) {
            if ([string]::IsNullOrWhiteSpace([string]$record.LengthAfterHeaderValues)) {
                $warnings.Add('No length after header values parsed') | Out-Null
            }
            elseif ($null -ne $modeLAH -and [string]$record.LengthAfterHeaderValues -ne [string]$modeLAH) {
                $warnings.Add(('Mixed length after header values: {0}' -f $record.LengthAfterHeaderValues)) | Out-Null
            }
        }

        if ($record.PSObject.Properties['GpsTimeMin'] -and $record.PSObject.Properties['GpsTimeMax']) {
            if ($null -ne $record.GpsTimeMin -and $null -ne $record.GpsTimeMax -and [double]$record.GpsTimeMin -gt [double]$record.GpsTimeMax) {
                $warnings.Add('Suspicious GPS time range') | Out-Null
            }
        }

        # Spatial reference / EPSG QA.
        if ($record.PSObject.Properties['SRSSeverity']) {
            $srsSeverity = [string]$record.SRSSeverity
            $srsIssues = ''
            if ($record.PSObject.Properties['SRSIssues'] -and -not [string]::IsNullOrWhiteSpace([string]$record.SRSIssues)) {
                $srsIssues = [string]$record.SRSIssues
            }
            if ($srsSeverity -eq 'CRITICAL') {
                if ([string]::IsNullOrWhiteSpace($srsIssues)) { $srsIssues = 'Spatial reference QA failed' }
                $critical.Add(('SRS QA: {0}' -f $srsIssues)) | Out-Null
            }
            elseif ($srsSeverity -eq 'WARNING') {
                if ([string]::IsNullOrWhiteSpace($srsIssues)) { $srsIssues = 'Spatial reference QA warning' }
                $warnings.Add(('SRS QA: {0}' -f $srsIssues)) | Out-Null
            }
        }

        # Classification and flag QA.
        $classItems = @(ConvertFrom-QAJsonArray -Json ([string]$record.ClassificationCountsJson))
        $flagItems = @(ConvertFrom-QAJsonArray -Json ([string]$record.FlagCountsJson))

        if ([bool]$record.HasClassHistogram) {
            if ($null -ne $record.ClassHistogramDelta -and [int64]$record.ClassHistogramDelta -ne 0) {
                $warnings.Add(('Classification histogram does not match point count. Delta: {0}' -f $record.ClassHistogramDelta)) | Out-Null
            }
        }
        else {
            $warnings.Add('No classification histogram parsed') | Out-Null
        }

        $flagTotals = @(Get-QAFlagTotalsByType -FlagItems $flagItems)
        $flagClassSums = @(Get-QAFlagClassSumsByType -FlagItems $flagItems)
        foreach ($flagTotal in $flagTotals) {
            $matchingClassSum = @($flagClassSums | Where-Object { [string]$_.FlagType -eq [string]$flagTotal.FlagType } | Select-Object -First 1)
            if ($matchingClassSum.Count -gt 0 -and [int64]$matchingClassSum[0].Count -ne [int64]$flagTotal.Count) {
                $warnings.Add(('Flag total/detail mismatch for {0}. Total={1}; class detail sum={2}' -f $flagTotal.FlagType, $flagTotal.Count, $matchingClassSum[0].Count)) | Out-Null
            }
        }

        foreach ($flagClass in @($flagItems | Where-Object { $_.Scope -eq 'Class' -and $null -ne $_.ClassCode })) {
            $classTotal = Get-QAClassCount -ClassItems $classItems -ClassCode ([int]$flagClass.ClassCode)
            if ([int64]$flagClass.Count -gt [int64]$classTotal) {
                $critical.Add(('Flagged count exceeds class count. Flag={0}; Class={1}; Flagged={2}; ClassTotal={3}' -f $flagClass.FlagType, $flagClass.ClassCode, $flagClass.Count, $classTotal)) | Out-Null
            }
        }

        if ($checkNoiseWithheld) {
            foreach ($classCode in $noiseClassCodes) {
                $classCodeInt = [int]$classCode
                $classCount = Get-QAClassCount -ClassItems $classItems -ClassCode $classCodeInt
                $withheldCount = Get-QAFlagClassCount -FlagItems $flagItems -FlagType 'withheld' -ClassCode $classCodeInt
                if ($classCount -gt 0 -and $withheldCount -lt $classCount) {
                    $warnings.Add(('Class {0} has {1} points but only {2} withheld-flagged points' -f $classCodeInt, $classCount, $withheldCount)) | Out-Null
                }
            }
        }

        $severity = 'PASS'
        if ($critical.Count -gt 0) { $severity = 'CRITICAL' }
        elseif ($warnings.Count -gt 0) { $severity = 'WARNING' }

        $issues = @()
        if ($critical.Count -gt 0) { $issues += @($critical | ForEach-Object { "CRITICAL: $_" }) }
        if ($warnings.Count -gt 0) { $issues += @($warnings | ForEach-Object { "WARNING: $_" }) }
        $issueText = ($issues -join ' | ')

        $updated = Copy-QARecordWithStatus -Record $record -Severity $severity -IssueText $issueText
        $recordsOut.Add($updated) | Out-Null

        if ($severity -ne 'PASS') {
            $failureProps = [ordered]@{}
            $failureProps['FileName'] = $updated.FileName
            $failureProps['SourceFile'] = $updated.SourceFile
            $failureProps['Severity'] = $severity
            $failureProps['Issues'] = $issueText
            $failureProps['PointCount'] = $updated.PointCount
            $failureProps['LASVersion'] = $updated.LASVersion
            $failureProps['PointDataFormat'] = $updated.PointDataFormat
            $failureProps['ScaleXYZ'] = $updated.ScaleXYZ
            $failureProps['WKTPresent'] = $updated.WKTPresent
            $failureProps['HasClassHistogram'] = $updated.HasClassHistogram
            $failureProps['ClassHistogramDelta'] = $updated.ClassHistogramDelta
            $failureProps['WithheldFlagTotal'] = $updated.WithheldFlagTotal
            $failureProps['SyntheticFlagTotal'] = $updated.SyntheticFlagTotal
            $failureProps['KeypointFlagTotal'] = $updated.KeypointFlagTotal
            $failureProps['OverlapFlagTotal'] = $updated.OverlapFlagTotal
            $failureProps['KeywordHitCount'] = $updated.KeywordHitCount
            $failureProps['KeywordWarningHitCount'] = $updated.KeywordWarningHitCount
            $failureProps['KeywordCriticalHitCount'] = $updated.KeywordCriticalHitCount
            $failureProps['FirstReturnCount'] = $updated.FirstReturnCount
            $failureProps['TileArea'] = $updated.TileArea
            $failureProps['FirstReturnDensity'] = $updated.FirstReturnDensity
            $failureProps['FirstReturnSpacing'] = $updated.FirstReturnSpacing
            if ($updated.PSObject.Properties['HorizontalUnit']) { $failureProps['HorizontalUnit'] = $updated.HorizontalUnit }
            $failureProps['PointSpacing'] = $updated.PointSpacing
            $failureProps['GpsTimeMin'] = $updated.GpsTimeMin
            $failureProps['GpsTimeMax'] = $updated.GpsTimeMax
            $failureProps['LengthAfterHeaderValues'] = $updated.LengthAfterHeaderValues
            if ($updated.PSObject.Properties['SRSSeverity']) { $failureProps['SRSSeverity'] = $updated.SRSSeverity }
            if ($updated.PSObject.Properties['SRSIssues']) { $failureProps['SRSIssues'] = $updated.SRSIssues }
            if ($updated.PSObject.Properties['HorizontalEPSG']) { $failureProps['HorizontalEPSG'] = $updated.HorizontalEPSG }
            if ($updated.PSObject.Properties['VerticalEPSG']) { $failureProps['VerticalEPSG'] = $updated.VerticalEPSG }
            if ($updated.PSObject.Properties['EpsgIoHorizontalLookupStatus']) { $failureProps['EpsgIoHorizontalLookupStatus'] = $updated.EpsgIoHorizontalLookupStatus }
            if ($updated.PSObject.Properties['EpsgIoVerticalLookupStatus']) { $failureProps['EpsgIoVerticalLookupStatus'] = $updated.EpsgIoVerticalLookupStatus }
            $failureProps['ReportPath'] = $updated.ReportPath
            $failures.Add((New-QASimpleObject -Properties $failureProps)) | Out-Null
        }
    }

    $totalPointCount = 0L
    $totalFirstReturnCount = 0L
    $densityFirstReturnCount = 0L
    $totalDensityArea = 0.0
    $densityTileCount = 0
    $totalClassHistogram = 0L
    $totalWithheld = 0L
    $totalSynthetic = 0L
    $totalKeypoint = 0L
    $totalOverlap = 0L
    $totalKeywordHits = 0L
    $totalKeywordWarnings = 0L
    $totalKeywordCritical = 0L
    $srsCriticalCount = 0
    $srsWarningCount = 0
    $epsgIoEnabledCount = 0
    $epsgIoErrorCount = 0

    foreach ($record in $recordsOut) {
        if ($null -ne $record.PointCount) { $totalPointCount += [int64]$record.PointCount }
        if ($record.PSObject.Properties['FirstReturnCount'] -and $null -ne $record.FirstReturnCount) {
            $totalFirstReturnCount += [int64]$record.FirstReturnCount
        }
        if ($record.PSObject.Properties['TileArea'] -and $record.PSObject.Properties['FirstReturnCount'] -and
            $null -ne $record.TileArea -and [double]$record.TileArea -gt 0 -and
            $null -ne $record.FirstReturnCount -and [int64]$record.FirstReturnCount -gt 0) {
            $totalDensityArea += [double]$record.TileArea
            $densityFirstReturnCount += [int64]$record.FirstReturnCount
            $densityTileCount++
        }
        if ($null -ne $record.ClassHistogramTotal) { $totalClassHistogram += [int64]$record.ClassHistogramTotal }
        if ($null -ne $record.WithheldFlagTotal) { $totalWithheld += [int64]$record.WithheldFlagTotal }
        if ($null -ne $record.SyntheticFlagTotal) { $totalSynthetic += [int64]$record.SyntheticFlagTotal }
        if ($null -ne $record.KeypointFlagTotal) { $totalKeypoint += [int64]$record.KeypointFlagTotal }
        if ($null -ne $record.OverlapFlagTotal) { $totalOverlap += [int64]$record.OverlapFlagTotal }
        if ($record.PSObject.Properties['KeywordHitCount'] -and $null -ne $record.KeywordHitCount) { $totalKeywordHits += [int64]$record.KeywordHitCount }
        if ($record.PSObject.Properties['KeywordWarningHitCount'] -and $null -ne $record.KeywordWarningHitCount) { $totalKeywordWarnings += [int64]$record.KeywordWarningHitCount }
        if ($record.PSObject.Properties['KeywordCriticalHitCount'] -and $null -ne $record.KeywordCriticalHitCount) { $totalKeywordCritical += [int64]$record.KeywordCriticalHitCount }
        if ($record.PSObject.Properties['SRSSeverity']) {
            if ([string]$record.SRSSeverity -eq 'CRITICAL') { $srsCriticalCount++ }
            elseif ([string]$record.SRSSeverity -eq 'WARNING') { $srsWarningCount++ }
        }
        if ($record.PSObject.Properties['EpsgIoCheckEnabled'] -and [bool]$record.EpsgIoCheckEnabled) { $epsgIoEnabledCount++ }
        if ($record.PSObject.Properties['EpsgIoHorizontalLookupStatus'] -and [string]$record.EpsgIoHorizontalLookupStatus -eq 'ERROR') { $epsgIoErrorCount++ }
        if ($record.PSObject.Properties['EpsgIoVerticalLookupStatus'] -and [string]$record.EpsgIoVerticalLookupStatus -eq 'ERROR') { $epsgIoErrorCount++ }
    }

    $criticalCount = @($recordsOut | Where-Object { $_.QASeverity -eq 'CRITICAL' }).Count
    $warningCount  = @($recordsOut | Where-Object { $_.QASeverity -eq 'WARNING' }).Count
    $status = 'PASS'
    if ($criticalCount -gt 0) { $status = 'FAIL' }
    elseif ($warningCount -gt 0) { $status = 'PASS_WITH_WARNINGS' }

    $minX = @($recordsOut | Where-Object { $null -ne $_.MinX } | ForEach-Object { [double]$_.MinX } | Measure-Object -Minimum).Minimum
    $minY = @($recordsOut | Where-Object { $null -ne $_.MinY } | ForEach-Object { [double]$_.MinY } | Measure-Object -Minimum).Minimum
    $minZ = @($recordsOut | Where-Object { $null -ne $_.MinZ } | ForEach-Object { [double]$_.MinZ } | Measure-Object -Minimum).Minimum
    $maxX = @($recordsOut | Where-Object { $null -ne $_.MaxX } | ForEach-Object { [double]$_.MaxX } | Measure-Object -Maximum).Maximum
    $maxY = @($recordsOut | Where-Object { $null -ne $_.MaxY } | ForEach-Object { [double]$_.MaxY } | Measure-Object -Maximum).Maximum
    $maxZ = @($recordsOut | Where-Object { $null -ne $_.MaxZ } | ForEach-Object { [double]$_.MaxZ } | Measure-Object -Maximum).Maximum

    $projectFirstReturnDensity = $null
    $projectFirstReturnSpacing = $null
    if ($totalDensityArea -gt 0 -and $densityFirstReturnCount -gt 0) {
        $projectDensityRaw = [double]$densityFirstReturnCount / [double]$totalDensityArea
        if ($projectDensityRaw -gt 0) {
            $projectFirstReturnDensity = [math]::Round($projectDensityRaw, 6)
            $projectFirstReturnSpacing = [math]::Round([math]::Sqrt(1.0 / $projectDensityRaw), 6)
        }
    }

    $horizontalUnits = @(
        $recordsOut |
            Where-Object { $_.PSObject.Properties['HorizontalUnit'] -and -not [string]::IsNullOrWhiteSpace([string]$_.HorizontalUnit) } |
            ForEach-Object { ([string]$_.HorizontalUnit).Trim() } |
            Sort-Object -Unique
    )
    $horizontalUnitsFound = if ($horizontalUnits.Count -gt 0) { $horizontalUnits -join '; ' } else { 'map units' }
    $spacingUnits = if ($horizontalUnits.Count -eq 1) { [string]$horizontalUnits[0] } elseif ($horizontalUnits.Count -gt 1) { 'mixed horizontal units' } else { 'map units' }
    $densityUnits = if ($horizontalUnits.Count -eq 1) { 'points per {0}^2' -f [string]$horizontalUnits[0] } elseif ($horizontalUnits.Count -gt 1) { 'mixed horizontal units' } else { 'points per map unit^2' }

    $summaryProps = [ordered]@{}
    $summaryProps['Status'] = [string]$status
    $summaryProps['TotalTiles'] = [int]($recordsOut.Count)
    $summaryProps['TotalPointCount'] = [int64]$totalPointCount
    $summaryProps['TotalFirstReturnCount'] = [int64]$totalFirstReturnCount
    $summaryProps['DensityCalculationTileCount'] = [int]$densityTileCount
    $summaryProps['DensityCalculationArea'] = if ($totalDensityArea -gt 0) { [math]::Round($totalDensityArea, 6) } else { $null }
    $summaryProps['FirstReturnDensity'] = $projectFirstReturnDensity
    $summaryProps['FirstReturnSpacing'] = $projectFirstReturnSpacing
    $summaryProps['HorizontalUnitsFound'] = [string]$horizontalUnitsFound
    $summaryProps['FirstReturnDensityUnits'] = [string]$densityUnits
    $summaryProps['FirstReturnSpacingUnits'] = [string]$spacingUnits
    $summaryProps['LASVersionsFound'] = [string](Join-QAValues -Values @($recordsOut | ForEach-Object { $_.LASVersion }))
    $summaryProps['PointFormatsFound'] = [string](Join-QAValues -Values @($recordsOut | ForEach-Object { $_.PointDataFormat }))
    $summaryProps['ScaleFactorsFound'] = [string](Join-QAValues -Values @($recordsOut | ForEach-Object { $_.ScaleXYZ }))
    $summaryProps['GeneratingSoftwareFound'] = [string](Join-QAValues -Values @($recordsOut | ForEach-Object { $_.GeneratingSoftware }))
    $summaryProps['WKTPresentCount'] = [int](@($recordsOut | Where-Object { [bool]$_.WKTPresent }).Count)
    $summaryProps['WKTMissingCount'] = [int](@($recordsOut | Where-Object { -not [bool]$_.WKTPresent }).Count)
    $summaryProps['ProjectionInfoPresentCount'] = [int](@($recordsOut | Where-Object { [bool]$_.ProjectionInfoPresent }).Count)
    $summaryProps['ClassHistogramPresentCount'] = [int](@($recordsOut | Where-Object { [bool]$_.HasClassHistogram }).Count)
    $summaryProps['TotalClassHistogramPointCount'] = [int64]$totalClassHistogram
    $summaryProps['TotalClassHistogramDelta'] = ([int64]$totalPointCount - [int64]$totalClassHistogram)
    $summaryProps['TotalWithheldFlagCount'] = [int64]$totalWithheld
    $summaryProps['TotalSyntheticFlagCount'] = [int64]$totalSynthetic
    $summaryProps['TotalKeypointFlagCount'] = [int64]$totalKeypoint
    $summaryProps['TotalOverlapFlagCount'] = [int64]$totalOverlap
    $summaryProps['TotalKeywordHitCount'] = [int64]$totalKeywordHits
    $summaryProps['KeywordWarningHitCount'] = [int64]$totalKeywordWarnings
    $summaryProps['KeywordCriticalHitCount'] = [int64]$totalKeywordCritical
    $summaryProps['TilesWithKeywordHits'] = [int](@($recordsOut | Where-Object { $_.PSObject.Properties['KeywordHitCount'] -and $_.KeywordHitCount -gt 0 }).Count)
    $summaryProps['SrsCriticalCount'] = [int]$srsCriticalCount
    $summaryProps['SrsWarningCount'] = [int]$srsWarningCount
    $summaryProps['SrsPassCount'] = [int](@($recordsOut | Where-Object { $_.PSObject.Properties['SRSSeverity'] -and [string]$_.SRSSeverity -eq 'PASS' }).Count)
    $summaryProps['HorizontalEPSGFound'] = [string](Join-QAValues -Values @($recordsOut | Where-Object { $_.PSObject.Properties['HorizontalEPSG'] } | ForEach-Object { $_.HorizontalEPSG }))
    $summaryProps['VerticalEPSGFound'] = [string](Join-QAValues -Values @($recordsOut | Where-Object { $_.PSObject.Properties['VerticalEPSG'] } | ForEach-Object { $_.VerticalEPSG }))
    $summaryProps['CompoundCRSNamesFound'] = [string](Join-QAValues -Values @($recordsOut | Where-Object { $_.PSObject.Properties['CompoundCRSName'] } | ForEach-Object { $_.CompoundCRSName }))
    $summaryProps['HorizontalCRSNamesFound'] = [string](Join-QAValues -Values @($recordsOut | Where-Object { $_.PSObject.Properties['HorizontalCRSName'] } | ForEach-Object { $_.HorizontalCRSName }))
    $summaryProps['VerticalCRSNamesFound'] = [string](Join-QAValues -Values @($recordsOut | Where-Object { $_.PSObject.Properties['VerticalCRSName'] } | ForEach-Object { $_.VerticalCRSName }))
    $summaryProps['EpsgIoValidationEnabledTileCount'] = [int]$epsgIoEnabledCount
    $summaryProps['EpsgIoLookupErrorCount'] = [int]$epsgIoErrorCount
    $summaryProps['LengthAfterHeaderValuesFound'] = [string](Join-QAValues -Values @($recordsOut | ForEach-Object { $_.LengthAfterHeaderValues }))
    $summaryProps['GpsTimeMin'] = @($recordsOut | Where-Object { $_.PSObject.Properties['GpsTimeMin'] -and $null -ne $_.GpsTimeMin } | ForEach-Object { [double]$_.GpsTimeMin } | Measure-Object -Minimum).Minimum
    $summaryProps['GpsTimeMax'] = @($recordsOut | Where-Object { $_.PSObject.Properties['GpsTimeMax'] -and $null -ne $_.GpsTimeMax } | ForEach-Object { [double]$_.GpsTimeMax } | Measure-Object -Maximum).Maximum
    $summaryProps['CriticalIssueCount'] = [int]$criticalCount
    $summaryProps['WarningIssueCount'] = [int]$warningCount
    $summaryProps['ProjectMinX'] = $minX
    $summaryProps['ProjectMinY'] = $minY
    $summaryProps['ProjectMinZ'] = $minZ
    $summaryProps['ProjectMaxX'] = $maxX
    $summaryProps['ProjectMaxY'] = $maxY
    $summaryProps['ProjectMaxZ'] = $maxZ
    $summary = New-QASimpleObject -Properties $summaryProps

    $resultProps = [ordered]@{}
    $resultProps['Records'] = $recordsOut.ToArray()
    $resultProps['Summary'] = $summary
    $resultProps['Failures'] = $failures.ToArray()
    New-QASimpleObject -Properties $resultProps
}

Export-ModuleMember -Function Test-LiDARQaRules
