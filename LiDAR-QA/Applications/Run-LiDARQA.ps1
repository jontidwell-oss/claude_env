<#
Import-Module (Join-Path $PSScriptRoot '..\Modules\LasValidate.psm1') -Force
LiDAR QA Toolkit v1.7.1
Runs LAS/LAZ QA from lasinfo reports and produces:
  - Tile_QA.csv
  - Project_QA_Summary.csv
  - QA_Failures.csv
  - Classification_QA.csv
  - Flag_QA.csv
  - Keyword_Hits.csv
  - LengthAfterHeader_QA.csv
  - SRS_QA.csv
  - LiDAR_QA_Report.txt
  - LiDAR_QA_Report.html
#>

[CmdletBinding()]
param(
    [string]$InputFolder,
    [switch]$Recurse,
    [Alias('Cores','Jobs','Threads')]
    [int]$MaxParallel = 0,
    [string]$LasInfoPath,
    [string]$LasToolsBinPath,
    [string]$LasValidatePath,
    [switch]$CheckEpsgIo,
    [switch]$UseExistingReports,
    [string]$ReportsFolder,
    [string]$OutputRoot,
    [double]$MinimumFirstReturnDensity = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $PSCommandPath
$toolRoot = Split-Path -Parent $scriptDir
$settingsPath = Join-Path $toolRoot 'Settings\DefaultQASettings.ps1'
$modulesDir = Join-Path $toolRoot 'Modules'

if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) {
    throw "Settings file not found: $settingsPath"
}

$Settings = . $settingsPath
if ($null -eq $Settings -or $Settings -isnot [hashtable]) {
    throw "Settings file did not return a hashtable: $settingsPath"
}

if (-not [string]::IsNullOrWhiteSpace($LasToolsBinPath)) {
    $Settings['LasToolsBinPath'] = $LasToolsBinPath
}
if (-not [string]::IsNullOrWhiteSpace($LasValidatePath)) {
    $Settings['LasValidatePath'] = $LasValidatePath
}
if ($PSBoundParameters.ContainsKey('MinimumFirstReturnDensity') -and $MinimumFirstReturnDensity -gt 0) {
    $Settings['MinimumFirstReturnDensity'] = $MinimumFirstReturnDensity
}

$moduleNames = @(
    'Logging.psm1',
    'Progress.psm1',
    'Initialize.psm1',
    'FileDiscovery.psm1',
    'LasInfo.psm1',
    'Parser.psm1',
    'KeywordSearch.psm1',
    'SpatialReference.psm1',
    'QaRules.psm1',
    'AdvancedQa.psm1',
    'Voronoi.psm1',
    'LasValidate.psm1',
    'CsvExport.psm1',
    'Report.psm1'
)

foreach ($moduleName in $moduleNames) {
    $modulePath = Join-Path $modulesDir $moduleName
    if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
        throw "Required module not found: $modulePath"
    }
    Import-Module $modulePath -Force
}

$requiredFunctions = @(
    'Write-QALog',
    'Write-QASection',
    'Initialize-LiDARQA',
    'Get-LasFiles',
    'Invoke-LasInfoBatch',
    'ConvertFrom-LasInfo',
    'Invoke-LasInfoKeywordQa',
    'Invoke-SrsValidation',
    'Test-LiDARQaRules',
    'Invoke-AdvancedLiDARQa',
    'Invoke-VoronoiDensityQa',
    'Invoke-LasValidateBatch',
    'Export-QaCsv',
    'Write-LiDARQaTextReport',
    'Write-LiDARQaHtmlReport'
)

foreach ($fn in $requiredFunctions) {
    if (-not (Get-Command $fn -ErrorAction SilentlyContinue)) {
        throw "Required function did not load: $fn"
    }
}

Write-Host ''
Write-Host '=== LiDAR QA Toolkit v1.7.1: Spatial Reference / EPSG Validation QA ==='

$includeSubfolders = [bool]$Settings.IncludeSubfolders
if ($PSBoundParameters.ContainsKey('Recurse')) {
    $includeSubfolders = $true
}

$isInteractive = $true
try {
    $isInteractive = [Environment]::UserInteractive -and $Host.Name -ne 'ServerRemoteHost'
}
catch { }

