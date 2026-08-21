function ConvertFrom-QAReportJsonArray {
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

function ConvertTo-QAHtmlText {
    [CmdletBinding()]
    param($Value)

    if ($null -eq $Value) { return '' }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function Format-QAReportNumber {
    [CmdletBinding()]
    param($Value)

    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return '' }
    $n = 0.0
    if ([double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) {
        if ([math]::Abs($n - [math]::Round($n)) -lt 0.000001) {
            return ('{0:N0}' -f [int64][math]::Round($n))
        }
        return ('{0:N3}' -f $n)
    }
    return [string]$Value
}

function Format-QAReportPercent {
    [CmdletBinding()]
    param(
        [double]$Part,
        [double]$Whole
    )

    if ($Whole -le 0) { return '' }
    return ('{0:N3}%' -f (100.0 * $Part / $Whole))
}

function Get-QAStatusCssClass {
    [CmdletBinding()]
    param([string]$Status)

    switch ([string]$Status) {
        'FAIL'               { return 'status-fail' }
        'PASS_WITH_WARNINGS' { return 'status-warn' }
        default              { return 'status-pass' }
    }
}

function Add-QAHtmlLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][System.Text.StringBuilder]$Builder,
        [Parameter(Mandatory=$true)][string]$Line
    )

    [void]$Builder.AppendLine($Line)
}

function New-QAHtmlMetricCard {
    [CmdletBinding()]
    param(
        [string]$Label,
        [string]$Value,
        [string]$SubText = '',
        [string]$CssClass = ''
    )

    $labelHtml = ConvertTo-QAHtmlText $Label
    $valueHtml = ConvertTo-QAHtmlText $Value
    $subHtml = ConvertTo-QAHtmlText $SubText
    return ('<div class="metric {0}"><div class="metric-label">{1}</div><div class="metric-value">{2}</div><div class="metric-sub">{3}</div></div>' -f $CssClass, $labelHtml, $valueHtml, $subHtml)
}

function Get-QAClassSummaryRows {
    [CmdletBinding()]
    param([object[]]$Records)

    $classes = @{}
    foreach ($record in @($Records)) {
        $items = @(ConvertFrom-QAReportJsonArray -Json ([string]$record.ClassificationCountsJson))
        foreach ($item in @($items)) {
            if ($null -eq $item.ClassCode) { continue }
            $key = [string]$item.ClassCode
            if (-not $classes.ContainsKey($key)) {
                $classes[$key] = [ordered]@{
                    ClassCode = [int]$item.ClassCode
                    ClassName = [string]$item.ClassName
                    PointCount = 0L
                    TileCount = 0
                }
            }
            $classes[$key]['PointCount'] = [int64]$classes[$key]['PointCount'] + [int64]$item.Count
            $classes[$key]['TileCount'] = [int]$classes[$key]['TileCount'] + 1
            if ([string]::IsNullOrWhiteSpace([string]$classes[$key]['ClassName']) -and -not [string]::IsNullOrWhiteSpace([string]$item.ClassName)) {
                $classes[$key]['ClassName'] = [string]$item.ClassName
            }
        }
    }

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($key in $classes.Keys) {
        $rows.Add([pscustomobject]$classes[$key]) | Out-Null
    }
    return @($rows.ToArray() | Sort-Object ClassCode)
}

function Get-QAFlagSummaryRows {
    [CmdletBinding()]
    param([object[]]$Records)

    $flags = @{}
    foreach ($record in @($Records)) {
        $items = @(ConvertFrom-QAReportJsonArray -Json ([string]$record.FlagCountsJson))
        foreach ($item in @($items | Where-Object { $_.Scope -eq 'Total' })) {
            $key = [string]$item.FlagType
            if ([string]::IsNullOrWhiteSpace($key)) { continue }
            if (-not $flags.ContainsKey($key)) {
                $flags[$key] = [ordered]@{
                    FlagType = $key
                    FlaggedCount = 0L
                    TileCount = 0
                }
            }
            $flags[$key]['FlaggedCount'] = [int64]$flags[$key]['FlaggedCount'] + [int64]$item.Count
            $flags[$key]['TileCount'] = [int]$flags[$key]['TileCount'] + 1
        }
    }

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($key in $flags.Keys) {
        $rows.Add([pscustomobject]$flags[$key]) | Out-Null
    }
    return @($rows.ToArray() | Sort-Object FlagType)
}

function Get-QAKeywordSummaryRows {
    [CmdletBinding()]
    param([object[]]$Records)

    $keywords = @{}
    foreach ($record in @($Records)) {
        $items = @(ConvertFrom-QAReportJsonArray -Json ([string]$record.KeywordHitsJson))
        foreach ($item in @($items)) {
            $key = ('{0}|{1}' -f [string]$item.Category, [string]$item.Severity)
            if (-not $keywords.ContainsKey($key)) {
                $keywords[$key] = [ordered]@{
                    Category = [string]$item.Category
                    Severity = [string]$item.Severity
                    HitCount = 0
                }
            }
            $keywords[$key]['HitCount'] = [int]$keywords[$key]['HitCount'] + 1
        }
    }

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($key in $keywords.Keys) {
        $rows.Add([pscustomobject]$keywords[$key]) | Out-Null
    }
    return @($rows.ToArray() | Sort-Object Severity, Category)
}

