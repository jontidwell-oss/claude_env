Set-StrictMode -Version Latest

function Set-QAObjectProperty {
    param([Parameter(Mandatory=$true)]$Object,[Parameter(Mandatory=$true)][string]$Name,$Value)
    if ($Object.PSObject.Properties[$Name]) { $Object.$Name = $Value }
    else { $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function Get-QAMedian {
    param([double[]]$Values)
    $v = @($Values | Sort-Object)
    if ($v.Count -eq 0) { return $null }
    $mid = [int][math]::Floor($v.Count / 2)
    if (($v.Count % 2) -eq 1) { return [double]$v[$mid] }
    return ([double]$v[$mid - 1] + [double]$v[$mid]) / 2.0
}

function Get-QAStdDev {
    param([double[]]$Values)
    $v = @($Values)
    if ($v.Count -lt 2) { return 0.0 }
    $mean = ($v | Measure-Object -Average).Average
    $sumSq = 0.0
    foreach ($x in $v) { $sumSq += [math]::Pow(([double]$x - [double]$mean), 2) }
    return [math]::Sqrt($sumSq / [double]$v.Count)
}

function Add-QAIssue {
    param(
        [Parameter(Mandatory=$true)]$Record,
        [Parameter(Mandatory=$true)][ValidateSet('WARNING','CRITICAL')][string]$Severity,
        [Parameter(Mandatory=$true)][string]$Message
    )
    $current = if ($Record.PSObject.Properties['QAIssues']) { [string]$Record.QAIssues } else { '' }
    $newText = "${Severity}: $Message"
    if ([string]::IsNullOrWhiteSpace($current)) { $combined = $newText } else { $combined = "$current | $newText" }
    Set-QAObjectProperty -Object $Record -Name 'QAIssues' -Value $combined

    $currentSeverity = if ($Record.PSObject.Properties['QASeverity']) { [string]$Record.QASeverity } else { 'PASS' }
    if ($Severity -eq 'CRITICAL') { Set-QAObjectProperty -Object $Record -Name 'QASeverity' -Value 'CRITICAL' }
    elseif ($currentSeverity -ne 'CRITICAL') { Set-QAObjectProperty -Object $Record -Name 'QASeverity' -Value 'WARNING' }
}

function Get-ReturnBuckets {
    param([string]$PointsByReturn)
    $values = New-Object System.Collections.Generic.List[long]
    if ([string]::IsNullOrWhiteSpace($PointsByReturn)) { return @() }
    foreach ($part in @($PointsByReturn -split ';')) {
        $clean = ([string]$part -replace '[, ]','').Trim()
        $n = 0L
        if ([int64]::TryParse($clean, [ref]$n)) { $values.Add($n) | Out-Null }
    }
    return $values.ToArray()
}

function Get-ConsistencyStatus {
    param([object[]]$Values,[switch]$MissingIsWarning,[switch]$MixedIsCritical)
    $clean = @($Values | Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim() } | Sort-Object -Unique)
    if ($clean.Count -eq 0) { if ($MissingIsWarning) { return 'WARNING' } else { return 'N/A' } }
    if ($clean.Count -eq 1) { return 'PASS' }
    if ($MixedIsCritical) { return 'FAIL' }
    return 'WARNING'
}

function Invoke-AdvancedLiDARQa {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object[]]$Records,
        [Parameter(Mandatory=$true)]$Summary,
        [Parameter(Mandatory=$true)][hashtable]$Settings
    )

    $Records = @($Records)

    $horizontalUnits = @($Records | Where-Object { $_.PSObject.Properties['HorizontalUnit'] -and -not [string]::IsNullOrWhiteSpace([string]$_.HorizontalUnit) } | ForEach-Object { ([string]$_.HorizontalUnit).Trim() } | Sort-Object -Unique)
    $densityComparable = ($horizontalUnits.Count -le 1)
    $densityRecords = @($Records | Where-Object { $_.PSObject.Properties['FirstReturnDensity'] -and $null -ne $_.FirstReturnDensity -and [double]$_.FirstReturnDensity -gt 0 })
    # Force the conditional result itself to remain an array. PowerShell can
    # unwrap a single-item array returned by an if-expression, which causes
    # .Count to fail under StrictMode.
    $densityValues = @(
        if ($densityComparable) {
            foreach ($densityRecord in @($densityRecords)) {
                [double]$densityRecord.FirstReturnDensity
            }
        }
    )
    $densityMean = $null; $densityMedian = $null; $densityMin = $null; $densityMax = $null; $densityStdDev = $null
    if (@($densityValues).Count -gt 0) {
        $densityMean = [math]::Round([double](($densityValues | Measure-Object -Average).Average), 6)
        $densityMedian = [math]::Round([double](Get-QAMedian -Values $densityValues), 6)
        $densityMin = [math]::Round([double](($densityValues | Measure-Object -Minimum).Minimum), 6)
        $densityMax = [math]::Round([double](($densityValues | Measure-Object -Maximum).Maximum), 6)
        $densityStdDev = [math]::Round([double](Get-QAStdDev -Values $densityValues), 6)
    }

    $minimumDensity = $null
    if ($Settings.ContainsKey('MinimumFirstReturnDensity') -and $null -ne $Settings.MinimumFirstReturnDensity -and -not [string]::IsNullOrWhiteSpace([string]$Settings.MinimumFirstReturnDensity)) {
        $candidate = 0.0
        if ([double]::TryParse([string]$Settings.MinimumFirstReturnDensity, [ref]$candidate) -and $candidate -gt 0) { $minimumDensity = $candidate }
    }
    $densityComplianceEnabled = (($null -ne $minimumDensity) -and $densityComparable)
    $belowMinimumSeverity = 'CRITICAL'
    if ($Settings.ContainsKey('DensityBelowMinimumSeverity') -and [string]$Settings.DensityBelowMinimumSeverity -eq 'WARNING') { $belowMinimumSeverity = 'WARNING' }
    $missingDensitySeverity = 'WARNING'
    if ($Settings.ContainsKey('MissingDensitySeverity') -and [string]$Settings.MissingDensitySeverity -eq 'CRITICAL') { $missingDensitySeverity = 'CRITICAL' }

    $outlierEnabled = $true
    if ($Settings.ContainsKey('EnableDensityOutlierDetection')) { $outlierEnabled = [bool]$Settings.EnableDensityOutlierDetection }
    $outlierMinTiles = 5
    if ($Settings.ContainsKey('DensityOutlierMinimumTiles')) { $outlierMinTiles = [math]::Max(3,[int]$Settings.DensityOutlierMinimumTiles) }
    $lowFactor = 0.75; $highFactor = 1.50
    if ($Settings.ContainsKey('DensityOutlierLowFactor')) { $lowFactor = [double]$Settings.DensityOutlierLowFactor }
    if ($Settings.ContainsKey('DensityOutlierHighFactor')) { $highFactor = [double]$Settings.DensityOutlierHighFactor }
    $lowOutlierThreshold = $null; $highOutlierThreshold = $null
    if ($outlierEnabled -and @($densityValues).Count -ge $outlierMinTiles -and $null -ne $densityMedian -and $densityMedian -gt 0) {
        $lowOutlierThreshold = [math]::Round($densityMedian * $lowFactor, 6)
        $highOutlierThreshold = [math]::Round($densityMedian * $highFactor, 6)
    }

    $belowCount = 0; $missingCount = 0; $lowOutlierCount = 0; $highOutlierCount = 0
    foreach ($record in @($Records)) {
        $defaultComplianceStatus = if (-not $densityComparable) { 'NOT_EVALUATED_MIXED_UNITS' } elseif ($densityComplianceEnabled) { 'PASS' } elseif ($null -ne $minimumDensity) { 'NOT_EVALUATED' } else { 'NOT_CONFIGURED' }
        Set-QAObjectProperty -Object $record -Name 'DensityComplianceStatus' -Value $defaultComplianceStatus
        Set-QAObjectProperty -Object $record -Name 'DensityOutlierStatus' -Value ($(if ($densityComparable) { 'NOT_EVALUATED' } else { 'NOT_EVALUATED_MIXED_UNITS' }))
        Set-QAObjectProperty -Object $record -Name 'DensityDeviationFromMedianPct' -Value $null

        if ($densityComplianceEnabled) {
            if (-not $record.PSObject.Properties['FirstReturnDensity'] -or $null -eq $record.FirstReturnDensity -or [double]$record.FirstReturnDensity -le 0) {
                $missingCount++
                Set-QAObjectProperty -Object $record -Name 'DensityComplianceStatus' -Value 'MISSING'
                Add-QAIssue -Record $record -Severity $missingDensitySeverity -Message 'First-return density could not be calculated for this tile.'
            }
            elseif ([double]$record.FirstReturnDensity -lt $minimumDensity) {
                $belowCount++
                Set-QAObjectProperty -Object $record -Name 'DensityComplianceStatus' -Value 'BELOW_MINIMUM'
                Add-QAIssue -Record $record -Severity $belowMinimumSeverity -Message ('First-return density {0:N3} is below required minimum {1:N3}.' -f [double]$record.FirstReturnDensity, [double]$minimumDensity)
            }
        }

        if ($null -ne $lowOutlierThreshold -and $record.PSObject.Properties['FirstReturnDensity'] -and $null -ne $record.FirstReturnDensity -and [double]$record.FirstReturnDensity -gt 0) {
            $d = [double]$record.FirstReturnDensity
            $devPct = if ($densityMedian -gt 0) { [math]::Round((100.0 * ($d - $densityMedian) / $densityMedian), 3) } else { $null }
            Set-QAObjectProperty -Object $record -Name 'DensityDeviationFromMedianPct' -Value $devPct
            if ($d -lt $lowOutlierThreshold) {
                $lowOutlierCount++
                Set-QAObjectProperty -Object $record -Name 'DensityOutlierStatus' -Value 'LOW_OUTLIER'
                Add-QAIssue -Record $record -Severity 'WARNING' -Message ('First-return density {0:N3} is a low outlier versus project median {1:N3}.' -f $d, $densityMedian)
            }
            elseif ($d -gt $highOutlierThreshold) {
                $highOutlierCount++
                Set-QAObjectProperty -Object $record -Name 'DensityOutlierStatus' -Value 'HIGH_OUTLIER'
                Add-QAIssue -Record $record -Severity 'WARNING' -Message ('First-return density {0:N3} is a high outlier versus project median {1:N3}.' -f $d, $densityMedian)
            }
            else { Set-QAObjectProperty -Object $record -Name 'DensityOutlierStatus' -Value 'PASS' }
        }
    }

    # Project return distribution from LAS return-number buckets.
    $returnTotals = @(0L,0L,0L,0L,0L,0L,0L,0L,0L,0L,0L,0L,0L,0L,0L)
    foreach ($record in @($Records)) {
        $buckets = @(Get-ReturnBuckets -PointsByReturn ([string]$record.PointsByReturn))
        for ($i=0; $i -lt $buckets.Count -and $i -lt $returnTotals.Count; $i++) { $returnTotals[$i] += [int64]$buckets[$i] }
    }
    $returnTotal = [int64](($returnTotals | Measure-Object -Sum).Sum)
    $return5Plus = 0L
    for ($i=4; $i -lt $returnTotals.Count; $i++) { $return5Plus += [int64]$returnTotals[$i] }

    # Consistency matrix.
    $lasConsistency = Get-ConsistencyStatus -Values @($Records | ForEach-Object { $_.LASVersion }) -MissingIsWarning
    $formatConsistency = Get-ConsistencyStatus -Values @($Records | ForEach-Object { $_.PointDataFormat }) -MissingIsWarning
    $scaleConsistency = Get-ConsistencyStatus -Values @($Records | ForEach-Object { $_.ScaleXYZ }) -MissingIsWarning
    $softwareConsistency = Get-ConsistencyStatus -Values @($Records | ForEach-Object { $_.GeneratingSoftware }) -MissingIsWarning
    $systemIdentifierConsistency = Get-ConsistencyStatus -Values @($Records | ForEach-Object { $_.SystemIdentifier }) -MissingIsWarning
    $vlrCountConsistency = Get-ConsistencyStatus -Values @($Records | ForEach-Object { $_.VLRCount }) -MissingIsWarning
    $globalEncodingConsistency = Get-ConsistencyStatus -Values @($Records | Where-Object { $_.PSObject.Properties['GlobalEncoding'] } | ForEach-Object { $_.GlobalEncoding }) -MissingIsWarning
    $unitConsistency = Get-ConsistencyStatus -Values @($Records | Where-Object { $_.PSObject.Properties['HorizontalUnit'] } | ForEach-Object { $_.HorizontalUnit }) -MissingIsWarning -MixedIsCritical
    $hEpsgConsistency = Get-ConsistencyStatus -Values @($Records | Where-Object { $_.PSObject.Properties['HorizontalEPSG'] } | ForEach-Object { $_.HorizontalEPSG }) -MissingIsWarning -MixedIsCritical
    $vEpsgConsistency = Get-ConsistencyStatus -Values @($Records | Where-Object { $_.PSObject.Properties['VerticalEPSG'] } | ForEach-Object { $_.VerticalEPSG }) -MissingIsWarning -MixedIsCritical
    $wktConsistency = if (@($Records | Where-Object { -not [bool]$_.WKTPresent }).Count -eq 0) { 'PASS' } else { 'FAIL' }

    if (-not $densityComparable) {
        Set-QAObjectProperty -Object $Summary -Name 'FirstReturnDensity' -Value $null
        Set-QAObjectProperty -Object $Summary -Name 'FirstReturnSpacing' -Value $null
    }
    Set-QAObjectProperty -Object $Summary -Name 'DensityComparabilityStatus' -Value ($(if ($densityComparable) { 'PASS' } else { 'FAIL_MIXED_HORIZONTAL_UNITS' }))
    Set-QAObjectProperty -Object $Summary -Name 'DensityMinimum' -Value $densityMin
    Set-QAObjectProperty -Object $Summary -Name 'DensityMaximum' -Value $densityMax
    Set-QAObjectProperty -Object $Summary -Name 'DensityMean' -Value $densityMean
    Set-QAObjectProperty -Object $Summary -Name 'DensityMedian' -Value $densityMedian
    Set-QAObjectProperty -Object $Summary -Name 'DensityStdDev' -Value $densityStdDev
    Set-QAObjectProperty -Object $Summary -Name 'DensityComplianceEnabled' -Value $densityComplianceEnabled
    Set-QAObjectProperty -Object $Summary -Name 'MinimumFirstReturnDensityRequired' -Value $minimumDensity
    Set-QAObjectProperty -Object $Summary -Name 'DensityBelowMinimumTileCount' -Value $belowCount
    Set-QAObjectProperty -Object $Summary -Name 'DensityMissingTileCount' -Value $missingCount
    Set-QAObjectProperty -Object $Summary -Name 'DensityOutlierDetectionEnabled' -Value $outlierEnabled
    Set-QAObjectProperty -Object $Summary -Name 'DensityLowOutlierThreshold' -Value $lowOutlierThreshold
    Set-QAObjectProperty -Object $Summary -Name 'DensityHighOutlierThreshold' -Value $highOutlierThreshold
    Set-QAObjectProperty -Object $Summary -Name 'DensityLowOutlierTileCount' -Value $lowOutlierCount
    Set-QAObjectProperty -Object $Summary -Name 'DensityHighOutlierTileCount' -Value $highOutlierCount

    # Optional Voronoi summary. The detailed local statistics are calculated
    # by Voronoi.psm1 and attached to each tile record.
    $voronoiEnabled = ($Settings.ContainsKey('EnableVoronoiDensity') -and [bool]$Settings.EnableVoronoiDensity)
    if ($voronoiEnabled) {
        $vorRows = @($Records | Where-Object { $_.PSObject.Properties['VoronoiStatus'] -and [string]$_.VoronoiStatus -eq 'PASS' })
        $vorFailed = @($Records | Where-Object { $_.PSObject.Properties['VoronoiStatus'] -and [string]$_.VoronoiStatus -eq 'FAIL' }).Count
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiEnabled' -Value $true
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiStatus' -Value ($(if ($vorRows.Count -eq $Records.Count -and $Records.Count -gt 0) { 'PASS' } elseif ($vorRows.Count -gt 0) { 'PARTIAL' } else { 'FAIL' }))
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiSuccessfulTileCount' -Value $vorRows.Count
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiFailedTileCount' -Value $vorFailed
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiLocalDensityMedianMean' -Value ($(if ($vorRows.Count -gt 0) { [math]::Round([double](($vorRows | ForEach-Object { [double]$_.VoronoiLocalDensityMedian } | Measure-Object -Average).Average),6) } else { $null }))
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiSpacingMedianMean' -Value ($(if ($vorRows.Count -gt 0) { [math]::Round([double](($vorRows | ForEach-Object { [double]$_.VoronoiSpacingMedian } | Measure-Object -Average).Average),6) } else { $null }))
        if ($vorFailed -gt 0) {
            foreach ($r in @($Records | Where-Object { $_.PSObject.Properties['VoronoiStatus'] -and [string]$_.VoronoiStatus -eq 'FAIL' })) {
                Add-QAIssue -Record $r -Severity 'WARNING' -Message ('Voronoi analysis failed: {0}' -f [string]$r.VoronoiMessage)
            }
        }
    }
    else {
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiEnabled' -Value $false
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiStatus' -Value 'DISABLED'
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiSuccessfulTileCount' -Value 0
        Set-QAObjectProperty -Object $Summary -Name 'VoronoiFailedTileCount' -Value 0
    }

    Set-QAObjectProperty -Object $Summary -Name 'Return1Count' -Value ([int64]$returnTotals[0])
    Set-QAObjectProperty -Object $Summary -Name 'Return2Count' -Value ([int64]$returnTotals[1])
    Set-QAObjectProperty -Object $Summary -Name 'Return3Count' -Value ([int64]$returnTotals[2])
    Set-QAObjectProperty -Object $Summary -Name 'Return4Count' -Value ([int64]$returnTotals[3])
    Set-QAObjectProperty -Object $Summary -Name 'Return5PlusCount' -Value ([int64]$return5Plus)
    Set-QAObjectProperty -Object $Summary -Name 'ReturnDistributionTotal' -Value $returnTotal
    foreach ($n in 1..4) {
        $count = [int64]$returnTotals[$n-1]
        $pct = if ($returnTotal -gt 0) { [math]::Round(100.0 * $count / $returnTotal, 3) } else { 0.0 }
        Set-QAObjectProperty -Object $Summary -Name ("Return{0}Percent" -f $n) -Value $pct
    }
    $r5Pct = if ($returnTotal -gt 0) { [math]::Round(100.0 * $return5Plus / $returnTotal, 3) } else { 0.0 }
    Set-QAObjectProperty -Object $Summary -Name 'Return5PlusPercent' -Value $r5Pct

    Set-QAObjectProperty -Object $Summary -Name 'LASVersionConsistency' -Value $lasConsistency
    Set-QAObjectProperty -Object $Summary -Name 'PointFormatConsistency' -Value $formatConsistency
    Set-QAObjectProperty -Object $Summary -Name 'ScaleFactorConsistency' -Value $scaleConsistency
    Set-QAObjectProperty -Object $Summary -Name 'GeneratingSoftwareConsistency' -Value $softwareConsistency
    Set-QAObjectProperty -Object $Summary -Name 'SystemIdentifierConsistency' -Value $systemIdentifierConsistency
    Set-QAObjectProperty -Object $Summary -Name 'VLRCountConsistency' -Value $vlrCountConsistency
    Set-QAObjectProperty -Object $Summary -Name 'GlobalEncodingConsistency' -Value $globalEncodingConsistency
    Set-QAObjectProperty -Object $Summary -Name 'SystemIdentifiersFound' -Value ([string](($Records | ForEach-Object { $_.SystemIdentifier } | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Sort-Object -Unique) -join '; '))
    Set-QAObjectProperty -Object $Summary -Name 'VLRCountsFound' -Value ([string](($Records | ForEach-Object { $_.VLRCount } | Where-Object { $null -ne $_ } | Sort-Object -Unique) -join '; '))
    Set-QAObjectProperty -Object $Summary -Name 'GlobalEncodingsFound' -Value ([string](($Records | Where-Object { $_.PSObject.Properties['GlobalEncoding'] } | ForEach-Object { $_.GlobalEncoding } | Where-Object { $null -ne $_ } | Sort-Object -Unique) -join '; '))
    Set-QAObjectProperty -Object $Summary -Name 'HorizontalUnitConsistency' -Value $unitConsistency
    Set-QAObjectProperty -Object $Summary -Name 'HorizontalEPSGConsistency' -Value $hEpsgConsistency
    Set-QAObjectProperty -Object $Summary -Name 'VerticalEPSGConsistency' -Value $vEpsgConsistency
    Set-QAObjectProperty -Object $Summary -Name 'WKTConsistency' -Value $wktConsistency

    $consistencyStatuses = @($lasConsistency,$formatConsistency,$scaleConsistency,$softwareConsistency,$systemIdentifierConsistency,$vlrCountConsistency,$globalEncodingConsistency,$unitConsistency,$hEpsgConsistency,$vEpsgConsistency,$wktConsistency)
    $projectConsistencyCriticalChecks = @($consistencyStatuses | Where-Object { $_ -eq 'FAIL' }).Count
    $projectConsistencyWarningChecks = @($consistencyStatuses | Where-Object { $_ -eq 'WARNING' }).Count
    $projectConsistencyStatus = 'PASS'
    if ($projectConsistencyCriticalChecks -gt 0) { $projectConsistencyStatus = 'FAIL' }
    elseif ($projectConsistencyWarningChecks -gt 0) { $projectConsistencyStatus = 'PASS_WITH_WARNINGS' }
    Set-QAObjectProperty -Object $Summary -Name 'ProjectConsistencyStatus' -Value $projectConsistencyStatus
    Set-QAObjectProperty -Object $Summary -Name 'ProjectConsistencyCriticalCheckCount' -Value $projectConsistencyCriticalChecks
    Set-QAObjectProperty -Object $Summary -Name 'ProjectConsistencyWarningCheckCount' -Value $projectConsistencyWarningChecks

    $criticalCount = @($Records | Where-Object { [string]$_.QASeverity -eq 'CRITICAL' }).Count
    $warningCount = @($Records | Where-Object { [string]$_.QASeverity -eq 'WARNING' }).Count
    $passCount = @($Records | Where-Object { [string]$_.QASeverity -eq 'PASS' }).Count
    $status = 'PASS'
    if ($criticalCount -gt 0 -or $projectConsistencyCriticalChecks -gt 0) { $status = 'FAIL' }
    elseif ($warningCount -gt 0 -or $projectConsistencyWarningChecks -gt 0) { $status = 'PASS_WITH_WARNINGS' }
    Set-QAObjectProperty -Object $Summary -Name 'Status' -Value $status
    Set-QAObjectProperty -Object $Summary -Name 'CriticalIssueCount' -Value $criticalCount
    Set-QAObjectProperty -Object $Summary -Name 'WarningIssueCount' -Value $warningCount
    Set-QAObjectProperty -Object $Summary -Name 'PassedTileCount' -Value $passCount
    Set-QAObjectProperty -Object $Summary -Name 'PassRatePercent' -Value ($(if (@($Records).Count -gt 0) { [math]::Round(100.0 * $passCount / $Records.Count, 2) } else { 0.0 }))

    $failures = New-Object System.Collections.Generic.List[object]
    foreach ($r in @($Records | Where-Object { [string]$_.QASeverity -ne 'PASS' })) {
        $failures.Add([pscustomobject]@{
            FileName=$r.FileName; SourceFile=$r.SourceFile; Severity=$r.QASeverity; Issues=$r.QAIssues; PointCount=$r.PointCount
            LASVersion=$r.LASVersion; PointDataFormat=$r.PointDataFormat; ScaleXYZ=$r.ScaleXYZ; WKTPresent=$r.WKTPresent
            FirstReturnCount=$r.FirstReturnCount; TileArea=$r.TileArea; FirstReturnDensity=$r.FirstReturnDensity; FirstReturnSpacing=$r.FirstReturnSpacing
            DensityComplianceStatus=$r.DensityComplianceStatus; DensityOutlierStatus=$r.DensityOutlierStatus; DensityDeviationFromMedianPct=$r.DensityDeviationFromMedianPct
            HorizontalUnit=$(if ($r.PSObject.Properties['HorizontalUnit']) { $r.HorizontalUnit } else { $null })
            HorizontalEPSG=$(if ($r.PSObject.Properties['HorizontalEPSG']) { $r.HorizontalEPSG } else { $null })
            VerticalEPSG=$(if ($r.PSObject.Properties['VerticalEPSG']) { $r.VerticalEPSG } else { $null })
            ReportPath=$r.ReportPath
        }) | Out-Null
    }

    return [pscustomobject]@{ Records=@($Records); Summary=$Summary; Failures=$failures.ToArray() }
}

Export-ModuleMember -Function Invoke-AdvancedLiDARQa
