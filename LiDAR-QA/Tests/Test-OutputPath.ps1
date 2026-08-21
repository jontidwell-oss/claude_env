$ErrorActionPreference = 'Stop'
$testDir = Split-Path -Parent $PSCommandPath
$toolRoot = Split-Path -Parent $testDir
Import-Module (Join-Path $toolRoot 'Modules\Initialize.psm1') -Force

function Assert-OutputEqual {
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

Assert-OutputEqual `
    -Name 'Network project folder detection' `
    -Actual (Get-LiDARQAProjectName -ResolvedInput 'Q:\11196_01_Sabine\lidar\classified_las') `
    -Expected '11196_01_Sabine'

Assert-OutputEqual `
    -Name 'Nested local project folder detection' `
    -Actual (Get-LiDARQAProjectName -ResolvedInput 'C:\data\11196_01_Sabine\lidar\classified_las') `
    -Expected '11196_01_Sabine'

Assert-OutputEqual `
    -Name 'UNC project folder detection' `
    -Actual (Get-LiDARQAProjectName -ResolvedInput '\\server\share\11196_01_Sabine\lidar') `
    -Expected '11196_01_Sabine'

Assert-OutputEqual `
    -Name 'Invalid character replacement' `
    -Actual (ConvertTo-LiDARQASafeFolderName -Name '11196:Sabine?QA') `
    -Expected '11196_Sabine_QA'

Write-Host ''
Write-Host 'Output-path assertion test completed successfully.' -ForegroundColor Green