function Write-LiDARQaTextReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]$Summary,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Failures,
        [Parameter(Mandatory=$true)][string]$OutputPath,
        [string]$InputFolder,
        [datetime]$StartTime = (Get-Date),
        [datetime]$EndTime = (Get-Date)
    )

    $duration = New-TimeSpan -Start $StartTime -End $EndTime
    $sb = New-Object System.Text.StringBuilder

    [void]$sb.AppendLine('========================================')
    [void]$sb.AppendLine('LiDAR QA PROJECT SUMMARY')
    [void]$sb.AppendLine('========================================')
    [void]$sb.AppendLine(('Generated: {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    if (-not [string]::IsNullOrWhiteSpace($InputFolder)) {
        [void]$sb.AppendLine(('Input folder: {0}' -f $InputFolder))
    }
    [void]$sb.AppendLine(('Runtime: {0:hh\:mm\:ss}' -f $duration))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('Status: {0}' -f $Summary.Status))
    [void]$sb.AppendLine(('Tiles processed: {0}' -f $Summary.TotalTiles))
    [void]$sb.AppendLine(('Total points: {0:N0}' -f [int64]$Summary.TotalPointCount))
    if ($Summary.PSObject.Properties['TotalFirstReturnCount']) {
        [void]$sb.AppendLine(('Total first returns: {0:N0}' -f [int64]$Summary.TotalFirstReturnCount))
        if ($null -ne $Summary.FirstReturnDensity) {
            [void]$sb.AppendLine(('First-return density: {0:N3} {1}' -f [double]$Summary.FirstReturnDensity, [string]$Summary.FirstReturnDensityUnits))
            [void]$sb.AppendLine(('First-return spacing: {0:N3} {1}' -f [double]$Summary.FirstReturnSpacing, [string]$Summary.FirstReturnSpacingUnits))
            [void]$sb.AppendLine(('Density calculation coverage: {0} tile(s), {1:N3} square map units' -f $Summary.DensityCalculationTileCount, [double]$Summary.DensityCalculationArea))
            if ($Summary.PSObject.Properties['DensityMedian']) {
                [void]$sb.AppendLine(('Density min / median / mean / max: {0:N3} / {1:N3} / {2:N3} / {3:N3}' -f [double]$Summary.DensityMinimum, [double]$Summary.DensityMedian, [double]$Summary.DensityMean, [double]$Summary.DensityMaximum))
                [void]$sb.AppendLine(('Density standard deviation: {0:N3}' -f [double]$Summary.DensityStdDev))
                if ([bool]$Summary.DensityComplianceEnabled) { [void]$sb.AppendLine(('Required minimum density: {0:N3}; tiles below minimum: {1}' -f [double]$Summary.MinimumFirstReturnDensityRequired, $Summary.DensityBelowMinimumTileCount)) }
                [void]$sb.AppendLine(('Density outliers low / high: {0} / {1}' -f $Summary.DensityLowOutlierTileCount, $Summary.DensityHighOutlierTileCount))
            }
        }
    }
    if ($Summary.PSObject.Properties['VoronoiEnabled'] -and [bool]$Summary.VoronoiEnabled) {
        [void]$sb.AppendLine(('Voronoi first-return analysis: {0}; successful tiles: {1}; failed tiles: {2}' -f $Summary.VoronoiStatus, $Summary.VoronoiSuccessfulTileCount, $Summary.VoronoiFailedTileCount))
        if ($Summary.PSObject.Properties['VoronoiLocalDensityMedianMean'] -and $null -ne $Summary.VoronoiLocalDensityMedianMean) {
            [void]$sb.AppendLine(('Voronoi median local density (mean of tile medians): {0}' -f [double]$Summary.VoronoiLocalDensityMedianMean))
            [void]$sb.AppendLine(('Voronoi median local spacing (mean of tile medians): {0}' -f [double]$Summary.VoronoiSpacingMedianMean))
        }
    }
    [void]$sb.AppendLine(('LAS versions: {0}' -f $Summary.LASVersionsFound))
    [void]$sb.AppendLine(('Point formats: {0}' -f $Summary.PointFormatsFound))
    [void]$sb.AppendLine(('Scale factors: {0}' -f $Summary.ScaleFactorsFound))
    [void]$sb.AppendLine(('Generating software: {0}' -f $Summary.GeneratingSoftwareFound))
    [void]$sb.AppendLine(('WKT present: {0} of {1}' -f $Summary.WKTPresentCount, $Summary.TotalTiles))
    [void]$sb.AppendLine(('Critical issues: {0}' -f $Summary.CriticalIssueCount))
    [void]$sb.AppendLine(('Warnings: {0}' -f $Summary.WarningIssueCount))
    if ($Summary.PSObject.Properties['PassedTileCount']) { [void]$sb.AppendLine(('Passed tiles: {0}; pass rate: {1:N2}%' -f $Summary.PassedTileCount, [double]$Summary.PassRatePercent)) }
    [void]$sb.AppendLine('')
    if ($Summary.PSObject.Properties['ReturnDistributionTotal']) {
        [void]$sb.AppendLine('Return distribution:')
        [void]$sb.AppendLine(('  Return 1: {0:N0} ({1:N3}%)' -f [int64]$Summary.Return1Count, [double]$Summary.Return1Percent))
        [void]$sb.AppendLine(('  Return 2: {0:N0} ({1:N3}%)' -f [int64]$Summary.Return2Count, [double]$Summary.Return2Percent))
        [void]$sb.AppendLine(('  Return 3: {0:N0} ({1:N3}%)' -f [int64]$Summary.Return3Count, [double]$Summary.Return3Percent))
        [void]$sb.AppendLine(('  Return 4: {0:N0} ({1:N3}%)' -f [int64]$Summary.Return4Count, [double]$Summary.Return4Percent))
        [void]$sb.AppendLine(('  Return 5+: {0:N0} ({1:N3}%)' -f [int64]$Summary.Return5PlusCount, [double]$Summary.Return5PlusPercent))
        [void]$sb.AppendLine('')
    }
    if ($Summary.PSObject.Properties['LASVersionConsistency']) {
        [void]$sb.AppendLine('Project consistency dashboard:')
        [void]$sb.AppendLine(('  LAS version: {0}' -f $Summary.LASVersionConsistency))
        [void]$sb.AppendLine(('  Point format: {0}' -f $Summary.PointFormatConsistency))
        [void]$sb.AppendLine(('  Scale factors: {0}' -f $Summary.ScaleFactorConsistency))
        [void]$sb.AppendLine(('  Generating software: {0}' -f $Summary.GeneratingSoftwareConsistency))
        [void]$sb.AppendLine(('  System identifier: {0}' -f $Summary.SystemIdentifierConsistency))
        [void]$sb.AppendLine(('  VLR count: {0}' -f $Summary.VLRCountConsistency))
        [void]$sb.AppendLine(('  Global encoding: {0}' -f $Summary.GlobalEncodingConsistency))
        [void]$sb.AppendLine(('  Horizontal units: {0}' -f $Summary.HorizontalUnitConsistency))
        [void]$sb.AppendLine(('  Horizontal EPSG: {0}' -f $Summary.HorizontalEPSGConsistency))
        [void]$sb.AppendLine(('  Vertical EPSG: {0}' -f $Summary.VerticalEPSGConsistency))
        [void]$sb.AppendLine(('  WKT presence: {0}' -f $Summary.WKTConsistency))
        [void]$sb.AppendLine('')
    }
    [void]$sb.AppendLine('Classification / flag QA:')
    [void]$sb.AppendLine(('  Classification histograms parsed: {0} of {1}' -f $Summary.ClassHistogramPresentCount, $Summary.TotalTiles))
    [void]$sb.AppendLine(('  Classification point total: {0:N0}' -f [int64]$Summary.TotalClassHistogramPointCount))
    [void]$sb.AppendLine(('  Classification delta vs point count: {0:N0}' -f [int64]$Summary.TotalClassHistogramDelta))
    [void]$sb.AppendLine(('  Withheld flagged points: {0:N0}' -f [int64]$Summary.TotalWithheldFlagCount))
    [void]$sb.AppendLine(('  Synthetic flagged points: {0:N0}' -f [int64]$Summary.TotalSyntheticFlagCount))
    [void]$sb.AppendLine(('  Keypoint flagged points: {0:N0}' -f [int64]$Summary.TotalKeypointFlagCount))
    [void]$sb.AppendLine(('  Overlap flagged points: {0:N0}' -f [int64]$Summary.TotalOverlapFlagCount))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Keyword / legacy QA:')
    if ($Summary.PSObject.Properties['TotalKeywordHitCount']) {
        [void]$sb.AppendLine(('  Keyword hits: {0:N0}' -f [int64]$Summary.TotalKeywordHitCount))
        [void]$sb.AppendLine(('  Keyword warning hits: {0:N0}' -f [int64]$Summary.KeywordWarningHitCount))
        [void]$sb.AppendLine(('  Keyword critical hits: {0:N0}' -f [int64]$Summary.KeywordCriticalHitCount))
        [void]$sb.AppendLine(('  Tiles with keyword hits: {0}' -f $Summary.TilesWithKeywordHits))
    }
    if ($Summary.PSObject.Properties['LengthAfterHeaderValuesFound']) {
        [void]$sb.AppendLine(('  Length after header values found: {0}' -f $Summary.LengthAfterHeaderValuesFound))
    }
    if ($Summary.PSObject.Properties['GpsTimeMin']) {
        [void]$sb.AppendLine(('  GPS time range: {0} to {1}' -f $Summary.GpsTimeMin, $Summary.GpsTimeMax))
    }
    [void]$sb.AppendLine('')
    if ($Summary.PSObject.Properties['HorizontalEPSGFound']) {
        [void]$sb.AppendLine('Spatial reference / EPSG QA:')
        [void]$sb.AppendLine(('  Horizontal EPSG found: {0}' -f $Summary.HorizontalEPSGFound))
        [void]$sb.AppendLine(('  Vertical EPSG found: {0}' -f $Summary.VerticalEPSGFound))
        [void]$sb.AppendLine(('  Compound CRS names: {0}' -f $Summary.CompoundCRSNamesFound))
        [void]$sb.AppendLine(('  Horizontal CRS names: {0}' -f $Summary.HorizontalCRSNamesFound))
        [void]$sb.AppendLine(('  Vertical CRS names: {0}' -f $Summary.VerticalCRSNamesFound))
        [void]$sb.AppendLine(('  SRS pass/warning/critical: {0}/{1}/{2}' -f $Summary.SrsPassCount, $Summary.SrsWarningCount, $Summary.SrsCriticalCount))
        [void]$sb.AppendLine(('  EPSG.io validation checked tiles: {0}' -f $Summary.EpsgIoValidationEnabledTileCount))
        [void]$sb.AppendLine(('  EPSG.io lookup errors: {0}' -f $Summary.EpsgIoLookupErrorCount))
        [void]$sb.AppendLine('')
    }
    [void]$sb.AppendLine('Project extents:')
    [void]$sb.AppendLine(('  Min XYZ: {0}, {1}, {2}' -f $Summary.ProjectMinX, $Summary.ProjectMinY, $Summary.ProjectMinZ))
    [void]$sb.AppendLine(('  Max XYZ: {0}, {1}, {2}' -f $Summary.ProjectMaxX, $Summary.ProjectMaxY, $Summary.ProjectMaxZ))
    [void]$sb.AppendLine('')

    if (@($Failures).Count -gt 0) {
        [void]$sb.AppendLine('Failures / warnings:')
        [void]$sb.AppendLine('----------------------------------------')
        foreach ($failure in @($Failures | Select-Object -First 50)) {
            [void]$sb.AppendLine(('File: {0}' -f $failure.FileName))
            [void]$sb.AppendLine(('Severity: {0}' -f $failure.Severity))
            [void]$sb.AppendLine(('Issues: {0}' -f $failure.Issues))
            [void]$sb.AppendLine('')
        }

        if (@($Failures).Count -gt 50) {
            [void]$sb.AppendLine(('Only first 50 failures/warnings shown here. See QA_Failures.csv for all {0} rows.' -f @($Failures).Count))
        }
    }
    else {
        [void]$sb.AppendLine('No failures or warnings found.')
    }

    [void]$sb.AppendLine('========================================')

    $folder = Split-Path -Parent $OutputPath
    New-Item -Path $folder -ItemType Directory -Force | Out-Null
    Set-Content -LiteralPath $OutputPath -Value $sb.ToString() -Encoding UTF8

    return $OutputPath
}

