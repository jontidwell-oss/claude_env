$ErrorActionPreference = 'Stop'
$testDir = Split-Path -Parent $PSCommandPath
$toolRoot = Split-Path -Parent $testDir

$scriptFiles = @(
    Get-ChildItem -LiteralPath $toolRoot -Recurse -File |
        Where-Object { $_.Extension -in @('.ps1', '.psm1') } |
        Sort-Object FullName
)

$failureCount = 0
foreach ($file in $scriptFiles) {
    $tokens = $null
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile(
        $file.FullName,
        [ref]$tokens,
        [ref]$parseErrors
    )

    if (@($parseErrors).Count -gt 0) {
        $failureCount++
        Write-Host "  FAIL: $($file.FullName)" -ForegroundColor Red
        foreach ($parseError in @($parseErrors)) {
            Write-Host ("        line {0}, column {1}: {2}" -f $parseError.Extent.StartLineNumber, $parseError.Extent.StartColumnNumber, $parseError.Message) -ForegroundColor Red
        }
    }
    else {
        Write-Host "  PASS: $($file.Name)" -ForegroundColor Green
    }
}

if ($failureCount -gt 0) {
    throw "PowerShell syntax validation failed for $failureCount file(s)."
}

Write-Host ''
Write-Host "PowerShell syntax validation completed successfully for $($scriptFiles.Count) file(s)." -ForegroundColor Green