if ([string]::IsNullOrWhiteSpace($InputFolder)) {
    if (-not $isInteractive) {
        throw 'InputFolder is required when running non-interactively. Pass -InputFolder <path>.'
    }
    $InputFolder = Read-Host 'Enter LAS/LAZ input folder'
    if (-not $UseExistingReports) {
        $scanChoice = Read-Host 'Scan subfolders? [1] Top-level only [2] Include subfolders (default 1)'
        if ($scanChoice -eq '2') { $includeSubfolders = $true } else { $includeSubfolders = $false }
    }
}

# Short-run machine tuning: allow interactive core/job selection without editing module code.
# Command-line values always win, for example: .\Run-LiDARQA.ps1 -MaxParallel 8
if ($MaxParallel -le 0 -and -not $UseExistingReports -and $Settings.ContainsKey('PromptForMaxParallel') -and [bool]$Settings.PromptForMaxParallel) {
    $logicalCores = [Environment]::ProcessorCount
    $reserveCores = 1
    if ($Settings.ContainsKey('ParallelCoreReserve') -and $null -ne $Settings.ParallelCoreReserve) { $reserveCores = [int]$Settings.ParallelCoreReserve }
    $hardLimit = 0
    if ($Settings.ContainsKey('MaxParallelHardLimit') -and $null -ne $Settings.MaxParallelHardLimit) { $hardLimit = [int]$Settings.MaxParallelHardLimit }

    $recommended = $logicalCores - $reserveCores
    if ($recommended -lt 1) { $recommended = 1 }
    if ($hardLimit -gt 0 -and $recommended -gt $hardLimit) { $recommended = $hardLimit }

    $defaultParallel = [int]$Settings.MaxParallel
    if ($Settings.ContainsKey('UseRecommendedParallelDefault') -and [bool]$Settings.UseRecommendedParallelDefault) {
        $defaultParallel = $recommended
    }
    if ($defaultParallel -lt 1) { $defaultParallel = 1 }

    if ($isInteractive) {
        Write-Host ""
        Write-Host "Machine logical cores detected: $logicalCores"
        Write-Host "Recommended lasinfo parallel jobs: $recommended"
        $parallelChoice = Read-Host "Max parallel lasinfo jobs? Press Enter for $defaultParallel"
        if ([string]::IsNullOrWhiteSpace($parallelChoice)) {
            $MaxParallel = $defaultParallel
        }
        else {
            $parsedParallel = 0
            if ([int]::TryParse($parallelChoice, [ref]$parsedParallel) -and $parsedParallel -gt 0) {
                $MaxParallel = $parsedParallel
            }
            else {
                Write-Warning "Invalid parallel job count '$parallelChoice'. Using default $defaultParallel."
                $MaxParallel = $defaultParallel
            }
        }
    }
    else {
        $MaxParallel = $defaultParallel
    }
}

Write-QASection -Step 1 -Total 7 -Title 'Initializing'
$context = Initialize-LiDARQA -Settings $Settings -InputFolder $InputFolder -IncludeSubfolders $includeSubfolders -MaxParallel $MaxParallel -LasInfoPath $LasInfoPath -ToolRoot $toolRoot -OutputRoot $OutputRoot
Write-QALog "Input folder: $($context.TargetDir)"
Write-QALog "Project name: $($context.ProjectName)"
Write-QALog "Output folder: $($context.QualityDir)"
Write-QALog "Include subfolders: $($context.IncludeSubfolders)"
Write-QALog "Max parallel lasinfo jobs: $($context.MaxParallel)"
if (-not $UseExistingReports) {
    Write-QALog "LasInfo setting: $($context.LasInfoPath)"
    if (-not [string]::IsNullOrWhiteSpace([string]$context.LasToolsBinPath)) { Write-QALog "LAStools bin setting: $($context.LasToolsBinPath)" }
}

$reportRecords = @()
$lasFiles = @()