function Write-LiDARQaHtmlReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]$Summary,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Records,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Failures,
        [Parameter(Mandatory=$true)][string]$OutputPath,
        [string]$InputFolder,
        [datetime]$StartTime = (Get-Date),
        [datetime]$EndTime = (Get-Date),
        $CsvPaths,
        [int]$MaxTableRows = 100
    )

    $recordsIn = @($Records)
    $failureRows = @($Failures)
    $duration = New-TimeSpan -Start $StartTime -End $EndTime
    $statusClass = Get-QAStatusCssClass -Status ([string]$Summary.Status)
    $classRows = @(Get-QAClassSummaryRows -Records $recordsIn)
    $flagRows = @(Get-QAFlagSummaryRows -Records $recordsIn)
    $keywordRows = @(Get-QAKeywordSummaryRows -Records $recordsIn)
    $totalPoints = 0.0
    if ($null -ne $Summary.TotalPointCount) { $totalPoints = [double]$Summary.TotalPointCount }

    $sb = New-Object System.Text.StringBuilder
    Add-QAHtmlLine -Builder $sb -Line '<!doctype html>'
    Add-QAHtmlLine -Builder $sb -Line '<html lang="en">'
    Add-QAHtmlLine -Builder $sb -Line '<head>'
    Add-QAHtmlLine -Builder $sb -Line '<meta charset="utf-8">'
    Add-QAHtmlLine -Builder $sb -Line '<meta name="viewport" content="width=device-width, initial-scale=1">'
    Add-QAHtmlLine -Builder $sb -Line '<title>LiDAR QA Report</title>'
    Add-QAHtmlLine -Builder $sb -Line '<style>'
    Add-QAHtmlLine -Builder $sb -Line 'body{font-family:Segoe UI,Arial,sans-serif;margin:0;background:#f5f7fb;color:#18202b;}header{background:#172033;color:#fff;padding:26px 34px;}main{padding:24px 34px 44px;}h1{margin:0 0 6px;font-size:28px;}h2{margin-top:34px;border-bottom:1px solid #d9dfeb;padding-bottom:8px;color:#172033;}a{color:#175ea8}.muted{color:#667085}.pill{display:inline-block;border-radius:999px;padding:5px 12px;font-weight:700;font-size:13px}.status-pass{background:#d9f7df;color:#0d5f20}.status-warn{background:#fff2c2;color:#7a5300}.status-fail{background:#ffd7d7;color:#8a1111}.metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:14px;margin:18px 0}.metric{background:#fff;border:1px solid #d9dfeb;border-radius:12px;padding:16px;box-shadow:0 1px 2px rgba(16,24,40,.05)}.metric-label{font-size:12px;text-transform:uppercase;letter-spacing:.06em;color:#667085}.metric-value{font-size:25px;font-weight:750;margin-top:6px}.metric-sub{font-size:12px;color:#667085;margin-top:4px}.section{background:#fff;border:1px solid #d9dfeb;border-radius:12px;padding:18px;margin:18px 0;box-shadow:0 1px 2px rgba(16,24,40,.04)}table{width:100%;border-collapse:collapse;background:#fff}th,td{text-align:left;border-bottom:1px solid #edf0f5;padding:8px 10px;vertical-align:top;font-size:13px}th{background:#eef2f8;color:#344054;font-weight:700}tr:hover td{background:#fafcff}.right{text-align:right}.nowrap{white-space:nowrap}.issue{max-width:760px}.footer{margin-top:30px;color:#667085;font-size:12px}.outputs li{margin:5px 0}code{background:#eef2f8;border-radius:4px;padding:1px 4px}</style>'
    Add-QAHtmlLine -Builder $sb -Line '</head>'
    Add-QAHtmlLine -Builder $sb -Line '<body>'
    Add-QAHtmlLine -Builder $sb -Line '<header>'
    Add-QAHtmlLine -Builder $sb -Line '<h1>LiDAR QA Report</h1>'
    Add-QAHtmlLine -Builder $sb -Line ('<div><span class="pill {0}">{1}</span> <span class="muted">Generated {2}</span></div>' -f $statusClass, (ConvertTo-QAHtmlText $Summary.Status), (ConvertTo-QAHtmlText (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    if (-not [string]::IsNullOrWhiteSpace($InputFolder)) {
        Add-QAHtmlLine -Builder $sb -Line ('<div class="muted">Input folder: {0}</div>' -f (ConvertTo-QAHtmlText $InputFolder))
    }
    Add-QAHtmlLine -Builder $sb -Line '</header>'
    Add-QAHtmlLine -Builder $sb -Line '<main>'

    Add-QAHtmlLine -Builder $sb -Line '<div class="metrics">'
    Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Status' -Value ([string]$Summary.Status) -SubText 'Overall project QA status' -CssClass $statusClass)
    Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Tiles Processed' -Value (Format-QAReportNumber $Summary.TotalTiles) -SubText 'lasinfo reports parsed')
    Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Total Points' -Value (Format-QAReportNumber $Summary.TotalPointCount) -SubText ('Point count source: LAS 1.4 extended-aware'))
    if ($Summary.PSObject.Properties['FirstReturnDensity'] -and $null -ne $Summary.FirstReturnDensity) {
        Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'First-return Density' -Value (Format-QAReportNumber $Summary.FirstReturnDensity) -SubText ([string]$Summary.FirstReturnDensityUnits))
        Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'First-return Spacing' -Value (Format-QAReportNumber $Summary.FirstReturnSpacing) -SubText ([string]$Summary.FirstReturnSpacingUnits))
    }
    Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Critical Tiles' -Value (Format-QAReportNumber $Summary.CriticalIssueCount) -SubText 'Tiles with critical issues')
    Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Warning Tiles' -Value (Format-QAReportNumber $Summary.WarningIssueCount) -SubText 'Tiles with warnings')
    if ($Summary.PSObject.Properties['PassRatePercent']) { Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Pass Rate' -Value (('{0:N2}%' -f [double]$Summary.PassRatePercent)) -SubText ('{0} passed tile(s)' -f $Summary.PassedTileCount)) }
    if ($Summary.PSObject.Properties['DensityMedian'] -and $null -ne $Summary.DensityMedian) {
        Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Density Median' -Value (Format-QAReportNumber $Summary.DensityMedian) -SubText ([string]$Summary.FirstReturnDensityUnits))
        Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Density Outliers' -Value ('{0} low / {1} high' -f $Summary.DensityLowOutlierTileCount,$Summary.DensityHighOutlierTileCount) -SubText 'Relative to project median')
        if ([bool]$Summary.DensityComplianceEnabled) { Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Density Compliance' -Value ('{0} below minimum' -f $Summary.DensityBelowMinimumTileCount) -SubText ('Minimum: {0} {1}' -f (Format-QAReportNumber $Summary.MinimumFirstReturnDensityRequired), [string]$Summary.FirstReturnDensityUnits)) }
    }
    if ($Summary.PSObject.Properties['VoronoiEnabled'] -and [bool]$Summary.VoronoiEnabled) {
        Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Voronoi QA' -Value ([string]$Summary.VoronoiStatus) -SubText ('{0} successful / {1} failed tiles' -f $Summary.VoronoiSuccessfulTileCount,$Summary.VoronoiFailedTileCount))
        if ($Summary.PSObject.Properties['VoronoiLocalDensityMedianMean'] -and $null -ne $Summary.VoronoiLocalDensityMedianMean) { Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Voronoi Median Density' -Value (Format-QAReportNumber $Summary.VoronoiLocalDensityMedianMean) -SubText 'Mean of tile median local densities') }
    }
    Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'WKT Present' -Value ('{0} / {1}' -f $Summary.WKTPresentCount, $Summary.TotalTiles) -SubText 'Projection metadata check')
    if ($Summary.PSObject.Properties['HorizontalEPSGFound']) { Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Horizontal EPSG' -Value ([string]$Summary.HorizontalEPSGFound) -SubText ('Vertical: {0}' -f [string]$Summary.VerticalEPSGFound)) }
    Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Withheld Flags' -Value (Format-QAReportNumber $Summary.TotalWithheldFlagCount) -SubText 'Total withheld-flagged points')
    Add-QAHtmlLine -Builder $sb -Line (New-QAHtmlMetricCard -Label 'Keyword Hits' -Value (Format-QAReportNumber $Summary.TotalKeywordHitCount) -SubText ('Warnings: {0}; Critical: {1}' -f (Format-QAReportNumber $Summary.KeywordWarningHitCount), (Format-QAReportNumber $Summary.KeywordCriticalHitCount)))
    Add-QAHtmlLine -Builder $sb -Line '</div>'

    Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Project summary</h2><table><tbody>'
    $summaryHorizontalEpsg = ''
    $summaryVerticalEpsg = ''
    $summaryCompoundCrs = ''
    if ($Summary.PSObject.Properties['HorizontalEPSGFound']) { $summaryHorizontalEpsg = [string]$Summary.HorizontalEPSGFound }
    if ($Summary.PSObject.Properties['VerticalEPSGFound']) { $summaryVerticalEpsg = [string]$Summary.VerticalEPSGFound }
    if ($Summary.PSObject.Properties['CompoundCRSNamesFound']) { $summaryCompoundCrs = [string]$Summary.CompoundCRSNamesFound }
    $summaryPairs = @(
        [pscustomobject]@{ Label = 'Runtime'; Value = ('{0:hh\:mm\:ss}' -f $duration) },
        [pscustomobject]@{ Label = 'LAS versions'; Value = [string]$Summary.LASVersionsFound },
        [pscustomobject]@{ Label = 'Point formats'; Value = [string]$Summary.PointFormatsFound },
        [pscustomobject]@{ Label = 'Scale factors'; Value = [string]$Summary.ScaleFactorsFound },
        [pscustomobject]@{ Label = 'Generating software'; Value = [string]$Summary.GeneratingSoftwareFound },
        [pscustomobject]@{ Label = 'Total first returns'; Value = (Format-QAReportNumber $Summary.TotalFirstReturnCount) },
        [pscustomobject]@{ Label = 'First-return density'; Value = ('{0} {1}' -f (Format-QAReportNumber $Summary.FirstReturnDensity), [string]$Summary.FirstReturnDensityUnits) },
        [pscustomobject]@{ Label = 'First-return spacing'; Value = ('{0} {1}' -f (Format-QAReportNumber $Summary.FirstReturnSpacing), [string]$Summary.FirstReturnSpacingUnits) },
        [pscustomobject]@{ Label = 'Density calculation coverage'; Value = ('{0} tile(s); {1} square map units' -f (Format-QAReportNumber $Summary.DensityCalculationTileCount), (Format-QAReportNumber $Summary.DensityCalculationArea)) },
        [pscustomobject]@{ Label = 'Horizontal units found'; Value = [string]$Summary.HorizontalUnitsFound },
        [pscustomobject]@{ Label = 'Horizontal EPSG'; Value = $summaryHorizontalEpsg },
        [pscustomobject]@{ Label = 'Vertical EPSG'; Value = $summaryVerticalEpsg },
        [pscustomobject]@{ Label = 'Compound CRS'; Value = $summaryCompoundCrs },
        [pscustomobject]@{ Label = 'Class histograms parsed'; Value = ('{0} of {1}' -f $Summary.ClassHistogramPresentCount, $Summary.TotalTiles) },
        [pscustomobject]@{ Label = 'Class histogram total'; Value = (Format-QAReportNumber $Summary.TotalClassHistogramPointCount) },
        [pscustomobject]@{ Label = 'Class histogram delta'; Value = (Format-QAReportNumber $Summary.TotalClassHistogramDelta) },
        [pscustomobject]@{ Label = 'Length after header values'; Value = [string]$Summary.LengthAfterHeaderValuesFound },
        [pscustomobject]@{ Label = 'GPS time range'; Value = ('{0} to {1}' -f $Summary.GpsTimeMin, $Summary.GpsTimeMax) },
        [pscustomobject]@{ Label = 'Project min XYZ'; Value = ('{0}, {1}, {2}' -f $Summary.ProjectMinX, $Summary.ProjectMinY, $Summary.ProjectMinZ) },
        [pscustomobject]@{ Label = 'Project max XYZ'; Value = ('{0}, {1}, {2}' -f $Summary.ProjectMaxX, $Summary.ProjectMaxY, $Summary.ProjectMaxZ) }
    )
    foreach ($pair in $summaryPairs) {
        Add-QAHtmlLine -Builder $sb -Line ('<tr><th>{0}</th><td>{1}</td></tr>' -f (ConvertTo-QAHtmlText $pair.Label), (ConvertTo-QAHtmlText $pair.Value))
    }
    Add-QAHtmlLine -Builder $sb -Line '</tbody></table></section>'

    if ($Summary.PSObject.Properties['HorizontalEPSGFound']) {
        Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Spatial reference / EPSG QA</h2><table><tbody>'
        $srsPairs = @(
            [pscustomobject]@{ Label = 'Horizontal EPSG found'; Value = [string]$Summary.HorizontalEPSGFound },
            [pscustomobject]@{ Label = 'Horizontal CRS names'; Value = [string]$Summary.HorizontalCRSNamesFound },
            [pscustomobject]@{ Label = 'Vertical EPSG found'; Value = [string]$Summary.VerticalEPSGFound },
            [pscustomobject]@{ Label = 'Vertical CRS names'; Value = [string]$Summary.VerticalCRSNamesFound },
            [pscustomobject]@{ Label = 'Compound CRS names'; Value = [string]$Summary.CompoundCRSNamesFound },
            [pscustomobject]@{ Label = 'SRS pass / warning / critical'; Value = ('{0} / {1} / {2}' -f $Summary.SrsPassCount, $Summary.SrsWarningCount, $Summary.SrsCriticalCount) },
            [pscustomobject]@{ Label = 'EPSG.io checked tiles'; Value = [string]$Summary.EpsgIoValidationEnabledTileCount },
            [pscustomobject]@{ Label = 'EPSG.io lookup errors'; Value = [string]$Summary.EpsgIoLookupErrorCount }
        )
        foreach ($pair in $srsPairs) {
            Add-QAHtmlLine -Builder $sb -Line ('<tr><th>{0}</th><td>{1}</td></tr>' -f (ConvertTo-QAHtmlText $pair.Label), (ConvertTo-QAHtmlText $pair.Value))
        }
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table><p class="muted">See <code>SRS_QA.csv</code> for per-tile WKT/EPSG details and EPSG.io lookup results.</p></section>'
    }

    if ($Summary.PSObject.Properties['LASVersionConsistency']) {
        Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Project consistency dashboard</h2><table><thead><tr><th>Check</th><th>Status</th><th>Values found</th></tr></thead><tbody>'
        $consistencyItems = @(
            [pscustomobject]@{Check='LAS version';Status=$Summary.LASVersionConsistency;Values=$Summary.LASVersionsFound},
            [pscustomobject]@{Check='Point format';Status=$Summary.PointFormatConsistency;Values=$Summary.PointFormatsFound},
            [pscustomobject]@{Check='Scale factors';Status=$Summary.ScaleFactorConsistency;Values=$Summary.ScaleFactorsFound},
            [pscustomobject]@{Check='Generating software';Status=$Summary.GeneratingSoftwareConsistency;Values=$Summary.GeneratingSoftwareFound},
            [pscustomobject]@{Check='System identifier';Status=$Summary.SystemIdentifierConsistency;Values=$Summary.SystemIdentifiersFound},
            [pscustomobject]@{Check='VLR count';Status=$Summary.VLRCountConsistency;Values=$Summary.VLRCountsFound},
            [pscustomobject]@{Check='Global encoding';Status=$Summary.GlobalEncodingConsistency;Values=$Summary.GlobalEncodingsFound},
            [pscustomobject]@{Check='Horizontal units';Status=$Summary.HorizontalUnitConsistency;Values=$Summary.HorizontalUnitsFound},
            [pscustomobject]@{Check='Horizontal EPSG';Status=$Summary.HorizontalEPSGConsistency;Values=$Summary.HorizontalEPSGFound},
            [pscustomobject]@{Check='Vertical EPSG';Status=$Summary.VerticalEPSGConsistency;Values=$Summary.VerticalEPSGFound},
            [pscustomobject]@{Check='WKT presence';Status=$Summary.WKTConsistency;Values=('{0}/{1} tiles' -f $Summary.WKTPresentCount,$Summary.TotalTiles)}
        )
        foreach ($item in $consistencyItems) { Add-QAHtmlLine -Builder $sb -Line ('<tr><td>{0}</td><td><strong>{1}</strong></td><td>{2}</td></tr>' -f (ConvertTo-QAHtmlText $item.Check),(ConvertTo-QAHtmlText $item.Status),(ConvertTo-QAHtmlText $item.Values)) }
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table></section>'
    }

    if ($Summary.PSObject.Properties['DensityMedian'] -and $null -ne $Summary.DensityMedian) {
        Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>First-return density QA</h2><table><tbody>'
        $densityPairs = @(
            [pscustomobject]@{Label='Minimum tile density';Value=('{0} {1}' -f (Format-QAReportNumber $Summary.DensityMinimum),$Summary.FirstReturnDensityUnits)},
            [pscustomobject]@{Label='Median tile density';Value=('{0} {1}' -f (Format-QAReportNumber $Summary.DensityMedian),$Summary.FirstReturnDensityUnits)},
            [pscustomobject]@{Label='Mean tile density';Value=('{0} {1}' -f (Format-QAReportNumber $Summary.DensityMean),$Summary.FirstReturnDensityUnits)},
            [pscustomobject]@{Label='Maximum tile density';Value=('{0} {1}' -f (Format-QAReportNumber $Summary.DensityMaximum),$Summary.FirstReturnDensityUnits)},
            [pscustomobject]@{Label='Standard deviation';Value=(Format-QAReportNumber $Summary.DensityStdDev)},
            [pscustomobject]@{Label='Required minimum';Value=$(if ([bool]$Summary.DensityComplianceEnabled) { ('{0} {1}' -f (Format-QAReportNumber $Summary.MinimumFirstReturnDensityRequired),$Summary.FirstReturnDensityUnits) } else { 'Not configured' })},
            [pscustomobject]@{Label='Tiles below minimum';Value=$Summary.DensityBelowMinimumTileCount},
            [pscustomobject]@{Label='Low / high outliers';Value=('{0} / {1}' -f $Summary.DensityLowOutlierTileCount,$Summary.DensityHighOutlierTileCount)}
        )
        foreach ($pair in $densityPairs) { Add-QAHtmlLine -Builder $sb -Line ('<tr><th>{0}</th><td>{1}</td></tr>' -f (ConvertTo-QAHtmlText $pair.Label),(ConvertTo-QAHtmlText $pair.Value)) }
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table></section>'
    }

    if ($Summary.PSObject.Properties['VoronoiEnabled'] -and [bool]$Summary.VoronoiEnabled) {
        Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Voronoi first-return analysis</h2><table><tbody>'
        $vorPairs = @([pscustomobject]@{Label='Status';Value=$Summary.VoronoiStatus},[pscustomobject]@{Label='Successful / failed tiles';Value=('{0} / {1}' -f $Summary.VoronoiSuccessfulTileCount,$Summary.VoronoiFailedTileCount)},[pscustomobject]@{Label='Mean of tile median local density';Value=(Format-QAReportNumber $Summary.VoronoiLocalDensityMedianMean)},[pscustomobject]@{Label='Mean of tile median local spacing';Value=(Format-QAReportNumber $Summary.VoronoiSpacingMedianMean)})
        foreach ($pair in $vorPairs) { Add-QAHtmlLine -Builder $sb -Line ('<tr><th>{0}</th><td>{1}</td></tr>' -f (ConvertTo-QAHtmlText $pair.Label),(ConvertTo-QAHtmlText $pair.Value)) }
        Add-QAHtmlLine -Builder $sb -Line '<tr><th>Method</th><td>2-D Voronoi cells from first returns; boundary cells excluded from local statistics.</td></tr>'
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table></section>'
    }

    if ($Summary.PSObject.Properties['ReturnDistributionTotal']) {
        Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Return distribution</h2><table><thead><tr><th>Return</th><th class="right">Points</th><th class="right">Percent</th></tr></thead><tbody>'
        $returnItems = @(
            [pscustomobject]@{Label='Return 1';Count=$Summary.Return1Count;Pct=$Summary.Return1Percent},
            [pscustomobject]@{Label='Return 2';Count=$Summary.Return2Count;Pct=$Summary.Return2Percent},
            [pscustomobject]@{Label='Return 3';Count=$Summary.Return3Count;Pct=$Summary.Return3Percent},
            [pscustomobject]@{Label='Return 4';Count=$Summary.Return4Count;Pct=$Summary.Return4Percent},
            [pscustomobject]@{Label='Return 5+';Count=$Summary.Return5PlusCount;Pct=$Summary.Return5PlusPercent}
        )
        foreach ($ri in $returnItems) { Add-QAHtmlLine -Builder $sb -Line ('<tr><td>{0}</td><td class="right">{1}</td><td class="right">{2:N3}%</td></tr>' -f (ConvertTo-QAHtmlText $ri.Label),(Format-QAReportNumber $ri.Count),[double]$ri.Pct) }
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table></section>'
    }

    Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Classification totals</h2>'
    if ($classRows.Count -gt 0) {
        Add-QAHtmlLine -Builder $sb -Line '<table><thead><tr><th>Class</th><th>Name</th><th class="right">Points</th><th class="right">% of project</th><th class="right">Tiles</th></tr></thead><tbody>'
        foreach ($row in @($classRows | Sort-Object PointCount -Descending | Select-Object -First 30)) {
            Add-QAHtmlLine -Builder $sb -Line ('<tr><td class="nowrap">{0}</td><td>{1}</td><td class="right">{2}</td><td class="right">{3}</td><td class="right">{4}</td></tr>' -f (ConvertTo-QAHtmlText $row.ClassCode), (ConvertTo-QAHtmlText $row.ClassName), (Format-QAReportNumber $row.PointCount), (Format-QAReportPercent -Part ([double]$row.PointCount) -Whole $totalPoints), (Format-QAReportNumber $row.TileCount))
        }
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table>'
    }
    else {
        Add-QAHtmlLine -Builder $sb -Line '<p class="muted">No classification histogram rows were parsed.</p>'
    }
    Add-QAHtmlLine -Builder $sb -Line '</section>'

    Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Flag totals</h2>'
    if ($flagRows.Count -gt 0) {
        Add-QAHtmlLine -Builder $sb -Line '<table><thead><tr><th>Flag type</th><th class="right">Flagged points</th><th class="right">Tiles</th></tr></thead><tbody>'
        foreach ($row in @($flagRows | Sort-Object FlagType)) {
            Add-QAHtmlLine -Builder $sb -Line ('<tr><td>{0}</td><td class="right">{1}</td><td class="right">{2}</td></tr>' -f (ConvertTo-QAHtmlText $row.FlagType), (Format-QAReportNumber $row.FlaggedCount), (Format-QAReportNumber $row.TileCount))
        }
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table>'
    }
    else {
        Add-QAHtmlLine -Builder $sb -Line '<p class="muted">No flag totals were parsed.</p>'
    }
    Add-QAHtmlLine -Builder $sb -Line '</section>'

    Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Keyword summary</h2>'
    if ($keywordRows.Count -gt 0) {
        Add-QAHtmlLine -Builder $sb -Line '<table><thead><tr><th>Category</th><th>Severity</th><th class="right">Hits</th></tr></thead><tbody>'
        foreach ($row in @($keywordRows | Sort-Object Severity, Category)) {
            Add-QAHtmlLine -Builder $sb -Line ('<tr><td>{0}</td><td>{1}</td><td class="right">{2}</td></tr>' -f (ConvertTo-QAHtmlText $row.Category), (ConvertTo-QAHtmlText $row.Severity), (Format-QAReportNumber $row.HitCount))
        }
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table>'
    }
    else {
        Add-QAHtmlLine -Builder $sb -Line '<p class="muted">No keyword hits were found.</p>'
    }
    Add-QAHtmlLine -Builder $sb -Line '</section>'

    Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Failures / warnings</h2>'
    if ($failureRows.Count -gt 0) {
        Add-QAHtmlLine -Builder $sb -Line '<table><thead><tr><th>File</th><th>Severity</th><th class="right">Points</th><th class="issue">Issues</th></tr></thead><tbody>'
        foreach ($failure in @($failureRows | Select-Object -First $MaxTableRows)) {
            Add-QAHtmlLine -Builder $sb -Line ('<tr><td>{0}</td><td>{1}</td><td class="right">{2}</td><td class="issue">{3}</td></tr>' -f (ConvertTo-QAHtmlText $failure.FileName), (ConvertTo-QAHtmlText $failure.Severity), (Format-QAReportNumber $failure.PointCount), (ConvertTo-QAHtmlText $failure.Issues))
        }
        Add-QAHtmlLine -Builder $sb -Line '</tbody></table>'
        if ($failureRows.Count -gt $MaxTableRows) {
            Add-QAHtmlLine -Builder $sb -Line ('<p class="muted">Only first {0} rows shown. See QA_Failures.csv for all {1} rows.</p>' -f $MaxTableRows, $failureRows.Count)
        }
    }
    else {
        Add-QAHtmlLine -Builder $sb -Line '<p>No failures or warnings found.</p>'
    }
    Add-QAHtmlLine -Builder $sb -Line '</section>'

    if ($null -ne $CsvPaths) {
        Add-QAHtmlLine -Builder $sb -Line '<section class="section"><h2>Output files</h2><ul class="outputs">'
        foreach ($prop in @($CsvPaths.PSObject.Properties | Sort-Object Name)) {
            if ($null -eq $prop.Value -or [string]::IsNullOrWhiteSpace([string]$prop.Value)) { continue }
            $fileName = [System.IO.Path]::GetFileName([string]$prop.Value)
            Add-QAHtmlLine -Builder $sb -Line ('<li><strong>{0}</strong>: <code>{1}</code></li>' -f (ConvertTo-QAHtmlText $prop.Name), (ConvertTo-QAHtmlText $fileName))
        }
        Add-QAHtmlLine -Builder $sb -Line '</ul></section>'
    }

    Add-QAHtmlLine -Builder $sb -Line '<div class="footer">LiDAR QA Toolkit v1.7.1. HTML report is self-contained and can be opened locally.</div>'
    Add-QAHtmlLine -Builder $sb -Line '</main></body></html>'

    $folder = Split-Path -Parent $OutputPath
    New-Item -Path $folder -ItemType Directory -Force | Out-Null
    Set-Content -LiteralPath $OutputPath -Value $sb.ToString() -Encoding UTF8

    return $OutputPath
}

Export-ModuleMember -Function Write-LiDARQaTextReport, Write-LiDARQaHtmlReport
