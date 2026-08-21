# Tests the LAStools / lasinfo64.exe resolver without running lasinfo.
$scriptDir = Split-Path -Parent $PSCommandPath
$toolRoot = Split-Path -Parent $scriptDir
$modulePath = Join-Path $toolRoot 'Modules\LasInfo.psm1'
Import-Module $modulePath -Force

try {
    $resolved = Find-LasInfoExecutable -LasInfoPath 'lasinfo64.exe' -LasToolsBinPath '' -ToolRoot $toolRoot -PromptIfMissing $false
    Write-Host "lasinfo found: $resolved"
}
catch {
    Write-Warning $_.Exception.Message
    Write-Host ''
    Write-Host 'This is okay if LAStools is not installed or not configured yet.'
    Write-Host 'Set LasToolsBinPath in Settings\DefaultQASettings.ps1 or run with -LasToolsBinPath.'
}