if ($UseExistingReports) {
    Write-QASection -Step 2 -Total 7 -Title 'Using existing lasinfo reports'
    if ([string]::IsNullOrWhiteSpace($ReportsFolder)) {
        $ReportsFolder = $context.LasInfoReportsDir
    }
    if (-not (Test-Path -LiteralPath $ReportsFolder -PathType Container)) {
        throw "Reports folder does not exist: $ReportsFolder"
    }

    $reportFiles = @(Get-ChildItem -LiteralPath $ReportsFolder -Filter '*.txt' -File | Sort-Object FullName)
    Write-QALog "lasinfo text reports found: $($reportFiles.Count)"
    $reportRecords = @($reportFiles | ForEach-Object { $_.FullName })
}
else {
    Write-QASection -Step 2 -Total 7 -Title 'Discovering LAS/LAZ files'
    $lasFiles = @(Get-LasFiles -Folder $context.TargetDir -Recurse $context.IncludeSubfolders)
    Write-QALog "LAS/LAZ files found: $($lasFiles.Count)"

    if ($lasFiles.Count -eq 0) {
        throw 'No LAS/LAZ files found. Check input folder and recurse setting.'
    }

    Write-QASection -Step 3 -Total 7 -Title 'Running lasinfo'
    $reportRecords = @(Invoke-LasInfoBatch -Files $lasFiles -OutputDirectory $context.LasInfoReportsDir -RootFolder $context.TargetDir -LasInfoPath $context.LasInfoPath -LasToolsBinPath $context.LasToolsBinPath -ToolRoot $context.ToolRoot -PromptForLasInfoPath $context.PromptForLasInfoPath -MaxParallel $context.MaxParallel -ComputeDensity ([bool]$Settings.ComputeDensity))
    $okReports = @($reportRecords | Where-Object { $_.Success }).Count
    Write-QALog "lasinfo reports created: $okReports of $($reportRecords.Count)"
}

Write-QASection -Step 4 -Total 7 -Title 'Parsing lasinfo reports'
$records = @(ConvertFrom-LasInfo -Reports $reportRecords)
Write-QALog "Reports parsed: $($records.Count)"

$keywordFilePath = $null
if ([bool]$Settings.EnableKeywordSearch) {
    $keywordFileSetting = [string]$Settings.KeywordFile
    if ([string]::IsNullOrWhiteSpace($keywordFileSetting)) {
        $keywordFilePath = Join-Path $toolRoot 'Settings\keywords.txt'
    }
    elseif ([System.IO.Path]::IsPathRooted($keywordFileSetting)) {
        $keywordFilePath = $keywordFileSetting
    }
    else {
        $keywordFilePath = Join-Path $toolRoot $keywordFileSetting
    }

    $keywordResult = Invoke-LasInfoKeywordQa -Records $records -KeywordFile $keywordFilePath -Settings $Settings
    $records = @($keywordResult.Records)
    Write-QALog "Keyword hits: $($keywordResult.TotalHits) across $($keywordResult.TilesWithHits) tile(s)"
}

if ($records.Count -eq 0) {
    throw 'No lasinfo reports were parsed. Check that the reports exist and that Parser.psm1 loaded correctly.'
}

if (-not $Settings.ContainsKey('EnableSrsParsing') -or [bool]$Settings.EnableSrsParsing) {
    Write-QASection -Step 5 -Total 7 -Title 'Spatial reference / EPSG validation'
    $srsResult = Invoke-SrsValidation -Records $records -Settings $Settings -CheckEpsgIo:$CheckEpsgIo
    $records = @($srsResult.Records)
    $srsRows = @($srsResult.Rows)
    $onlineText = if ([bool]$srsResult.OnlineCheckEnabled) { 'enabled' } else { 'disabled' }
    Write-QALog "SRS rows parsed: $($srsRows.Count); EPSG.io check: $onlineText"
}

