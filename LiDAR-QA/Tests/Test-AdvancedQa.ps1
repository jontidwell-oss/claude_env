$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
Import-Module (Join-Path $root 'Modules\AdvancedQa.psm1') -Force
Import-Module (Join-Path $root 'Modules\CsvExport.psm1') -Force

function Assert-Equal { param($Actual,$Expected,[string]$Message) if ($Actual -ne $Expected) { throw "$Message Expected=$Expected Actual=$Actual" } }
function Assert-True { param([bool]$Condition,[string]$Message) if (-not $Condition) { throw $Message } }

$densities = @(5.0,9.0,10.0,10.0,11.0,20.0)
$records = @()
for ($i=0; $i -lt $densities.Count; $i++) {
    $d = $densities[$i]
    $records += [pscustomobject]@{
        FileName=("tile_{0}.laz" -f ($i+1)); SourceFile=("C:\data\tile_{0}.laz" -f ($i+1)); ReportPath=("C:\reports\tile_{0}.txt" -f ($i+1))
        PointCount=1000; PointsByReturn='600;250;100;40;10'; LASVersion='1.4'; PointDataFormat=6; ScaleXYZ='0.01/0.01/0.01'; GeneratingSoftware='Test'; SystemIdentifier='TESTSYS'; VLRCount=4; GlobalEncoding=17
        WKTPresent=$true; FirstReturnCount=600; TileWidth=10; TileHeight=10; TileArea=100; FirstReturnDensity=$d; FirstReturnSpacing=[math]::Sqrt(1.0/$d)
        MinX=($i*10); MinY=0; MaxX=(($i+1)*10); MaxY=10; QASeverity='PASS'; QAIssues=''; HorizontalUnit='metre'; HorizontalEPSG='6344'; VerticalEPSG='5703'
    }
}
$summary = [pscustomobject]@{
    Status='PASS'; TotalTiles=6; LASVersionsFound='1.4'; PointFormatsFound='6'; ScaleFactorsFound='0.01/0.01/0.01'; GeneratingSoftwareFound='Test'
    HorizontalUnitsFound='metre'; HorizontalEPSGFound='6344'; VerticalEPSGFound='5703'; WKTPresentCount=6; CriticalIssueCount=0; WarningIssueCount=0
}
$settings = @{
    MinimumFirstReturnDensity=8.0; DensityBelowMinimumSeverity='CRITICAL'; MissingDensitySeverity='WARNING'; EnableDensityOutlierDetection=$true
    DensityOutlierMinimumTiles=5; DensityOutlierLowFactor=0.75; DensityOutlierHighFactor=1.50
}
$result = Invoke-AdvancedLiDARQa -Records $records -Summary $summary -Settings $settings
Assert-Equal $result.Summary.Status 'FAIL' 'Project status should fail when a tile is below the required density.'
Assert-Equal $result.Summary.DensityBelowMinimumTileCount 1 'Below-minimum density count mismatch.'
Assert-Equal $result.Summary.DensityLowOutlierTileCount 1 'Low density outlier count mismatch.'
Assert-Equal $result.Summary.DensityHighOutlierTileCount 1 'High density outlier count mismatch.'
Assert-Equal $result.Summary.DensityMedian 10 'Median density mismatch.'
Assert-Equal $result.Summary.Return1Count 3600 'Return 1 total mismatch.'
Assert-Equal $result.Summary.Return2Count 1500 'Return 2 total mismatch.'
Assert-Equal $result.Summary.LASVersionConsistency 'PASS' 'LAS version consistency should pass.'
Assert-Equal $result.Summary.HorizontalEPSGConsistency 'PASS' 'Horizontal EPSG consistency should pass.'
Assert-Equal $result.Records[0].DensityComplianceStatus 'BELOW_MINIMUM' 'Tile density compliance status mismatch.'
Assert-Equal $result.Records[5].DensityOutlierStatus 'HIGH_OUTLIER' 'High density outlier status mismatch.'

$temp = Join-Path ([System.IO.Path]::GetTempPath()) ("LiDARQA_AdvancedTest_{0}" -f ([guid]::NewGuid().ToString('N')))
New-Item -Path $temp -ItemType Directory -Force | Out-Null
try {
    $paths = Export-QaCsv -Records $result.Records -Summary $result.Summary -Failures $result.Failures -OutputDirectory $temp
    Assert-True (Test-Path -LiteralPath $paths.DensityCsv) 'Density_QA.csv was not created.'
    Assert-True (Test-Path -LiteralPath $paths.ReturnDistributionCsv) 'Return_Distribution_QA.csv was not created.'
    Assert-True (Test-Path -LiteralPath $paths.ConsistencyCsv) 'Project_Consistency_QA.csv was not created.'
    Assert-True (Test-Path -LiteralPath $paths.FootprintCsv) 'Tile_Footprints.csv was not created.'
    Assert-True (Test-Path -LiteralPath $paths.FootprintGeoJson) 'Tile_Footprints.geojson was not created.'
    $geo = Get-Content -LiteralPath $paths.FootprintGeoJson -Raw | ConvertFrom-Json
    Assert-Equal @($geo.features).Count 6 'GeoJSON feature count mismatch.'
}
finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }


# Regression: a single density value must remain collection-safe under StrictMode.
$singleRecord = @($records[0])
$singleSummary = [pscustomobject]@{
    Status='PASS'; TotalTiles=1; LASVersionsFound='1.4'; PointFormatsFound='6'; ScaleFactorsFound='0.01/0.01/0.01'
    GeneratingSoftwareFound='Test'; HorizontalUnitsFound='metre'; HorizontalEPSGFound='6344'; VerticalEPSGFound='5703'
    WKTPresentCount=1; CriticalIssueCount=0; WarningIssueCount=0
}
$singleResult = Invoke-AdvancedLiDARQa -Records $singleRecord -Summary $singleSummary -Settings @{
    MinimumFirstReturnDensity=8.0; DensityBelowMinimumSeverity='CRITICAL'; MissingDensitySeverity='WARNING'
    EnableDensityOutlierDetection=$true; DensityOutlierMinimumTiles=5; DensityOutlierLowFactor=0.75; DensityOutlierHighFactor=1.50
}
Assert-Equal $singleResult.Summary.DensityMedian 5 'Single-tile density median regression failed.'
Assert-Equal $singleResult.Summary.DensityBelowMinimumTileCount 1 'Single-tile density compliance regression failed.'

Write-Host 'Advanced QA tests passed.' -ForegroundColor Green
