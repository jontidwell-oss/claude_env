$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
Import-Module (Join-Path $root 'Modules\Parser.psm1') -Force
Import-Module (Join-Path $root 'Modules\QaRules.psm1') -Force
Import-Module (Join-Path $root 'Modules\CsvExport.psm1') -Force
Import-Module (Join-Path $root 'Modules\SpatialReference.psm1') -Force
$settings = . (Join-Path $root 'Settings\DefaultQASettings.ps1')

function Assert-QAEqual {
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

function Assert-QANear {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][double]$Actual,
        [Parameter(Mandatory = $true)][double]$Expected,
        [double]$Tolerance = 0.000001
    )

    if ([math]::Abs($Actual - $Expected) -gt $Tolerance) {
        throw "Assertion failed for $Name. Expected '$Expected' +/- '$Tolerance'; actual '$Actual'."
    }

    Write-Host "  PASS: $Name = $Actual" -ForegroundColor Green
}

function Assert-QATrue {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Condition
    )

    if (-not $Condition) {
        throw "Assertion failed for $Name. Expected true."
    }

    Write-Host "  PASS: $Name" -ForegroundColor Green
}

$sample = Join-Path $root 'Tests\Sample_lasinfo_with_flags.txt'
$records = @(ConvertFrom-LasInfo -Reports @($sample))
Assert-QAEqual -Name 'Parsed record count' -Actual $records.Count -Expected 1

$record = $records[0]
Assert-QAEqual -Name 'ParseStatus' -Actual ([string]$record.ParseStatus) -Expected 'OK'
Assert-QAEqual -Name 'PointCount' -Actual ([int64]$record.PointCount) -Expected ([int64]26868536)
Assert-QAEqual -Name 'PointCountSource' -Actual ([string]$record.PointCountSource) -Expected 'Extended'
Assert-QAEqual -Name 'FirstReturnCount' -Actual ([int64]$record.FirstReturnCount) -Expected ([int64]22450810)
Assert-QANear -Name 'TileArea' -Actual ([double]$record.TileArea) -Expected 2250030.0001 -Tolerance 0.001
Assert-QANear -Name 'FirstReturnDensity' -Actual ([double]$record.FirstReturnDensity) -Expected 9.978005 -Tolerance 0.000001
Assert-QANear -Name 'FirstReturnSpacing' -Actual ([double]$record.FirstReturnSpacing) -Expected 0.316576 -Tolerance 0.000001
Assert-QAEqual -Name 'ClassHistogramTotal' -Actual ([int64]$record.ClassHistogramTotal) -Expected ([int64]26868536)
Assert-QAEqual -Name 'ClassHistogramDelta' -Actual ([int64]$record.ClassHistogramDelta) -Expected ([int64]0)
Assert-QAEqual -Name 'Class02_Ground' -Actual ([int64]$record.Class02_Ground) -Expected ([int64]19385777)
Assert-QAEqual -Name 'Class07_Noise' -Actual ([int64]$record.Class07_Noise) -Expected ([int64]604)
Assert-QAEqual -Name 'Class18_Class18' -Actual ([int64]$record.Class18_Class18) -Expected ([int64]550)
Assert-QAEqual -Name 'WithheldFlagTotal' -Actual ([int64]$record.WithheldFlagTotal) -Expected ([int64]1154)
Assert-QAEqual -Name 'WithheldClass07_Noise' -Actual ([int64]$record.WithheldClass07_Noise) -Expected ([int64]604)
Assert-QAEqual -Name 'WithheldClass18' -Actual ([int64]$record.WithheldClass18) -Expected ([int64]550)
Assert-QATrue -Name 'WKT present' -Condition ([bool]$record.WKTPresent)

$srsResult = Invoke-SrsValidation -Records $records -Settings $settings
$records = @($srsResult.Records)
Assert-QAEqual -Name 'Horizontal unit for density' -Actual ([string]$records[0].HorizontalUnit) -Expected 'metre'

$qa = Test-LiDARQaRules -Records $records -Settings $settings
Assert-QATrue -Name 'QA summary returned' -Condition ($null -ne $qa -and $null -ne $qa.Summary)
Assert-QAEqual -Name 'QA total point count' -Actual ([int64]$qa.Summary.TotalPointCount) -Expected ([int64]26868536)
Assert-QAEqual -Name 'QA total first returns' -Actual ([int64]$qa.Summary.TotalFirstReturnCount) -Expected ([int64]22450810)
Assert-QAEqual -Name 'Density calculation tile count' -Actual ([int]$qa.Summary.DensityCalculationTileCount) -Expected 1
Assert-QANear -Name 'QA first-return density' -Actual ([double]$qa.Summary.FirstReturnDensity) -Expected 9.978005 -Tolerance 0.000001
Assert-QANear -Name 'QA first-return spacing' -Actual ([double]$qa.Summary.FirstReturnSpacing) -Expected 0.316576 -Tolerance 0.000001
Assert-QAEqual -Name 'QA density units' -Actual ([string]$qa.Summary.FirstReturnDensityUnits) -Expected 'points per metre^2'
Assert-QAEqual -Name 'QA spacing units' -Actual ([string]$qa.Summary.FirstReturnSpacingUnits) -Expected 'metre'

# Confirm first-return count fallback from the points-by-return header works
# even when -compute_density summary lines are absent.
$basicSample = Join-Path $root 'Tests\Sample_lasinfo.txt'
$basicRecord = @(ConvertFrom-LasInfo -Reports @($basicSample))[0]
Assert-QAEqual -Name 'First-return fallback count' -Actual ([int64]$basicRecord.FirstReturnCount) -Expected ([int64]22450810)
Assert-QANear -Name 'First-return fallback density' -Actual ([double]$basicRecord.FirstReturnDensity) -Expected 9.978005 -Tolerance 0.000001

Write-Host ''
Write-Host 'Parser and QA assertion test completed successfully.' -ForegroundColor Green