$lasValidateSummary = $null
if ($Settings.ContainsKey('EnableLasValidate') -and [bool]$Settings.EnableLasValidate) {
    Write-QASection -Step 6 -Total 9 -Title 'Running LAS specification validation'
    if ($lasFiles.Count -eq 0) {
        $lasFiles = @(Get-LasFiles -Folder $context.TargetDir -Recurse $context.IncludeSubfolders)
    }
    $validateDir = Join-Path $context.QualityDir ([string]$Settings.LasValidateOutputFolderName)
    $lasValidateSummary = Invoke-LasValidateBatch `
        -Files $lasFiles `
        -OutputDirectory $validateDir `
        -LasToolsBinPath $context.LasToolsBinPath `
        -LasValidatePath ([string]$Settings.LasValidatePath) `
        -MaxParallel ([int]$Settings.LasValidateMaxParallel)
    Write-QALog "LASValidate: PASS=$($lasValidateSummary.PassCount), WARNING=$($lasValidateSummary.WarningCount), FAIL=$($lasValidateSummary.FailCount)"
}
else {
    Write-QALog "LAS specification validation: disabled" -Level INFO
}

if ($Settings.ContainsKey('EnableVoronoiDensity') -and [bool]$Settings.EnableVoronoiDensity) {
    Write-QASection -Step 7 -Total 9 -Title 'Voronoi first-return density analysis'
    if ($lasFiles.Count -eq 0) {
        $lasFiles = @(Get-LasFiles -Folder $context.TargetDir -Recurse $context.IncludeSubfolders)
    }
    $voronoiResult = Invoke-VoronoiDensityQa -Records $records -Files $lasFiles -OutputDirectory $context.QualityDir -Settings $Settings -LasToolsBinPath $context.LasToolsBinPath -ToolRoot $context.ToolRoot
    $records = @($voronoiResult.Records)
    Write-QALog "Voronoi status: $($voronoiResult.Summary.VoronoiStatus); tiles analyzed: $($voronoiResult.Summary.VoronoiSuccessfulTileCount)"
}

Write-QASection -Step 8 -Total 9 -Title 'Running QA consistency checks'
$qa = Test-LiDARQaRules -Records $records -Settings $Settings
$advancedQa = Invoke-AdvancedLiDARQa -Records @($qa.Records) -Summary $qa.Summary -Settings $Settings
$qa = $advancedQa
if ($null -eq $qa -or $null -eq $qa.Summary -or $null -eq $qa.Summary.PSObject.Properties['Status']) {
    throw 'QA rules did not return a valid summary object. Check Modules\QaRules.psm1.'
}

$projectStatus = [string]$qa.Summary.Status
$projectLogLevel = 'SUCCESS'
if ($projectStatus -eq 'FAIL') { $projectLogLevel = 'ERROR' }
elseif ($projectStatus -eq 'PASS_WITH_WARNINGS') { $projectLogLevel = 'WARN' }

Write-QALog "Project status: $projectStatus" -Level $projectLogLevel
Write-QALog ("Total points: {0:N0}" -f [int64]$qa.Summary.TotalPointCount)
if ($qa.Summary.PSObject.Properties['FirstReturnDensity'] -and $null -ne $qa.Summary.FirstReturnDensity) {
    Write-QALog ("First-return density: {0:N3} {1}; spacing: {2:N3} {3}" -f [double]$qa.Summary.FirstReturnDensity, [string]$qa.Summary.FirstReturnDensityUnits, [double]$qa.Summary.FirstReturnSpacing, [string]$qa.Summary.FirstReturnSpacingUnits)
}
Write-QALog "Critical tiles: $($qa.Summary.CriticalIssueCount); Warning tiles: $($qa.Summary.WarningIssueCount); Passed tiles: $($qa.Summary.PassedTileCount)"
if ($qa.Summary.PSObject.Properties['DensityMedian'] -and $null -ne $qa.Summary.DensityMedian) {
    Write-QALog ("Density min/median/mean/max: {0:N3} / {1:N3} / {2:N3} / {3:N3}" -f [double]$qa.Summary.DensityMinimum, [double]$qa.Summary.DensityMedian, [double]$qa.Summary.DensityMean, [double]$qa.Summary.DensityMaximum)
    if ([bool]$qa.Summary.DensityComplianceEnabled) { Write-QALog ("Density below required minimum: {0}" -f $qa.Summary.DensityBelowMinimumTileCount) }
    Write-QALog ("Density outliers low/high: {0} / {1}" -f $qa.Summary.DensityLowOutlierTileCount, $qa.Summary.DensityHighOutlierTileCount)
}
if ($qa.Summary.PSObject.Properties['VoronoiEnabled'] -and [bool]$qa.Summary.VoronoiEnabled) {
    Write-QALog ("Voronoi first-return analysis: {0}; successful tiles: {1}; failed tiles: {2}" -f $qa.Summary.VoronoiStatus, $qa.Summary.VoronoiSuccessfulTileCount, $qa.Summary.VoronoiFailedTileCount)
}

Write-QASection -Step 9 -Total 9 -Title 'Writing reports'
$failureRows = @()
if ($null -ne $qa.Failures) {
    $failureRows = @($qa.Failures)
}
$csvPaths = Export-QaCsv -Records $qa.Records -Summary $qa.Summary -Failures $failureRows -OutputDirectory $context.QualityDir
$endTime = Get-Date
$textReport = Join-Path $context.QualityDir 'LiDAR_QA_Report.txt'
$textPath = Write-LiDARQaTextReport -Summary $qa.Summary -Failures $failureRows -OutputPath $textReport -InputFolder $context.TargetDir -StartTime $context.StartTime -EndTime $endTime
$htmlPath = $null
if (-not $Settings.ContainsKey('EnableHtmlReport') -or [bool]$Settings.EnableHtmlReport) {
    $htmlReport = Join-Path $context.QualityDir 'LiDAR_QA_Report.html'
    $htmlMaxRows = 100
    if ($Settings.ContainsKey('HtmlReportMaxRows') -and $null -ne $Settings.HtmlReportMaxRows) { $htmlMaxRows = [int]$Settings.HtmlReportMaxRows }
    $htmlPath = Write-LiDARQaHtmlReport -Summary $qa.Summary -Records $qa.Records -Failures $failureRows -OutputPath $htmlReport -InputFolder $context.TargetDir -StartTime $context.StartTime -EndTime $endTime -CsvPaths $csvPaths -MaxTableRows $htmlMaxRows
}

Write-Host ''
Write-Host 'Outputs:'
Write-Host "  Tile QA CSV:      $($csvPaths.TileCsv)"
Write-Host "  Summary CSV:      $($csvPaths.SummaryCsv)"
Write-Host "  Failures CSV:     $($csvPaths.FailuresCsv)"
Write-Host "  Class QA CSV:     $($csvPaths.ClassificationCsv)"
Write-Host "  Class Summary:    $($csvPaths.ClassSummaryCsv)"
Write-Host "  Flag QA CSV:      $($csvPaths.FlagCsv)"
Write-Host "  Flag Summary:     $($csvPaths.FlagSummaryCsv)"
Write-Host "  Keyword Hits CSV: $($csvPaths.KeywordHitsCsv)"
Write-Host "  LAH QA CSV:       $($csvPaths.LengthAfterHeaderCsv)"
if ($csvPaths.PSObject.Properties['SrsCsv']) { Write-Host "  SRS QA CSV:       $($csvPaths.SrsCsv)" }
if ($csvPaths.PSObject.Properties['DensityCsv']) { Write-Host "  Density QA CSV:   $($csvPaths.DensityCsv)" }
if ($csvPaths.PSObject.Properties['ReturnDistributionCsv']) { Write-Host "  Return QA CSV:    $($csvPaths.ReturnDistributionCsv)" }
if ($csvPaths.PSObject.Properties['ConsistencyCsv']) { Write-Host "  Consistency CSV:  $($csvPaths.ConsistencyCsv)" }
if ($csvPaths.PSObject.Properties['FootprintCsv']) { Write-Host "  Footprints CSV:   $($csvPaths.FootprintCsv)" }
if ($csvPaths.PSObject.Properties['FootprintGeoJson']) { Write-Host "  Footprints GeoJSON: $($csvPaths.FootprintGeoJson)" }
if ($csvPaths.PSObject.Properties['VoronoiCsv']) { Write-Host "  Voronoi QA CSV:    $($csvPaths.VoronoiCsv)" }
if ($null -ne $lasValidateSummary) { Write-Host "  LASValidate CSV:   $($lasValidateSummary.CsvPath)"; Write-Host "  LASValidate reports: $($lasValidateSummary.ReportDirectory)" }
Write-Host "  Text report:      $textPath"
if (-not [string]::IsNullOrWhiteSpace([string]$htmlPath)) { Write-Host "  HTML report:      $htmlPath" }
Write-Host ''
Write-Host 'Done.'
