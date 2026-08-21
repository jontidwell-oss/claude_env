$ErrorActionPreference = 'Stop'
$testDir = Split-Path -Parent $PSCommandPath
$toolRoot = Split-Path -Parent $testDir
Import-Module (Join-Path $toolRoot 'Modules\SpatialReference.psm1') -Force

function Assert-SrsEqual {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Actual,
        [Parameter(Mandatory = $true)]$Expected
    )

    if ($Actual -ne $Expected) {
        throw "Assertion failed for $Name. Expected '$Expected'; actual '$Actual'."
    }

    Write-Host "  PASS: $Name = $Actual" -ForegroundColor Green
}

function Assert-SrsTrue {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Condition
    )

    if (-not $Condition) {
        throw "Assertion failed for $Name. Expected true."
    }

    Write-Host "  PASS: $Name" -ForegroundColor Green
}

$sample = Join-Path $testDir 'Sample_srs_lasinfo.txt'
if (-not (Test-Path -LiteralPath $sample -PathType Leaf)) {
    throw "Sample lasinfo report not found: $sample"
}

$raw = Get-Content -LiteralPath $sample -Raw
$wkt = Get-LasInfoWktText -Raw $raw
$srs = Get-WktCrsSummary -Wkt $wkt

Assert-SrsTrue -Name 'WKT extracted' -Condition (-not [string]::IsNullOrWhiteSpace([string]$wkt))
Assert-SrsTrue -Name 'WKT length greater than 100' -Condition ([int]$srs.WktLength -gt 100)
Assert-SrsEqual -Name 'Horizontal EPSG' -Actual ([string]$srs.HorizontalEPSG) -Expected '6344'
Assert-SrsEqual -Name 'Vertical EPSG' -Actual ([string]$srs.VerticalEPSG) -Expected '5703'
Assert-SrsEqual -Name 'Geographic EPSG' -Actual ([string]$srs.GeographicEPSG) -Expected '6318'
Assert-SrsEqual -Name 'Projection method' -Actual ([string]$srs.ProjectionMethod) -Expected 'Transverse_Mercator'
Assert-SrsEqual -Name 'Horizontal unit' -Actual ([string]$srs.HorizontalUnit) -Expected 'metre'
Assert-SrsEqual -Name 'Vertical unit' -Actual ([string]$srs.VerticalUnit) -Expected 'metre'
Assert-SrsTrue -Name 'Compound CRS name parsed' -Condition (-not [string]::IsNullOrWhiteSpace([string]$srs.CompoundCRSName))
Assert-SrsTrue -Name 'All EPSG list contains horizontal code' -Condition ([string]$srs.AllEPSGCodes -match '(^|;\s*)6344($|;)')
Assert-SrsTrue -Name 'All EPSG list contains vertical code' -Condition ([string]$srs.AllEPSGCodes -match '(^|;\s*)5703($|;)')

Write-Host ''
Write-Host 'SRS parsing assertion test completed successfully.' -ForegroundColor Green
