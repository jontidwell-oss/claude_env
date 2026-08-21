Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
$launcher = Join-Path $root 'Applications\Run-LiDARQA.ps1'
$text = Get-Content -LiteralPath $launcher -Raw
$required = @(
    'LasValidate.psm1',
    'Invoke-LasValidateBatch',
    '$LasValidatePath',
    'EnableLasValidate',
    'LASValidate reports'
)
foreach ($item in $required) {
    if ($text -notmatch [regex]::Escape($item)) {
        throw "LASValidate integration marker missing from launcher: $item"
    }
}
Write-Host 'LASValidate launcher integration test passed.' -ForegroundColor Green
