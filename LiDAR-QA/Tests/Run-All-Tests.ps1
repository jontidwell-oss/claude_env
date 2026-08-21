$ErrorActionPreference = 'Stop'
$testDir = Split-Path -Parent $PSCommandPath

$tests = @(
    'Test-PowerShellSyntax.ps1',
    'Test-OutputPath.ps1',
    'Run-ParserOnly-Test.ps1',
    'Test-SrsParsing.ps1',
    'Test-LasInfoDetection.ps1',
    'Test-AdvancedQa.ps1',
    'Test-VoronoiDensity.ps1'
)

foreach ($testName in $tests) {
    $testPath = Join-Path $testDir $testName
    Write-Host ''
    Write-Host ('=' * 72)
    Write-Host "Running $testName"
    Write-Host ('=' * 72)
    & $testPath
}

Write-Host ''
Write-Host 'All LiDAR QA tests completed.' -ForegroundColor Green

& (Join-Path $PSScriptRoot 'Test-VersionConsistency.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
